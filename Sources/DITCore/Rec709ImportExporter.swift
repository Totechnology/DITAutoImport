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
public enum Rec709ImportExporter {
    public static func export(
        scan: ScanResult,
        note: String,
        destRoot: URL,
        codec: TranscodeCodecPreset,
        inputColorOverride: ColorSpaceProfile?,
        reservedFolderNames: inout Set<String>,
        runner: TranscodeRunner,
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

        var byDate: [String: [SourceFile]] = [:]
        for v in regularVideos {
            byDate[v.shootDate, default: []].append(v)
        }
        let sortedDates = byDate.keys.sorted()

        let prefix = scan.effectivePrefix
        let totalCount = regularVideos.count
        var processedIndex = 0
        var doneCount = 0
        var failCount = 0
        var cancelled = false
        var committedFolders: [URL] = []
        let sourceRoot = URL(fileURLWithPath: scan.rootPath, isDirectory: true)

        try? fm.createDirectory(at: destRoot, withIntermediateDirectories: true)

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
                continue
            }

            var groupSucceeded = 0
            for src in groupFiles {
                if isCancelledCheck?() == true {
                    cancelled = true
                    break
                }

                let srcURL = sourceRoot.appendingPathComponent(src.relPath)
                let csLabel = (resolvedInput == .rec709) ? "Rec.709 直转" : "\(resolvedInput.shortBadge)→709"
                let idxForMsg = processedIndex + 1
                let msg = "输出 -709- [\(idxForMsg)/\(totalCount)] \(src.fileName) (\(csLabel))"
                progress?(Double(processedIndex) / Double(totalCount), msg)

                let tcOpts = TranscodeOptions(
                    codecPreset: codec,
                    format: codec.defaultContainer,
                    grading: grading,
                    outputDir: partialURL
                )
                do {
                    _ = try runner.transcode(sourceURL: srcURL, options: tcOpts) { p in
                        let overall = (Double(processedIndex) + p.fraction) / Double(totalCount)
                        progress?(overall, msg)
                    }
                    groupSucceeded += 1
                    doneCount += 1
                } catch TranscodeError.cancelled {
                    cancelled = true
                    break
                } catch {
                    failCount += 1
                }
                processedIndex += 1
            }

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
