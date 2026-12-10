import Foundation

public struct PreflightCheckResult: Sendable {
    public let ok: Bool
    public let requiredBytes: Int64
    public let availableBytes: Int64
    public let deficitBytes: Int64
    public let rejectionReason: String?

    public init(ok: Bool, requiredBytes: Int64, availableBytes: Int64, deficitBytes: Int64, rejectionReason: String?) {
        self.ok = ok
        self.requiredBytes = requiredBytes
        self.availableBytes = availableBytes
        self.deficitBytes = deficitBytes
        self.rejectionReason = rejectionReason
    }

    public var deficitGB: Double {
        Double(deficitBytes) / 1_000_000_000.0
    }
}

public enum Preflight {
    public static func check(scans: [ScanResult], destRoot: URL) -> PreflightCheckResult {
        let totalSource = scans.reduce(Int64(0)) { $0 + $1.totalSourceBytes }
        let totalLive = scans.reduce(Int64(0)) { $0 + $1.livePrimaryMP4Bytes }
        let requiredBytes = totalSource + totalLive + DITConfig.safetyMarginBytes

        let destVolume = existingAncestor(for: destRoot)
        let destRes = try? destVolume.resourceValues(forKeys: [.volumeUUIDStringKey])
        let destUUID = destRes?.volumeUUIDString
        let resolvedDest = destRoot.resolvingSymlinksInPath().standardizedFileURL.path

        for scan in scans {
            if let dUUID = destUUID, !scan.volumeUUID.isEmpty, dUUID == scan.volumeUUID {
                return PreflightCheckResult(
                    ok: false,
                    requiredBytes: requiredBytes,
                    availableBytes: availableVolumeBytes(at: destRoot),
                    deficitBytes: 0,
                    rejectionReason: "目标路径与源设备(\(scan.volumeName))位于同一卷，硬拒绝防止自我拷贝"
                )
            }
            let srcResolved = URL(fileURLWithPath: scan.rootPath).resolvingSymlinksInPath().standardizedFileURL.path
            if resolvedDest == srcResolved || resolvedDest.hasPrefix(srcResolved.hasSuffix("/") ? srcResolved : srcResolved + "/") {
                return PreflightCheckResult(
                    ok: false,
                    requiredBytes: requiredBytes,
                    availableBytes: availableVolumeBytes(at: destRoot),
                    deficitBytes: 0,
                    rejectionReason: "目标路径不能位于源目录(\(scan.volumeName))内部"
                )
            }
        }

        let avail = availableVolumeBytes(at: destRoot)
        if avail < requiredBytes {
            let deficit = requiredBytes - avail
            return PreflightCheckResult(
                ok: false,
                requiredBytes: requiredBytes,
                availableBytes: avail,
                deficitBytes: deficit,
                rejectionReason: String(format: "目标卷空间不足，还差 %.2f GB", Double(deficit) / 1_000_000_000.0)
            )
        }

        return PreflightCheckResult(
            ok: true,
            requiredBytes: requiredBytes,
            availableBytes: avail,
            deficitBytes: 0,
            rejectionReason: nil
        )
    }

    public static func checkMultiple(scans: [ScanResult], destRoots: [URL]) -> [PreflightCheckResult] {
        var seenPaths: Set<String> = []
        var results: [PreflightCheckResult] = []
        for dest in destRoots {
            let stdPath = dest.resolvingSymlinksInPath().standardizedFileURL.path
            if seenPaths.contains(stdPath) {
                results.append(PreflightCheckResult(
                    ok: false,
                    requiredBytes: 0,
                    availableBytes: availableVolumeBytes(at: dest),
                    deficitBytes: 0,
                    rejectionReason: "存在重复的目标路径: \(dest.lastPathComponent)"
                ))
                continue
            }
            seenPaths.insert(stdPath)
            results.append(check(scans: scans, destRoot: dest))
        }
        return results
    }

    public static func recheckBeforeLive(liveBytes: Int64, destRoot: URL) -> PreflightCheckResult {
        let required = liveBytes + DITConfig.safetyMarginBytes
        let avail = availableVolumeBytes(at: destRoot)
        if avail < required {
            let deficit = required - avail
            return PreflightCheckResult(
                ok: false,
                requiredBytes: required,
                availableBytes: avail,
                deficitBytes: deficit,
                rejectionReason: String(format: "生成实况照片前复检空间不足，还差 %.2f GB", Double(deficit) / 1_000_000_000.0)
            )
        }
        return PreflightCheckResult(ok: true, requiredBytes: required, availableBytes: avail, deficitBytes: 0, rejectionReason: nil)
    }

    public static func availableVolumeBytes(at url: URL) -> Int64 {
        let target = existingAncestor(for: url)
        let vals = try? target.resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey
        ])
        if let important = vals?.volumeAvailableCapacityForImportantUsage, important > 0 {
            return important
        }
        if let cap = vals?.volumeAvailableCapacity {
            return Int64(cap)
        }
        return 0
    }

    private static func existingAncestor(for url: URL) -> URL {
        let fm = FileManager.default
        var current = url.standardizedFileURL
        while !fm.fileExists(atPath: current.path) {
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path { break }
            current = parent
        }
        return current
    }
}
