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
}

public struct JobOutcome: Sendable {
    public let jobId: String
    public let status: JobStatus
    public let committedFolders: [URL]
    public let totalCopiedFiles: Int
    public let totalBytes: Int64
    public let liveGeneratedCount: Int
    public let skippedResumeCount: Int
    public let logURL: URL
    public let rollbackURL: URL
    public let errorMessage: String?
}

public final class JobRunner {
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
        progress: ((JobProgress) -> Void)? = nil
    ) -> JobOutcome {
        let fm = FileManager.default
        let sanitizedNote = NoteSanitizer.sanitize(note)
        let jobId = resumingJournal?.jobId ?? UUID().uuidString
        let runLog = RunLog(jobId: jobId, logsDir: logsDir)

        guard !sanitizedNote.isEmpty else {
            let msg = "备注为空或只包含非法字符"
            runLog.logEvent(msg)
            runLog.writeErrorReport(title: "参数错误", detail: msg)
            return JobOutcome(
                jobId: jobId, status: .failed, committedFolders: [],
                totalCopiedFiles: 0, totalBytes: 0, liveGeneratedCount: 0,
                skippedResumeCount: 0, logURL: runLog.logURL, rollbackURL: runLog.rollbackURL,
                errorMessage: msg
            )
        }

        if !skipPreflightCheck {
            let pre = Preflight.check(scans: [scan], destRoot: destRoot)
            if !pre.ok {
                let msg = pre.rejectionReason ?? "预检未通过"
                runLog.logEvent("预检拒绝: \(msg)")
                runLog.writeErrorReport(title: "预检失败", detail: msg)
                return JobOutcome(
                    jobId: jobId, status: .failed, committedFolders: [],
                    totalCopiedFiles: 0, totalBytes: 0, liveGeneratedCount: 0,
                    skippedResumeCount: 0, logURL: runLog.logURL, rollbackURL: runLog.rollbackURL,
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
            runLog.logEvent("断点续传启动 jobId=\(jobId) device=\(scan.device.rawValue) files=\(scan.files.count)")
        } else {
            let effectiveFiles = excludeNonLiveVideos
                ? scan.files.filter { !($0.isVideoAsset && $0.category != .livephoto) && !($0.isSidecar && $0.category != .livephoto) }
                : scan.files

            if effectiveFiles.isEmpty {
                do {
                    try fm.createDirectory(at: destRoot, withIntermediateDirectories: true)
                } catch {
                    let msg = "创建目标目录失败: \(error.localizedDescription)"
                    runLog.logEvent(msg)
                    runLog.writeErrorReport(title: "初始化失败", detail: msg)
                    return JobOutcome(
                        jobId: jobId, status: .failed, committedFolders: [],
                        totalCopiedFiles: 0, totalBytes: 0, liveGeneratedCount: 0,
                        skippedResumeCount: 0, logURL: runLog.logURL, rollbackURL: runLog.rollbackURL,
                        errorMessage: msg
                    )
                }
                runLog.logEvent("跳过原片视频拷贝，准备直接导出 Rec.709（jobId=\(jobId)）")
                runLog.writeRollbackScript()
                progress?(JobProgress(
                    jobId: jobId,
                    stage: .done,
                    copiedCount: 0,
                    totalFiles: 0,
                    verifiedCount: 0,
                    liveCompleted: 0,
                    liveTotal: 0,
                    skippedResumeCount: 0,
                    message: "准备直出 Rec.709"
                ))
                return JobOutcome(
                    jobId: jobId,
                    status: .done,
                    committedFolders: [],
                    totalCopiedFiles: 0,
                    totalBytes: 0,
                    liveGeneratedCount: 0,
                    skippedResumeCount: 0,
                    logURL: runLog.logURL,
                    rollbackURL: runLog.rollbackURL,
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
                status: .copying,
                folderPlans: plans,
                fileRecords: records
            )
            runLog.logEvent("开始新任务 jobId=\(jobId) device=\(scan.device.rawValue) files=\(scan.files.count)")
        }

        do {
            try fm.createDirectory(at: destRoot, withIntermediateDirectories: true)
            for plan in plans {
                let partialURL = destRoot.appendingPathComponent(plan.partialName, isDirectory: true)
                try fm.createDirectory(at: partialURL, withIntermediateDirectories: true)
            }
            try JournalStore.save(journal, baseSupportDir: supportDir)
        } catch {
            let msg = "初始化暂存目录或 journal 失败: \(error.localizedDescription)"
            runLog.logEvent(msg)
            runLog.writeErrorReport(title: "初始化失败", detail: msg)
            return JobOutcome(
                jobId: jobId, status: .failed, committedFolders: [],
                totalCopiedFiles: 0, totalBytes: 0, liveGeneratedCount: 0,
                skippedResumeCount: 0, logURL: runLog.logURL, rollbackURL: runLog.rollbackURL,
                errorMessage: msg
            )
        }

        let totalFiles = plans.reduce(0) { $0 + $1.files.count }
        let liveTotal = scan.livePrimaryCount
        var copiedCount = 0
        var skippedResumeCount = 0
        var newlyCopiedCount = 0

        func emit(_ stage: JobStatus, verified: Int = 0, liveDone: Int = 0, msg: String) {
            progress?(JobProgress(
                jobId: jobId,
                stage: stage,
                copiedCount: copiedCount,
                totalFiles: totalFiles,
                verifiedCount: verified,
                liveCompleted: liveDone,
                liveTotal: liveTotal,
                skippedResumeCount: skippedResumeCount,
                message: msg
            ))
        }

        emit(.copying, msg: "正在拷贝素材…")

        // Stage: Copy into .partial
        do {
            for plan in plans {
                let partialURL = destRoot.appendingPathComponent(plan.partialName, isDirectory: true)
                for pf in plan.files {
                    let srcURL = sourceRoot.appendingPathComponent(pf.source.relPath)
                    let dstURL = partialURL.appendingPathComponent(pf.destRelPath)

                    if let rec = journal.fileRecords[pf.source.relPath],
                       rec.status != .pending,
                       let expectedMD5 = rec.md5Src,
                       fm.fileExists(atPath: dstURL.path),
                       let actual = try? Copier.md5AndSize(of: dstURL),
                       actual.size == pf.source.size,
                       actual.md5 == expectedMD5 {
                        copiedCount += 1
                        skippedResumeCount += 1
                        runLog.logEvent("RESUME-SKIP \(pf.source.relPath) (md5=\(expectedMD5))")
                        emit(.copying, msg: "续传跳过 \(pf.source.fileName)")
                        continue
                    }

                    if let failAfter = failAfterFiles, newlyCopiedCount >= failAfter {
                        throw CopyError.interrupted("模拟中断：已新拷贝 \(newlyCopiedCount) 个文件")
                    }

                    let res = try Copier.copyAndVerify(
                        srcURL: srcURL,
                        dstURL: dstURL,
                        sourceRoot: sourceRoot,
                        expectedSize: pf.source.size,
                        mtime: pf.source.mtime
                    )

                    newlyCopiedCount += 1
                    copiedCount += 1

                    journal.fileRecords[pf.source.relPath] = FileCopyRecord(
                        relPath: pf.source.relPath,
                        folderFinalName: plan.finalName,
                        destRelPath: pf.destRelPath,
                        size: pf.source.size,
                        md5Src: res.md5Src,
                        md5Dst: res.md5Dst,
                        status: .copied
                    )
                    try JournalStore.save(journal, baseSupportDir: supportDir)
                    runLog.logCopy(srcPath: srcURL.path, dstPath: dstURL.path, bytes: res.bytesCopied, md5: res.md5Src)
                    emit(.copying, msg: "已拷贝 \(pf.source.fileName)")
                }
            }
        } catch let copyErr as CopyError {
            switch copyErr {
            case .interrupted(let reason):
                journal.status = .interrupted
                journal.errorMessage = reason
                try? JournalStore.save(journal, baseSupportDir: supportDir)
                runLog.logEvent("INTERRUPTED: \(reason)")
                runLog.writeErrorReport(title: "导入中断（已保留 .partial 供续传）", detail: reason)
                return JobOutcome(
                    jobId: jobId, status: .interrupted, committedFolders: [],
                    totalCopiedFiles: copiedCount, totalBytes: 0, liveGeneratedCount: 0,
                    skippedResumeCount: skippedResumeCount, logURL: runLog.logURL, rollbackURL: runLog.rollbackURL,
                    errorMessage: reason
                )
            case .failed(let reason):
                journal.status = .failed
                journal.errorMessage = reason
                try? JournalStore.save(journal, baseSupportDir: supportDir)
                runLog.logEvent("FAILED: \(reason)")
                runLog.writeErrorReport(title: "拷贝失败", detail: reason)
                return JobOutcome(
                    jobId: jobId, status: .failed, committedFolders: [],
                    totalCopiedFiles: copiedCount, totalBytes: 0, liveGeneratedCount: 0,
                    skippedResumeCount: skippedResumeCount, logURL: runLog.logURL, rollbackURL: runLog.rollbackURL,
                    errorMessage: reason
                )
            }
        } catch {
            let reason = error.localizedDescription
            journal.status = .failed
            journal.errorMessage = reason
            try? JournalStore.save(journal, baseSupportDir: supportDir)
            runLog.logEvent("FAILED: \(reason)")
            runLog.writeErrorReport(title: "拷贝异常", detail: reason)
            return JobOutcome(
                jobId: jobId, status: .failed, committedFolders: [],
                totalCopiedFiles: copiedCount, totalBytes: 0, liveGeneratedCount: 0,
                skippedResumeCount: skippedResumeCount, logURL: runLog.logURL, rollbackURL: runLog.rollbackURL,
                errorMessage: reason
            )
        }

        // Stage: Verifying (count + bytes + parallel multi-core full MD5)
        journal.status = .verifying
        try? JournalStore.save(journal, baseSupportDir: supportDir)
        let verifyConcurrency = HardwareAccelerator.shared.recommendedVerifyConcurrency
        runLog.logEvent("开始全量校验（数量/字节/MD5 · \(verifyConcurrency) 核并发）")

        struct VerifyTaskItem: Sendable {
            let planIndex: Int
            let pf: PlannedFile
            let dstURL: URL
            let expectedMD5: String
        }

        var verifyQueueItems: [VerifyTaskItem] = []
        for (pIdx, plan) in plans.enumerated() {
            let partialURL = destRoot.appendingPathComponent(plan.partialName, isDirectory: true)
            let actualFiles = ((try? fm.contentsOfDirectory(atPath: partialURL.path)) ?? [])
                .filter { !DeviceIdentifier.isHiddenName($0) }
            if actualFiles.count != plan.files.count {
                let msg = "\(plan.partialName) 文件数量不符: 预期 \(plan.files.count), 实际 \(actualFiles.count)"
                return failJob(&journal, status: .failed, msg: msg, runLog: runLog, supportDir: supportDir, copiedCount: copiedCount, skippedResumeCount: skippedResumeCount)
            }

            for pf in plan.files {
                let dstURL = partialURL.appendingPathComponent(pf.destRelPath)
                guard let rec = journal.fileRecords[pf.source.relPath],
                      let expectedMD5 = rec.md5Src else {
                    let msg = "校验缺少记录: \(pf.source.relPath)"
                    return failJob(&journal, status: .failed, msg: msg, runLog: runLog, supportDir: supportDir, copiedCount: copiedCount, skippedResumeCount: skippedResumeCount)
                }
                verifyQueueItems.append(VerifyTaskItem(planIndex: pIdx, pf: pf, dstURL: dstURL, expectedMD5: expectedMD5))
            }
        }

        let verifyLock = NSLock()
        let verifySem = DispatchSemaphore(value: verifyConcurrency)
        let verifyGroup = DispatchGroup()
        let verifyWorkerQueue = DispatchQueue(label: "io.github.ditautoimport.verify", qos: .userInitiated, attributes: .concurrent)

        var verifiedCount = 0
        var verifyFailureMsg: String?
        var verifiedMD5s: [String: String] = [:]

        for item in verifyQueueItems {
            verifyLock.lock()
            let failedAlready = (verifyFailureMsg != nil)
            verifyLock.unlock()
            if failedAlready { break }

            verifySem.wait()
            verifyGroup.enter()
            verifyWorkerQueue.async {
                defer {
                    verifySem.signal()
                    verifyGroup.leave()
                }
                verifyLock.lock()
                let stopEarly = (verifyFailureMsg != nil)
                verifyLock.unlock()
                if stopEarly { return }

                do {
                    let check = try Copier.md5AndSize(of: item.dstURL)
                    if check.size != item.pf.source.size || check.md5 != item.expectedMD5 {
                        let msg = "校验失败 \(item.pf.destRelPath): size=\(check.size)/\(item.pf.source.size), md5=\(check.md5)/\(item.expectedMD5)"
                        verifyLock.lock()
                        if verifyFailureMsg == nil { verifyFailureMsg = msg }
                        verifyLock.unlock()
                        return
                    }
                    verifyLock.lock()
                    verifiedMD5s[item.pf.source.relPath] = check.md5
                    verifiedCount += 1
                    let vCount = verifiedCount
                    verifyLock.unlock()
                    emit(.verifying, verified: vCount, msg: "已校验 \(item.pf.source.fileName)")
                } catch {
                    let msg = "校验读取异常 \(item.pf.destRelPath): \(error.localizedDescription)"
                    verifyLock.lock()
                    if verifyFailureMsg == nil { verifyFailureMsg = msg }
                    verifyLock.unlock()
                }
            }
        }
        verifyGroup.wait()

        if let errMsg = verifyFailureMsg {
            return failJob(&journal, status: .failed, msg: errMsg, runLog: runLog, supportDir: supportDir, copiedCount: copiedCount, skippedResumeCount: skippedResumeCount)
        }
        for (relPath, md5Val) in verifiedMD5s {
            journal.fileRecords[relPath]?.md5Dst = md5Val
            journal.fileRecords[relPath]?.status = .verified
        }
        try? JournalStore.save(journal, baseSupportDir: supportDir)
        runLog.logEvent("全量校验通过: \(verifiedCount)/\(totalFiles)")

        // Stage: Generating Apple Live Photos
        var liveGenerated = 0
        let livePlans = plans.filter { $0.category == .livephoto }
        if !livePlans.isEmpty {
            if !skipPreflightCheck {
                let recheck = Preflight.recheckBeforeLive(liveBytes: scan.livePrimaryMP4Bytes, destRoot: destRoot)
                if !recheck.ok {
                    return failJob(&journal, status: .failed, msg: recheck.rejectionReason ?? "实况前空间不足", runLog: runLog, supportDir: supportDir, copiedCount: copiedCount, skippedResumeCount: skippedResumeCount)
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
                        emit(.generating, verified: verifiedCount, liveDone: currentTotalDone, msg: "生成实况 \(base)")
                    }
                    cumulativeDone += mp4URLs.count

                    let verifyRes = LivePhotoGenerator.verifyBatch(dir: appleDir)
                    guard verifyRes.isOK, verifyRes.totalPairs == mp4URLs.count else {
                        throw LivePhotoError.verificationFailed(verifyRes)
                    }
                    LivePhotoGenerator.writeLivePhotoReadme(in: partialURL)
                    liveGenerated += verifyRes.matchedPairs
                    runLog.logEvent("实况配对校验通过 (\(plan.finalName)): \(verifyRes.matchedPairs)/\(verifyRes.totalPairs)")
                } catch {
                    return failJob(&journal, status: .failed, msg: error.localizedDescription, runLog: runLog, supportDir: supportDir, copiedCount: copiedCount, skippedResumeCount: skippedResumeCount)
                }
            }
        }

        // Stage: Committing (.partial -> final atomic rename)
        journal.status = .committing
        try? JournalStore.save(journal, baseSupportDir: supportDir)

        var updatedPlans: [FolderPlan] = []
        var committedURLs: [URL] = []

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
                runLog.recordCommittedFolder(finalURL.path)
                runLog.logEvent("COMMIT \(partialURL.lastPathComponent) → \(finalURL.lastPathComponent)")
            } catch {
                return failJob(&journal, status: .failed, msg: "原子改名失败 \(partialURL.path) -> \(finalURL.path): \(error.localizedDescription)", runLog: runLog, supportDir: supportDir, copiedCount: copiedCount, skippedResumeCount: skippedResumeCount)
            }
        }
        journal.folderPlans = updatedPlans

        // Stage: Independent Verification (re-walk committed dirs independently)
        if let auditError = independentAudit(plans: updatedPlans, destRoot: destRoot) {
            return failJob(&journal, status: .failed, msg: "独立复核失败: \(auditError)", runLog: runLog, supportDir: supportDir, copiedCount: copiedCount, skippedResumeCount: skippedResumeCount)
        }
        runLog.logEvent("独立复核全部通过")

        journal.status = .done
        try? JournalStore.save(journal, baseSupportDir: supportDir)
        runLog.writeRollbackScript()
        runLog.logEvent("任务完成，已生成回滚脚本 \(runLog.rollbackURL.path)")

        emit(.done, verified: verifiedCount, liveDone: liveGenerated, msg: "导入完成")

        return JobOutcome(
            jobId: jobId,
            status: .done,
            committedFolders: committedURLs,
            totalCopiedFiles: totalFiles,
            totalBytes: scan.totalSourceBytes,
            liveGeneratedCount: liveGenerated,
            skippedResumeCount: skippedResumeCount,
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
        skippedResumeCount: Int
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
            totalCopiedFiles: copiedCount,
            totalBytes: 0,
            liveGeneratedCount: 0,
            skippedResumeCount: skippedResumeCount,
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
