import Foundation

public struct Rec709ExportOutcome: Sendable {
    public let committedFolders: [URL]
    public let doneCount: Int
    public let failCount: Int
    public let cancelled: Bool

    public init(committedFolders: [URL], doneCount: Int, failCount: Int, cancelled: Bool) {
        self.committedFolders = committedFolders
        self.doneCount = doneCount
        self.failCount = failCount
        self.cancelled = cancelled
    }
}

/// Exports card videos directly to top-level `{device}-{yyyyMMdd}-709-{note}` folders
/// using strict `.partial` staging + atomic commit + collision `-02` naming.
/// Automatically prefers already-copied local SSD files (`localSourceOverrides`) when available
/// and runs 2 concurrent VideoToolbox hardware pipelines on Metal GPU Macs.
public enum Rec709ImportExporter {
    public static func export(
        scan: ScanResult,
        note: String,
        destRoot: URL,
        codec: TranscodeCodecPreset,
        inputColorOverride: ColorSpaceProfile?,
        reservedFolderNames: inout Set<String>,
        runner: TranscodeRunner,
        localSourceOverrides: [String: URL] = [:],
        maxParallelClips: Int = 2,
        isCancelledCheck: (() -> Bool)? = nil,
        progress: ((Double, String) -> Void)? = nil
    ) -> Rec709ExportOutcome {
        let fm = FileManager.default
        let sanitizedNote = NoteSanitizer.sanitize(note)
        guard !sanitizedNote.isEmpty else {
            return Rec709ExportOutcome(committedFolders: [], doneCount: 0, failCount: 0, cancelled: false)
        }

        // Only regular non-live videos are restored to Rec.709 (3.04s DJI live clips remain Live Photos)
        let regularVideos = scan.files.filter { $0.isVideoAsset && $0.category != .livephoto }
        guard !regularVideos.isEmpty else {
            return Rec709ExportOutcome(committedFolders: [], doneCount: 0, failCount: 0, cancelled: false)
        }

        let resolvedInput = inputColorOverride ?? scan.detectedVideoColorSpace
        let grading: ColorGradingConfig = (resolvedInput == .rec709)
            ? ColorGradingConfig(enableCST: false)
            : ColorGradingConfig(
                enableCST: true,
                inputSpace: resolvedInput,
                advancedOutputEnabled: false,
                outputSpace: .rec709,
                lutID: nil
            )

        // Prewarm CST cube once on main entry before parallel workers start
        if grading.hasActiveCST {
            _ = ColorPipeline.cstCubeData(
                from: grading.inputSpace,
                to: grading.effectiveOutputSpace,
                applyToneMapping: grading.applyToneMapping
            )
        }

        var byDate: [String: [SourceFile]] = [:]
        for v in regularVideos {
            byDate[v.shootDate, default: []].append(v)
        }
        let sortedDates = byDate.keys.sorted()

        let prefix = scan.effectivePrefix
        let totalCount = regularVideos.count
        let sourceRoot = URL(fileURLWithPath: scan.rootPath, isDirectory: true)
        let csLabel = (resolvedInput == .rec709) ? "Rec.709 直转" : "\(resolvedInput.shortBadge)→709"

        let useParallel = HardwareAccelerator.shared.capabilities.hasMetalGPU && maxParallelClips > 1 &&
            (codec.isProRes || codec.supportsNativeColorPass)
        let concurrency = useParallel ? min(maxParallelClips, 2) : 1

        try? fm.createDirectory(at: destRoot, withIntermediateDirectories: true)

        var doneCount = 0
        var failCount = 0
        var cancelled = false
        var committedFolders: [URL] = []
        var completedBeforeGroup = 0

        for shootDate in sortedDates {
            if isCancelledCheck?() == true {
                cancelled = true
                break
            }
            guard let groupFiles = byDate[shootDate]?.sorted(by: { $0.relPath < $1.relPath }),
                  !groupFiles.isEmpty else { continue }

            let baseName = "\(prefix)-\(shootDate)-\(DITConfig.token709)-\(sanitizedNote)"
            let finalName = Planner.resolveUniqueFolderName(
                baseName: baseName,
                destRoot: destRoot,
                reservedNames: &reservedFolderNames,
                fm: fm
            )
            let partialURL = destRoot.appendingPathComponent("\(finalName).partial", isDirectory: true)
            let finalURL = destRoot.appendingPathComponent(finalName, isDirectory: true)

            try? fm.removeItem(at: partialURL)
            do {
                try fm.createDirectory(at: partialURL, withIntermediateDirectories: true)
            } catch {
                failCount += groupFiles.count
                completedBeforeGroup += groupFiles.count
                continue
            }

            let groupCount = groupFiles.count
            let groupLock = NSLock()
            var clipFractions = [Double](repeating: 0.0, count: groupCount)
            var groupSucceeded = 0
            var groupFailed = 0
            var groupCancelled = false
            var lastEmit = Date.distantPast

            runner.clearChildRunners()
            let sem = DispatchSemaphore(value: min(concurrency, groupCount))
            let grp = DispatchGroup()
            let workerQueue = DispatchQueue(label: "io.github.ditautoimport.rec709.pool", qos: .userInitiated, attributes: .concurrent)

            for (localIdx, src) in groupFiles.enumerated() {
                groupLock.lock()
                let stopNow = groupCancelled || (isCancelledCheck?() == true)
                if stopNow { groupCancelled = true }
                groupLock.unlock()
                if stopNow { break }

                sem.wait()
                grp.enter()
                workerQueue.async {
                    defer {
                        sem.signal()
                        grp.leave()
                    }
                    groupLock.lock()
                    let abort = groupCancelled || (isCancelledCheck?() == true)
                    if abort { groupCancelled = true }
                    groupLock.unlock()
                    if abort { return }

                    // Prefer fast local SSD copy when available (`.both` mode), fallback to source card
                    let resolvedSourceURL: URL = {
                        if let localURL = localSourceOverrides[src.relPath],
                           FileManager.default.fileExists(atPath: localURL.path) {
                            return localURL
                        }
                        return sourceRoot.appendingPathComponent(src.relPath)
                    }()

                    let workerRunner = (concurrency == 1) ? runner : TranscodeRunner()
                    if workerRunner !== runner {
                        runner.registerChildRunner(workerRunner)
                    }

                    let globalDisplayIdx = completedBeforeGroup + localIdx + 1
                    let msg = "输出 -709- [\(globalDisplayIdx)/\(totalCount)] \(src.fileName) (\(csLabel))"

                    groupLock.lock()
                    let startOverall = (Double(completedBeforeGroup) + clipFractions.reduce(0, +)) / Double(totalCount)
                    groupLock.unlock()
                    progress?(startOverall, msg)

                    let tcOpts = TranscodeOptions(
                        codecPreset: codec,
                        format: codec.defaultContainer,
                        grading: grading,
                        outputDir: partialURL
                    )

                    do {
                        _ = try workerRunner.transcode(sourceURL: resolvedSourceURL, options: tcOpts) { p in
                            groupLock.lock()
                            clipFractions[localIdx] = p.fraction
                            let now = Date()
                            let shouldFire = now.timeIntervalSince(lastEmit) >= 0.10 || p.fraction >= 0.999
                            if shouldFire { lastEmit = now }
                            let overall = (Double(completedBeforeGroup) + clipFractions.reduce(0, +)) / Double(totalCount)
                            groupLock.unlock()
                            if shouldFire {
                                progress?(overall, msg)
                            }
                        }
                        groupLock.lock()
                        clipFractions[localIdx] = 1.0
                        groupSucceeded += 1
                        doneCount += 1
                        let finOverall = (Double(completedBeforeGroup) + clipFractions.reduce(0, +)) / Double(totalCount)
                        groupLock.unlock()
                        progress?(finOverall, msg)
                    } catch TranscodeError.cancelled {
                        groupLock.lock()
                        groupCancelled = true
                        groupLock.unlock()
                    } catch {
                        groupLock.lock()
                        clipFractions[localIdx] = 1.0
                        groupFailed += 1
                        failCount += 1
                        groupLock.unlock()
                    }
                }
            }

            grp.wait()
            runner.clearChildRunners()
            if groupCancelled { cancelled = true }
            completedBeforeGroup += groupCount

            if cancelled && groupSucceeded == 0 {
                try? fm.removeItem(at: partialURL)
                break
            }

            if groupSucceeded > 0 {
                do {
                    try fm.moveItem(at: partialURL, to: finalURL)
                    committedFolders.append(finalURL)
                } catch {
                    try? fm.removeItem(at: partialURL)
                    failCount += groupSucceeded
                    doneCount = max(0, doneCount - groupSucceeded)
                }
            } else {
                try? fm.removeItem(at: partialURL)
            }

            if cancelled {
                break
            }
        }

        return Rec709ExportOutcome(
            committedFolders: committedFolders,
            doneCount: doneCount,
            failCount: failCount,
            cancelled: cancelled
        )
    }
}
