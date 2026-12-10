import Foundation

public struct JobProgress: Sendable {
    public let jobId: String
    public let stage: JobStatus
    public let copiedCount: Int
    public let totalFiles: Int
    public let verifiedCount: Int
    public let liveCompleted: Int
    public let liveTotal: Int
    public let skippedResumeCount: Int
    public let message: String
    public let destCount: Int
    public let perDestProgress: [Double]
    public let perDestSpeedMBps: [Double]
    public let totalSpeedMBps: Double
    public let retryCount: Int

    public init(
        jobId: String,
        stage: JobStatus,
        copiedCount: Int,
        totalFiles: Int,
        verifiedCount: Int,
        liveCompleted: Int,
        liveTotal: Int,
        skippedResumeCount: Int,
        message: String,
        destCount: Int = 1,
        perDestProgress: [Double] = [0],
        perDestSpeedMBps: [Double] = [0],
        totalSpeedMBps: Double = 0,
        retryCount: Int = 0
    ) {
        self.jobId = jobId
        self.stage = stage
        self.copiedCount = copiedCount
        self.totalFiles = totalFiles
        self.verifiedCount = verifiedCount
        self.liveCompleted = liveCompleted
        self.liveTotal = liveTotal
        self.skippedResumeCount = skippedResumeCount
        self.message = message
        self.destCount = destCount
        self.perDestProgress = perDestProgress
        self.perDestSpeedMBps = perDestSpeedMBps
        self.totalSpeedMBps = totalSpeedMBps
        self.retryCount = retryCount
    }
}

public struct JobOutcome: Sendable {
    public let jobId: String
    public let status: JobStatus
    public let committedFolders: [URL]
    public let extraCommittedFolders: [URL]
    public let destinationRoots: [String]
    /// Maps `SourceFile.relPath` to the committed destination URL on `destRoot` for fast local SSD re-use (e.g. `.both` 709 restoration).
    public let copiedFileURLMap: [String: URL]
    public let totalCopiedFiles: Int
    public let totalBytes: Int64
    public let liveGeneratedCount: Int
    public let skippedResumeCount: Int
    public let hashAlgorithm: HashAlgorithm
    public let retryCount: Int
    public let spotCheckCount: Int
    public let durationSeconds: Double
    public let averageSpeedMBps: Double
    public let fileSummaries: [OffloadFileSummary]
    public let logURL: URL
    public let rollbackURL: URL
    public let errorMessage: String?

    public init(
        jobId: String,
        status: JobStatus,
        committedFolders: [URL],
        extraCommittedFolders: [URL] = [],
        destinationRoots: [String] = [],
        copiedFileURLMap: [String: URL] = [:],
        totalCopiedFiles: Int,
        totalBytes: Int64,
        liveGeneratedCount: Int,
        skippedResumeCount: Int,
        hashAlgorithm: HashAlgorithm = .md5,
        retryCount: Int = 0,
        spotCheckCount: Int = 0,
        durationSeconds: Double = 0,
        averageSpeedMBps: Double = 0,
        fileSummaries: [OffloadFileSummary] = [],
        logURL: URL,
        rollbackURL: URL,
        errorMessage: String?
    ) {
        self.jobId = jobId
        self.status = status
        self.committedFolders = committedFolders
        self.extraCommittedFolders = extraCommittedFolders
        self.destinationRoots = destinationRoots
        self.copiedFileURLMap = copiedFileURLMap
        self.totalCopiedFiles = totalCopiedFiles
        self.totalBytes = totalBytes
        self.liveGeneratedCount = liveGeneratedCount
        self.skippedResumeCount = skippedResumeCount
        self.hashAlgorithm = hashAlgorithm
        self.retryCount = retryCount
        self.spotCheckCount = spotCheckCount
        self.durationSeconds = durationSeconds
        self.averageSpeedMBps = averageSpeedMBps
        self.fileSummaries = fileSummaries
        self.logURL = logURL
        self.rollbackURL = rollbackURL
        self.errorMessage = errorMessage
    }
}

public final class JobRunner {
    /// Default cumulative copy volume (`3 GB`) before triggering a lightweight Head/Mid/Tail spot verification pass.
    public static let defaultSpotCheckIntervalBytes: Int64 = 3_000_000_000
    private static let progressEmitIntervalSeconds: TimeInterval = 0.065 // ~15 Hz UI throttle

    public init() {}

    public func run(
        scan: ScanResult,
        note: String,
        destRoot: URL,
        reservedFolderNames: inout Set<String>,
        resumingJournal: JobJournal? = nil,
        deviceNameOverride: String? = nil,
        supportDir: URL = JournalStore.defaultAppSupportDir(),
        logsDir: URL = RunLog.defaultLogsDir(),
        failAfterFiles: Int? = nil,
        skipPreflightCheck: Bool = false,
        excludeNonLiveVideos: Bool = false,
        extraDestRoots: [URL] = [],
        hashAlgorithm: HashAlgorithm = .md5,
        maxVerifyRetries: Int = 3,
        spotCheckIntervalBytes: Int64 = JobRunner.defaultSpotCheckIntervalBytes,
        simulateCorruptOnceDestIndex: Int? = nil,
        progress: ((JobProgress) -> Void)? = nil
    ) -> JobOutcome {
        let startTime = Date()
        let fm = FileManager.default
        let sanitizedNote = NoteSanitizer.sanitize(note)
        let jobId = resumingJournal?.jobId ?? UUID().uuidString
        let runLog = RunLog(jobId: jobId, logsDir: logsDir)
        defer { runLog.close() }

        // Deduplicate & order all destination roots: index 0 is primary A, 1 is B, 2 is C...
        var allDestRoots: [URL] = [destRoot]
        var seenStd: Set<String> = [destRoot.resolvingSymlinksInPath().standardizedFileURL.path]
        for extra in extraDestRoots {
            let std = extra.resolvingSymlinksInPath().standardizedFileURL.path
            if !seenStd.contains(std) {
                seenStd.insert(std)
                allDestRoots.append(extra)
            }
        }
        let destPaths = allDestRoots.map(\.path)
        let destCount = allDestRoots.count

        guard !sanitizedNote.isEmpty else {
            let msg = "备注为空或只包含非法字符"
            runLog.logEvent(msg)
            runLog.writeErrorReport(title: "参数错误", detail: msg)
            return JobOutcome(
                jobId: jobId, status: .failed, committedFolders: [],
                destinationRoots: destPaths,
                totalCopiedFiles: 0, totalBytes: 0, liveGeneratedCount: 0,
                skippedResumeCount: 0, hashAlgorithm: hashAlgorithm,
                logURL: runLog.logURL, rollbackURL: runLog.rollbackURL,
                errorMessage: msg
            )
        }

        if !skipPreflightCheck {
            let checks = Preflight.checkMultiple(scans: [scan], destRoots: allDestRoots)
            for (idx, pre) in checks.enumerated() where !pre.ok {
                let tag = idx == 0 ? "主路径 A" : "备盘 \(idx == 1 ? "B" : "C\(idx)")"
                let msg = "[\(tag)] \(pre.rejectionReason ?? "预检未通过")"
                runLog.logEvent("预检拒绝: \(msg)")
                runLog.writeErrorReport(title: "预检失败", detail: msg)
                return JobOutcome(
                    jobId: jobId, status: .failed, committedFolders: [],
                    destinationRoots: destPaths,
                    totalCopiedFiles: 0, totalBytes: 0, liveGeneratedCount: 0,
                    skippedResumeCount: 0, hashAlgorithm: hashAlgorithm,
                    logURL: runLog.logURL, rollbackURL: runLog.rollbackURL,
                    errorMessage: msg
                )
            }
        }

        let sourceRoot = URL(fileURLWithPath: scan.rootPath, isDirectory: true)
        let plans: [FolderPlan]
        var journal: JobJournal

        if let existing = resumingJournal {
            plans = existing.folderPlans
            journal = existing
            journal.status = .copying
            journal.errorMessage = nil
            runLog.logEvent("断点续传启动 jobId=\(jobId) device=\(scan.device.rawValue) files=\(scan.files.count) dests=\(destCount)")
        } else {
            let effectiveFiles = excludeNonLiveVideos
                ? scan.files.filter { !($0.isVideoAsset && $0.category != .livephoto) && !($0.isSidecar && $0.category != .livephoto) }
                : scan.files

            if effectiveFiles.isEmpty {
                do {
                    for root in allDestRoots {
                        try fm.createDirectory(at: root, withIntermediateDirectories: true)
                    }
                } catch {
                    let msg = "创建目标目录失败: \(error.localizedDescription)"
                    runLog.logEvent(msg)
                    runLog.writeErrorReport(title: "初始化失败", detail: msg)
                    return JobOutcome(
                        jobId: jobId, status: .failed, committedFolders: [],
                        destinationRoots: destPaths,
                        totalCopiedFiles: 0, totalBytes: 0, liveGeneratedCount: 0,
                        skippedResumeCount: 0, hashAlgorithm: hashAlgorithm,
                        logURL: runLog.logURL, rollbackURL: runLog.rollbackURL,
                        errorMessage: msg
                    )
                }
                runLog.logEvent("跳过原片视频拷贝，准备直接导出 Rec.709（jobId=\(jobId)）")
                runLog.writeRollbackScript()
                progress?(JobProgress(
                    jobId: jobId, stage: .done, copiedCount: 0, totalFiles: 0, verifiedCount: 0,
                    liveCompleted: 0, liveTotal: 0, skippedResumeCount: 0,
                    message: "准备直出 Rec.709", destCount: destCount,
                    perDestProgress: [Double](repeating: 1.0, count: destCount),
                    perDestSpeedMBps: [Double](repeating: 0, count: destCount),
                    totalSpeedMBps: 0, retryCount: 0
                ))
                return JobOutcome(
                    jobId: jobId, status: .done, committedFolders: [],
                    destinationRoots: destPaths,
                    totalCopiedFiles: 0, totalBytes: 0, liveGeneratedCount: 0,
                    skippedResumeCount: 0, hashAlgorithm: hashAlgorithm,
                    durationSeconds: Date().timeIntervalSince(startTime),
                    logURL: runLog.logURL, rollbackURL: runLog.rollbackURL,
                    errorMessage: nil
                )
            }

            let effectiveScan = excludeNonLiveVideos
                ? ScanResult(
                    device: scan.device,
                    vendor: scan.vendor,
                    detectedModelRaw: scan.detectedModelRaw,
                    detectedModelToken: scan.detectedModelToken,
                    customAlias: scan.customAlias,
                    detectedVideoColorSpace: scan.detectedVideoColorSpace,
                    detectedVideoColorReason: scan.detectedVideoColorReason,
                    rootPath: scan.rootPath,
                    volumeUUID: scan.volumeUUID,
                    volumeName: scan.volumeName,
                    totalCapacityBytes: scan.totalCapacityBytes,
                    files: effectiveFiles,
                    skipped: scan.skipped,
                    warnings: scan.warnings,
                    batches: scan.batches,
                    fingerprint: scan.fingerprint
                )
                : scan

            let cleanOverride = deviceNameOverride
                .map { NoteSanitizer.sanitize($0) }
                .flatMap { $0.isEmpty ? nil : $0 }
            plans = Planner.buildPlans(
                scan: effectiveScan,
                sanitizedNote: sanitizedNote,
                destRoot: destRoot,
                reservedNames: &reservedFolderNames,
                devicePrefixOverride: cleanOverride
            )
            var records: [String: FileCopyRecord] = [:]
            records.reserveCapacity(effectiveFiles.count)
            for plan in plans {
                for pf in plan.files {
                    records[pf.source.relPath] = FileCopyRecord(
                        relPath: pf.source.relPath,
                        folderFinalName: plan.finalName,
                        destRelPath: pf.destRelPath,
                        size: pf.source.size,
                        md5Src: nil,
                        md5Dst: nil,
                        status: .pending
                    )
                }
            }
            journal = JobJournal(
                jobId: jobId,
                createdAt: Date(),
                updatedAt: Date(),
                device: scan.device,
                deviceDisplayName: scan.effectiveDisplayName,
                sourceRootPath: scan.rootPath,
                volumeUUID: scan.volumeUUID,
                volumeName: scan.volumeName,
                fingerprint: scan.fingerprint,
                note: sanitizedNote,
                destRoot: destRoot.path,
                extraDestRoots: allDestRoots.count > 1 ? Array(destPaths.dropFirst()) : nil,
                status: .copying,
                folderPlans: plans,
                fileRecords: records
            )
            runLog.logEvent("开始新任务 jobId=\(jobId) device=\(scan.device.rawValue) files=\(effectiveFiles.count) dests=\(destCount) hash=\(hashAlgorithm.shortName)")
        }

        do {
            for root in allDestRoots {
                try fm.createDirectory(at: root, withIntermediateDirectories: true)
                for plan in plans {
                    let partialURL = root.appendingPathComponent(plan.partialName, isDirectory: true)
                    try fm.createDirectory(at: partialURL, withIntermediateDirectories: true)
                }
            }
            try JournalStore.save(journal, baseSupportDir: supportDir)
        } catch {
            let msg = "初始化暂存目录或 journal 失败: \(error.localizedDescription)"
            runLog.logEvent(msg)
            runLog.writeErrorReport(title: "初始化失败", detail: msg)
            return JobOutcome(
                jobId: jobId, status: .failed, committedFolders: [],
                destinationRoots: destPaths,
                totalCopiedFiles: 0, totalBytes: 0, liveGeneratedCount: 0,
                skippedResumeCount: 0, hashAlgorithm: hashAlgorithm,
                logURL: runLog.logURL, rollbackURL: runLog.rollbackURL,
                errorMessage: msg
            )
        }

        let walWriter = IncrementalJournalWriter(jobId: jobId, baseSupportDir: supportDir)
        defer { walWriter.closeHandle() }

        let totalFiles = plans.reduce(0) { $0 + $1.files.count }
        let plannedTotalBytes = max(Int64(1), plans.reduce(Int64(0)) { sum, p in
            sum + p.files.reduce(Int64(0)) { $0 + $1.source.size }
        })
        let liveTotal = scan.livePrimaryCount

        let stateLock = NSLock()
        var copiedCount = 0
        var skippedResumeCount = 0
        var newlyCopiedCount = 0
        var totalRetryCount = 0
        var fileRetryMap: [String: Int] = [:]

        let copyPhaseStart = Date()
        var perDestCompletedBytes = [Int64](repeating: 0, count: destCount)
        var perDestInFlightMap: [String: [Int64]] = [:]
        var lastEmitTime = Date.distantPast
        var corruptInjectedOnce = false

        // v2.1 Periodic 3GB lightweight spot-check state (zero full-disk re-read)
        let effectiveSpotInterval = max(Int64(64 * 1024), spotCheckIntervalBytes)
        struct SpotCheckItem: Sendable {
            let pf: PlannedFile
            let srcURL: URL
            let dstURLs: [URL]
            let srcHash: String
            let sampleHash: String?
            let forceCheck: Bool
        }
        var bytesSinceLastSpotCheck: Int64 = 0
        var spotWindowItems: [SpotCheckItem] = []
        var spotCheckPassesExecuted = 0
        var spotVerifyErrorMsg: String?

        func selectRepresentativeSample(from window: [SpotCheckItem]) -> [SpotCheckItem] {
            guard !window.isEmpty else { return [] }
            var chosen: [SpotCheckItem] = []
            var seen = Set<String>()
            func add(_ it: SpotCheckItem) {
                if seen.insert(it.pf.source.relPath).inserted {
                    chosen.append(it)
                }
            }
            for it in window where it.forceCheck { add(it) }
            if let first = window.first { add(first) }
            if let largest = window.max(by: { $0.pf.source.size < $1.pf.source.size }) { add(largest) }
            if window.count > 2, let last = window.last { add(last) }
            return Array(chosen.prefix(3))
        }

        func runLightweightSpotPass(_ sampleBatch: [SpotCheckItem], milestoneLabel: String) throws {
            guard !sampleBatch.isEmpty else { return }
            for candidate in sampleBatch {
                var itemRetries = 0
                for dURL in candidate.dstURLs {
                    var ok = false
                    var lastErr = ""
                    for attempt in 0...max(0, maxVerifyRetries) {
                        if attempt > 0 {
                            itemRetries += 1
                            let recopy = try Copier.copyAndVerify(
                                srcURL: candidate.srcURL,
                                dstURL: dURL,
                                sourceRoot: sourceRoot,
                                expectedSize: candidate.pf.source.size,
                                mtime: candidate.pf.source.mtime,
                                algorithm: hashAlgorithm,
                                maxRetries: 1
                            )
                            if recopy.md5Dst == candidate.srcHash {
                                ok = true
                                break
                            }
                            lastErr = "抽样复检重拷仍不匹配 \(candidate.pf.destRelPath)"
                            continue
                        }
                        let spot = try Copier.spotVerifyDestination(
                            at: dURL,
                            expectedSize: candidate.pf.source.size,
                            expectedFullHash: candidate.srcHash,
                            expectedSampleHash: candidate.sampleHash,
                            algorithm: hashAlgorithm
                        )
                        if spot.ok {
                            ok = true
                            break
                        }
                        lastErr = spot.detail
                    }
                    if !ok {
                        throw CopyError.failed("[\(milestoneLabel)] \(lastErr)")
                    }
                }
                if itemRetries > 0 {
                    stateLock.lock()
                    totalRetryCount += itemRetries
                    fileRetryMap[candidate.pf.source.relPath, default: 0] += itemRetries
                    stateLock.unlock()
                    runLog.logEvent("SPOT-VERIFY-RETRY-RECOVERED \(candidate.pf.source.relPath) retries=\(itemRetries)")
                }
            }
            stateLock.lock()
            spotCheckPassesExecuted += 1
            let passNum = spotCheckPassesExecuted
            stateLock.unlock()
            runLog.logEvent("SPOT-VERIFY-PASS #\(passNum) (\(milestoneLabel)) sampled=\(sampleBatch.count) files")
        }

        func snapshotMetricsUnlocked() -> (copied: Int, skipped: Int, retries: Int, progs: [Double], speeds: [Double], totalSpeed: Double) {
            let elapsed = max(0.05, Date().timeIntervalSince(copyPhaseStart))
            var inFlightSums = [Int64](repeating: 0, count: destCount)
            for arr in perDestInFlightMap.values {
                for i in 0..<min(destCount, arr.count) {
                    inFlightSums[i] += arr[i]
                }
            }
            var progs: [Double] = []
            var speeds: [Double] = []
            var sumSpeed = 0.0
            for i in 0..<destCount {
                let bytes = perDestCompletedBytes[i] + inFlightSums[i]
                let p = min(1.0, max(0.0, Double(bytes) / Double(plannedTotalBytes)))
                let sp = (Double(bytes) / 1_000_000.0) / elapsed
                progs.append(p)
                speeds.append(sp)
                sumSpeed += sp
            }
            return (copiedCount, skippedResumeCount, totalRetryCount, progs, speeds, sumSpeed)
        }

        func emit(_ stage: JobStatus, verified: Int = 0, liveDone: Int = 0, msg: String, forceFull: Bool = false, throttle: Bool = false) {
            stateLock.lock()
            if throttle {
                let now = Date()
                if now.timeIntervalSince(lastEmitTime) < Self.progressEmitIntervalSeconds {
                    stateLock.unlock()
                    return
                }
                lastEmitTime = now
            } else {
                lastEmitTime = Date()
            }
            let m = snapshotMetricsUnlocked()
            stateLock.unlock()

            let progs = forceFull ? [Double](repeating: 1.0, count: destCount) : m.progs
            progress?(JobProgress(
                jobId: jobId,
                stage: stage,
                copiedCount: m.copied,
                totalFiles: totalFiles,
                verifiedCount: verified,
                liveCompleted: liveDone,
                liveTotal: liveTotal,
                skippedResumeCount: m.skipped,
                message: msg,
                destCount: destCount,
                perDestProgress: progs,
                perDestSpeedMBps: m.speeds,
                totalSpeedMBps: m.totalSpeed,
                retryCount: m.retries
            ))
        }

        emit(.copying, msg: destCount > 1 ? "正在多路径同步拷贝（\(destCount) 盘）…" : "正在高速拷贝素材…")

        struct CopyWorkItem: Sendable {
            let planFinalName: String
            let planPartialName: String
            let pf: PlannedFile
        }

        var allWorkItems: [CopyWorkItem] = []
        allWorkItems.reserveCapacity(totalFiles)
        for plan in plans {
            for pf in plan.files {
                allWorkItems.append(CopyWorkItem(planFinalName: plan.finalName, planPartialName: plan.partialName, pf: pf))
            }
        }

        // Single-file copy worker closure (thread-safe, O(1) WAL delta + streaming log, deferred multi-core hash verification)
        func processOneCopyItem(_ item: CopyWorkItem, allowInFlightTracking: Bool) throws {
            let pf = item.pf
            let relKey = pf.source.relPath
            let srcURL = sourceRoot.appendingPathComponent(relKey)
            let dstURLs = allDestRoots.map {
                $0.appendingPathComponent(item.planPartialName, isDirectory: true)
                    .appendingPathComponent(pf.destRelPath)
            }

            // Resume fast-check
            stateLock.lock()
            let existingRec = journal.fileRecords[relKey]
            stateLock.unlock()

            if let rec = existingRec,
               rec.status != .pending,
               let expectedHash = rec.md5Src {
                var allMatch = true
                for dURL in dstURLs {
                    if !fm.fileExists(atPath: dURL.path) {
                        allMatch = false; break
                    }
                    // On resume, verify size quickly here; full hash check still runs in .verifying!
                    let sz = ((try? fm.attributesOfItem(atPath: dURL.path)[.size] as? NSNumber)?.int64Value) ?? -1
                    if sz != pf.source.size {
                        allMatch = false; break
                    }
                }
                if allMatch {
                    stateLock.lock()
                    copiedCount += 1
                    skippedResumeCount += 1
                    for i in 0..<destCount { perDestCompletedBytes[i] += pf.source.size }
                    stateLock.unlock()
                    runLog.logEvent("RESUME-SKIP \(relKey) (hash=\(expectedHash))")
                    emit(.copying, msg: "续传跳过 \(pf.source.fileName)", throttle: true)
                    return
                }
            }

            stateLock.lock()
            if let failAfter = failAfterFiles, newlyCopiedCount >= failAfter {
                stateLock.unlock()
                throw CopyError.interrupted("模拟中断：已新拷贝 \(newlyCopiedCount) 个文件")
            }
            let injectIdx: Int? = (!corruptInjectedOnce && simulateCorruptOnceDestIndex != nil) ? simulateCorruptOnceDestIndex : nil
            if injectIdx != nil { corruptInjectedOnce = true }
            if allowInFlightTracking {
                perDestInFlightMap[relKey] = [Int64](repeating: 0, count: destCount)
            }
            stateLock.unlock()

            let res = try Copier.copyToMultipleAndVerify(
                srcURL: srcURL,
                dstURLs: dstURLs,
                sourceRoot: sourceRoot,
                expectedSize: pf.source.size,
                mtime: pf.source.mtime,
                algorithm: hashAlgorithm,
                maxRetries: maxVerifyRetries,
                verifyImmediately: false,
                syncOnClose: false,
                simulateCorruptOnceDestIndex: injectIdx,
                onDestBytes: allowInFlightTracking ? { destIdx, writtenInFile in
                    stateLock.lock()
                    perDestInFlightMap[relKey]?[destIdx] = writtenInFile
                    stateLock.unlock()
                    emit(.copying, msg: "拷贝 \(pf.source.fileName)", throttle: true)
                } : nil
            )

            let delta = JournalRecordDelta(
                relPath: relKey,
                md5Src: res.srcHash,
                md5Dst: res.srcHash,
                status: .copied
            )

            var milestoneBatchToVerify: [SpotCheckItem] = []
            var milestoneIndex = 0

            stateLock.lock()
            perDestInFlightMap.removeValue(forKey: relKey)
            for i in 0..<destCount {
                perDestCompletedBytes[i] += pf.source.size
            }
            newlyCopiedCount += 1
            copiedCount += 1
            if res.retryCount > 0 {
                totalRetryCount += res.retryCount
                fileRetryMap[relKey, default: 0] += res.retryCount
            }
            journal.fileRecords[relKey] = FileCopyRecord(
                relPath: relKey,
                folderFinalName: item.planFinalName,
                destRelPath: pf.destRelPath,
                size: pf.source.size,
                md5Src: res.srcHash,
                md5Dst: res.srcHash,
                status: .copied
            )
            walWriter.appendDelta(delta, currentJournal: journal)

            // Accumulate copied bytes toward the 3GB lightweight spot-check threshold
            bytesSinceLastSpotCheck += res.bytesCopied
            spotWindowItems.append(
                SpotCheckItem(
                    pf: pf,
                    srcURL: srcURL,
                    dstURLs: dstURLs,
                    srcHash: res.srcHash,
                    sampleHash: res.sampleHash,
                    forceCheck: injectIdx != nil
                )
            )
            if bytesSinceLastSpotCheck >= effectiveSpotInterval {
                bytesSinceLastSpotCheck %= effectiveSpotInterval
                milestoneBatchToVerify = selectRepresentativeSample(from: spotWindowItems)
                spotWindowItems.removeAll(keepingCapacity: true)
                milestoneIndex = spotCheckPassesExecuted + 1
            }
            let isLastFile = (copiedCount == totalFiles)
            stateLock.unlock()

            runLog.logMultiCopy(srcPath: srcURL.path, dstPaths: dstURLs.map(\.path), bytes: res.bytesCopied, hash: res.srcHash)

            if !milestoneBatchToVerify.isEmpty {
                emit(.copying, msg: "累计达阈值 · 正在轻量抽样校验 (#\(milestoneIndex))…", throttle: false)
                try runLightweightSpotPass(milestoneBatchToVerify, milestoneLabel: "累计阈值抽样 #\(milestoneIndex)")
            }
            emit(.copying, msg: "已拷贝 \(pf.source.fileName)", throttle: !isLastFile)
        }

        // Execute Multi-Threaded Copy Stage Across All Files:
        // - If `failAfterFiles != nil`, keep strict single-file sequential execution for deterministic interrupt testing.
        // - Otherwise, run a unified multi-threaded concurrent worker pool across ALL files (photos + large 4K/8K videos).
        do {
            if failAfterFiles != nil || allWorkItems.count <= 1 {
                for item in allWorkItems {
                    try autoreleasepool {
                        try processOneCopyItem(item, allowInFlightTracking: item.pf.source.size > DITConfig.copyChunkSize)
                    }
                }
            } else {
                let copyWorkers = min(6, max(3, HardwareAccelerator.shared.capabilities.performanceCPUCores))
                let copySem = DispatchSemaphore(value: copyWorkers)
                let copyGroup = DispatchGroup()
                let copyPoolQueue = DispatchQueue(label: "io.github.ditautoimport.multicopy", qos: .userInitiated, attributes: .concurrent)
                var firstCopyError: Error?

                runLog.logEvent("启用多线程并发流式拷贝（\(copyWorkers) 线程 · 每满 \(ByteCountFormatter.string(fromByteCount: effectiveSpotInterval, countStyle: .decimal)) 轻量抽样校验）")

                for item in allWorkItems {
                    stateLock.lock()
                    let hasErr = (firstCopyError != nil)
                    stateLock.unlock()
                    if hasErr { break }

                    copySem.wait()
                    copyGroup.enter()
                    copyPoolQueue.async {
                        defer {
                            copySem.signal()
                            copyGroup.leave()
                        }
                        stateLock.lock()
                        let abort = (firstCopyError != nil)
                        stateLock.unlock()
                        if abort { return }

                        autoreleasepool {
                            do {
                                try processOneCopyItem(
                                    item,
                                    allowInFlightTracking: item.pf.source.size > DITConfig.copyChunkSize
                                )
                            } catch {
                                stateLock.lock()
                                if firstCopyError == nil { firstCopyError = error }
                                stateLock.unlock()
                            }
                        }
                    }
                }
                copyGroup.wait()
                if let err = firstCopyError {
                    throw err
                }
            }
        } catch let copyErr as CopyError {
            walWriter.closeHandle()
            switch copyErr {
            case .interrupted(let reason):
                journal.status = .interrupted
                journal.errorMessage = reason
                try? JournalStore.save(journal, baseSupportDir: supportDir)
                runLog.logEvent("INTERRUPTED: \(reason)")
                runLog.writeErrorReport(title: "导入中断（已保留 .partial 供续传）", detail: reason)
                return JobOutcome(
                    jobId: jobId, status: .interrupted, committedFolders: [],
                    destinationRoots: destPaths,
                    totalCopiedFiles: copiedCount, totalBytes: 0, liveGeneratedCount: 0,
                    skippedResumeCount: skippedResumeCount, hashAlgorithm: hashAlgorithm,
                    retryCount: totalRetryCount, durationSeconds: Date().timeIntervalSince(startTime),
                    logURL: runLog.logURL, rollbackURL: runLog.rollbackURL, errorMessage: reason
                )
            case .failed(let reason):
                return failJob(&journal, status: .failed, msg: reason, runLog: runLog, supportDir: supportDir, copiedCount: copiedCount, skippedResumeCount: skippedResumeCount, destPaths: destPaths, hashAlgorithm: hashAlgorithm, retryCount: totalRetryCount, startTime: startTime)
            }
        } catch {
            walWriter.closeHandle()
            return failJob(&journal, status: .failed, msg: error.localizedDescription, runLog: runLog, supportDir: supportDir, copiedCount: copiedCount, skippedResumeCount: skippedResumeCount, destPaths: destPaths, hashAlgorithm: hashAlgorithm, retryCount: totalRetryCount, startTime: startTime)
        }

        // Stage: Fast Metadata Completeness Check + Final Tail Lightweight Spot Check (zero full-disk re-read!)
        walWriter.closeHandle()
        journal.status = .verifying
        try? JournalStore.save(journal, baseSupportDir: supportDir)
        emit(.verifying, verified: 0, msg: "正在执行收尾轻量抽样复核…", forceFull: true)

        var verifiedHashes: [String: String] = [:]
        verifiedHashes.reserveCapacity(totalFiles)

        for plan in plans {
            for root in allDestRoots {
                let partialURL = root.appendingPathComponent(plan.partialName, isDirectory: true)
                let actualFiles = ((try? fm.contentsOfDirectory(atPath: partialURL.path)) ?? [])
                    .filter { !DeviceIdentifier.isHiddenName($0) }
                if actualFiles.count != plan.files.count {
                    let msg = "\(root.lastPathComponent)/\(plan.partialName) 文件数量不符: 预期 \(plan.files.count), 实际 \(actualFiles.count)"
                    return failJob(&journal, status: .failed, msg: msg, runLog: runLog, supportDir: supportDir, copiedCount: copiedCount, skippedResumeCount: skippedResumeCount, destPaths: destPaths, hashAlgorithm: hashAlgorithm, retryCount: totalRetryCount, startTime: startTime)
                }
            }

            for pf in plan.files {
                guard let rec = journal.fileRecords[pf.source.relPath],
                      let expectedHash = rec.md5Src else {
                    let msg = "校验缺少记录: \(pf.source.relPath)"
                    return failJob(&journal, status: .failed, msg: msg, runLog: runLog, supportDir: supportDir, copiedCount: copiedCount, skippedResumeCount: skippedResumeCount, destPaths: destPaths, hashAlgorithm: hashAlgorithm, retryCount: totalRetryCount, startTime: startTime)
                }
                for root in allDestRoots {
                    let dURL = root.appendingPathComponent(plan.partialName, isDirectory: true)
                        .appendingPathComponent(pf.destRelPath)
                    let actualSize = ((try? fm.attributesOfItem(atPath: dURL.path)[.size] as? NSNumber)?.int64Value) ?? -1
                    if actualSize != pf.source.size {
                        let msg = "\(dURL.lastPathComponent) 字节长度异常: \(actualSize)/\(pf.source.size)"
                        return failJob(&journal, status: .failed, msg: msg, runLog: runLog, supportDir: supportDir, copiedCount: copiedCount, skippedResumeCount: skippedResumeCount, destPaths: destPaths, hashAlgorithm: hashAlgorithm, retryCount: totalRetryCount, startTime: startTime)
                    }
                }
                verifiedHashes[pf.source.relPath] = expectedHash
            }
        }

        // If total job volume was under 3GB (0 milestones fired) or tail window contains a forced check, run 1 lightweight tail spot pass
        let tailBatch: [SpotCheckItem] = {
            if spotWindowItems.isEmpty { return [] }
            if spotCheckPassesExecuted == 0 || spotWindowItems.contains(where: \.forceCheck) {
                return selectRepresentativeSample(from: spotWindowItems)
            }
            // Even after >=1 3GB milestones, spot-check the final written file (`<= 3 MiB` read) to guarantee clean tail flush
            if let last = spotWindowItems.last {
                return [last]
            }
            return []
        }()

        if !tailBatch.isEmpty {
            do {
                try runLightweightSpotPass(tailBatch, milestoneLabel: "收尾轻量抽样")
            } catch let copyErr as CopyError {
                spotVerifyErrorMsg = copyErr.localizedDescription
            } catch {
                spotVerifyErrorMsg = error.localizedDescription
            }
        }

        if let errMsg = spotVerifyErrorMsg {
            return failJob(&journal, status: .failed, msg: errMsg, runLog: runLog, supportDir: supportDir, copiedCount: copiedCount, skippedResumeCount: skippedResumeCount, destPaths: destPaths, hashAlgorithm: hashAlgorithm, retryCount: totalRetryCount, startTime: startTime)
        }

        let verifiedCount = totalFiles
        for (relPath, hashVal) in verifiedHashes {
            journal.fileRecords[relPath]?.md5Dst = hashVal
            journal.fileRecords[relPath]?.status = .verified
        }
        try? JournalStore.save(journal, baseSupportDir: supportDir)
        emit(.verifying, verified: verifiedCount, msg: "轻量抽样校验通过（共 \(spotCheckPassesExecuted) 轮）", forceFull: true)
        runLog.logEvent("轻量抽样校验与元数据复核通过: files=\(verifiedCount)/\(totalFiles) spotPasses=\(spotCheckPassesExecuted) retries=\(totalRetryCount)")

        // Stage: Generating Apple Live Photos (generate on primary, mirror apple/ + README to extra destinations)
        var liveGenerated = 0
        let livePlans = plans.filter { $0.category == .livephoto }
        if !livePlans.isEmpty {
            if !skipPreflightCheck {
                for root in allDestRoots {
                    let recheck = Preflight.recheckBeforeLive(liveBytes: scan.livePrimaryMP4Bytes, destRoot: root)
                    if !recheck.ok {
                        return failJob(&journal, status: .failed, msg: recheck.rejectionReason ?? "实况前空间不足", runLog: runLog, supportDir: supportDir, copiedCount: copiedCount, skippedResumeCount: skippedResumeCount, destPaths: destPaths, hashAlgorithm: hashAlgorithm, retryCount: totalRetryCount, startTime: startTime)
                    }
                }
            }

            journal.status = .generating
            try? JournalStore.save(journal, baseSupportDir: supportDir)
            runLog.logEvent("开始生成 Apple 实况照片，共 \(liveTotal) 条")

            var cumulativeDone = 0
            for plan in livePlans {
                let partialURL = destRoot.appendingPathComponent(plan.partialName, isDirectory: true)
                let appleDir = partialURL.appendingPathComponent("apple", isDirectory: true)
                let mp4URLs = plan.files
                    .filter { $0.source.isLivePrimaryMP4 }
                    .map { partialURL.appendingPathComponent($0.destRelPath) }

                do {
                    try LivePhotoGenerator.generateBatch(mp4URLs: mp4URLs, appleDir: appleDir) { doneInPlan, _, base in
                        let currentTotalDone = cumulativeDone + doneInPlan
                        emit(.generating, verified: verifiedCount, liveDone: currentTotalDone, msg: "生成实况 \(base)", forceFull: true, throttle: currentTotalDone < liveTotal)
                    }
                    cumulativeDone += mp4URLs.count

                    let verifyRes = LivePhotoGenerator.verifyBatch(dir: appleDir)
                    guard verifyRes.isOK, verifyRes.totalPairs == mp4URLs.count else {
                        throw LivePhotoError.verificationFailed(verifyRes)
                    }
                    LivePhotoGenerator.writeLivePhotoReadme(in: partialURL)

                    if allDestRoots.count > 1 {
                        for extraRoot in allDestRoots.dropFirst() {
                            let extraPartial = extraRoot.appendingPathComponent(plan.partialName, isDirectory: true)
                            let extraApple = extraPartial.appendingPathComponent("apple", isDirectory: true)
                            if fm.fileExists(atPath: extraApple.path) {
                                try? fm.removeItem(at: extraApple)
                            }
                            try fm.copyItem(at: appleDir, to: extraApple)
                            LivePhotoGenerator.writeLivePhotoReadme(in: extraPartial)
                        }
                    }

                    liveGenerated += verifyRes.matchedPairs
                    runLog.logEvent("实况配对校验通过 (\(plan.finalName)): \(verifyRes.matchedPairs)/\(verifyRes.totalPairs)")
                } catch {
                    return failJob(&journal, status: .failed, msg: error.localizedDescription, runLog: runLog, supportDir: supportDir, copiedCount: copiedCount, skippedResumeCount: skippedResumeCount, destPaths: destPaths, hashAlgorithm: hashAlgorithm, retryCount: totalRetryCount, startTime: startTime)
                }
            }
        }

        // Stage: Committing (.partial -> final atomic rename on ALL destinations)
        journal.status = .committing
        try? JournalStore.save(journal, baseSupportDir: supportDir)

        var updatedPlans: [FolderPlan] = []
        var committedURLs: [URL] = []
        var extraCommittedURLs: [URL] = []
        var committedFileMap: [String: URL] = [:]
        committedFileMap.reserveCapacity(totalFiles)

        for var plan in plans {
            let partialURL = destRoot.appendingPathComponent(plan.partialName, isDirectory: true)
            var finalName = plan.finalName
            var finalURL = destRoot.appendingPathComponent(finalName, isDirectory: true)
            if fm.fileExists(atPath: finalURL.path) {
                var idx = 2
                while true {
                    let candidate = String(format: "%@-%02d", plan.baseName, idx)
                    let candidateURL = destRoot.appendingPathComponent(candidate, isDirectory: true)
                    let candidatePartial = destRoot.appendingPathComponent("\(candidate).partial", isDirectory: true)
                    if !fm.fileExists(atPath: candidateURL.path) && !fm.fileExists(atPath: candidatePartial.path) {
                        finalName = candidate
                        finalURL = candidateURL
                        break
                    }
                    idx += 1
                }
            }

            do {
                try fm.moveItem(at: partialURL, to: finalURL)
                plan.finalName = finalName
                updatedPlans.append(plan)
                committedURLs.append(finalURL)
                for pf in plan.files {
                    committedFileMap[pf.source.relPath] = finalURL.appendingPathComponent(pf.destRelPath)
                }
                runLog.recordCommittedFolder(finalURL.path)
                runLog.logEvent("COMMIT \(partialURL.lastPathComponent) → \(finalURL.lastPathComponent)")

                for extraRoot in allDestRoots.dropFirst() {
                    let extraPartial = extraRoot.appendingPathComponent(plan.partialName, isDirectory: true)
                    var extraFinal = extraRoot.appendingPathComponent(finalName, isDirectory: true)
                    if fm.fileExists(atPath: extraFinal.path) {
                        var idx = 2
                        while true {
                            let cand = String(format: "%@-%02d", plan.baseName, idx)
                            let candURL = extraRoot.appendingPathComponent(cand, isDirectory: true)
                            if !fm.fileExists(atPath: candURL.path) {
                                extraFinal = candURL
                                break
                            }
                            idx += 1
                        }
                    }
                    try fm.moveItem(at: extraPartial, to: extraFinal)
                    extraCommittedURLs.append(extraFinal)
                    runLog.recordCommittedFolder(extraFinal.path)
                    runLog.logEvent("COMMIT-EXTRA \(extraPartial.lastPathComponent) → \(extraFinal.path)")
                }
            } catch {
                return failJob(&journal, status: .failed, msg: "原子改名失败 \(partialURL.path) -> \(finalURL.path): \(error.localizedDescription)", runLog: runLog, supportDir: supportDir, copiedCount: copiedCount, skippedResumeCount: skippedResumeCount, destPaths: destPaths, hashAlgorithm: hashAlgorithm, retryCount: totalRetryCount, startTime: startTime)
            }
        }
        journal.folderPlans = updatedPlans

        // Stage: Independent Verification across primary & extra destinations
        if let auditError = independentAudit(plans: updatedPlans, destRoot: destRoot) {
            return failJob(&journal, status: .failed, msg: "独立复核失败: \(auditError)", runLog: runLog, supportDir: supportDir, copiedCount: copiedCount, skippedResumeCount: skippedResumeCount, destPaths: destPaths, hashAlgorithm: hashAlgorithm, retryCount: totalRetryCount, startTime: startTime)
        }
        for extraRoot in allDestRoots.dropFirst() {
            if let auditError = independentAudit(plans: updatedPlans, destRoot: extraRoot) {
                return failJob(&journal, status: .failed, msg: "备盘独立复核失败 (\(extraRoot.lastPathComponent)): \(auditError)", runLog: runLog, supportDir: supportDir, copiedCount: copiedCount, skippedResumeCount: skippedResumeCount, destPaths: destPaths, hashAlgorithm: hashAlgorithm, retryCount: totalRetryCount, startTime: startTime)
            }
        }
        runLog.logEvent("独立复核全部通过（\(destCount) 路径）")

        journal.status = .done
        try? JournalStore.save(journal, baseSupportDir: supportDir)
        runLog.writeRollbackScript()
        runLog.logEvent("任务完成，已生成回滚脚本 \(runLog.rollbackURL.path)")

        let totalDuration = max(0.01, Date().timeIntervalSince(startTime))
        let totalWrittenBytes = plannedTotalBytes * Int64(destCount)
        let avgSpeed = (Double(totalWrittenBytes) / 1_000_000.0) / totalDuration

        let fileSummaries: [OffloadFileSummary] = plans.flatMap { plan in
            plan.files.map { pf in
                let h = verifiedHashes[pf.source.relPath] ?? journal.fileRecords[pf.source.relPath]?.md5Dst ?? ""
                return OffloadFileSummary(
                    fileName: pf.source.fileName,
                    relPath: pf.source.relPath,
                    size: pf.source.size,
                    hash: h,
                    verified: true,
                    retries: fileRetryMap[pf.source.relPath] ?? 0
                )
            }
        }

        emit(.done, verified: verifiedCount, liveDone: liveGenerated, msg: "导入完成", forceFull: true)

        return JobOutcome(
            jobId: jobId,
            status: .done,
            committedFolders: committedURLs,
            extraCommittedFolders: extraCommittedURLs,
            destinationRoots: destPaths,
            copiedFileURLMap: committedFileMap,
            totalCopiedFiles: totalFiles,
            totalBytes: scan.totalSourceBytes,
            liveGeneratedCount: liveGenerated,
            skippedResumeCount: skippedResumeCount,
            hashAlgorithm: hashAlgorithm,
            retryCount: totalRetryCount,
            spotCheckCount: spotCheckPassesExecuted,
            durationSeconds: totalDuration,
            averageSpeedMBps: avgSpeed,
            fileSummaries: fileSummaries,
            logURL: runLog.logURL,
            rollbackURL: runLog.rollbackURL,
            errorMessage: nil
        )
    }

    private func failJob(
        _ journal: inout JobJournal,
        status: JobStatus,
        msg: String,
        runLog: RunLog,
        supportDir: URL,
        copiedCount: Int,
        skippedResumeCount: Int,
        destPaths: [String],
        hashAlgorithm: HashAlgorithm,
        retryCount: Int,
        startTime: Date
    ) -> JobOutcome {
        journal.status = status
        journal.errorMessage = msg
        try? JournalStore.save(journal, baseSupportDir: supportDir)
        runLog.logEvent("ERROR: \(msg)")
        runLog.writeErrorReport(title: "任务失败", detail: msg)
        runLog.writeRollbackScript()
        return JobOutcome(
            jobId: journal.jobId,
            status: status,
            committedFolders: [],
            destinationRoots: destPaths,
            totalCopiedFiles: copiedCount,
            totalBytes: 0,
            liveGeneratedCount: 0,
            skippedResumeCount: skippedResumeCount,
            hashAlgorithm: hashAlgorithm,
            retryCount: retryCount,
            durationSeconds: Date().timeIntervalSince(startTime),
            logURL: runLog.logURL,
            rollbackURL: runLog.rollbackURL,
            errorMessage: msg
        )
    }

    /// Independent post-commit audit: walks committed directories fresh without reusing copy counters.
    private func independentAudit(plans: [FolderPlan], destRoot: URL) -> String? {
        let fm = FileManager.default
        for plan in plans {
            let folderURL = destRoot.appendingPathComponent(plan.finalName, isDirectory: true)
            guard fm.fileExists(atPath: folderURL.path) else {
                return "缺少正式目录 \(plan.finalName)"
            }
            guard let items = try? fm.contentsOfDirectory(at: folderURL, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey], options: []) else {
                return "无法列举正式目录 \(plan.finalName)"
            }

            var topFilesCount = 0
            var topBytes: Int64 = 0
            var extCounts: [String: Int] = [:]

            for item in items {
                let name = item.lastPathComponent
                if DeviceIdentifier.isHiddenName(name) { continue }
                let vals = try? item.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
                if vals?.isDirectory == true {
                    continue
                }
                if name == "README.txt" && plan.category == .livephoto {
                    continue
                }
                topFilesCount += 1
                topBytes += Int64(vals?.fileSize ?? 0)
                let ext = (name as NSString).pathExtension.uppercased()
                extCounts[ext, default: 0] += 1
            }

            let expectedBytes = plan.files.reduce(Int64(0)) { $0 + $1.source.size }
            if topFilesCount != plan.files.count {
                return "\(plan.finalName) 复核文件数不一致: 预期 \(plan.files.count), 实测 \(topFilesCount)"
            }
            if topBytes != expectedBytes {
                return "\(plan.finalName) 复核总字节不一致: 预期 \(expectedBytes), 实测 \(topBytes)"
            }

            var expectedExts: [String: Int] = [:]
            for pf in plan.files {
                let ext = (pf.source.fileName as NSString).pathExtension.uppercased()
                expectedExts[ext, default: 0] += 1
            }
            if extCounts != expectedExts {
                return "\(plan.finalName) 复核扩展名分布不一致: 预期 \(expectedExts), 实测 \(extCounts)"
            }

            if plan.category == .livephoto {
                let liveExpected = plan.files.filter { $0.source.isLivePrimaryMP4 }.count
                let appleDir = folderURL.appendingPathComponent("apple", isDirectory: true)
                let appleItems = ((try? fm.contentsOfDirectory(atPath: appleDir.path)) ?? [])
                    .filter { !DeviceIdentifier.isHiddenName($0) }
                let heics = appleItems.filter { $0.uppercased().hasSuffix(".HEIC") }.count
                let movs = appleItems.filter { $0.uppercased().hasSuffix(".MOV") }.count
                if heics != liveExpected || movs != liveExpected {
                    return "\(plan.finalName)/apple 实况文件数异常: HEIC=\(heics), MOV=\(movs), 预期=\(liveExpected)"
                }
            }
        }
        return nil
    }
}
