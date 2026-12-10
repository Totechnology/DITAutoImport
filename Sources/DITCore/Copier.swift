import Foundation
import CryptoKit

public enum HashAlgorithm: String, Codable, CaseIterable, Identifiable, Sendable {
    case md5
    case sha256

    public var id: String { rawValue }

    public var shortName: String {
        switch self {
        case .md5: return "MD5"
        case .sha256: return "SHA-256"
        }
    }

    public var displayName: String {
        switch self {
        case .md5: return "MD5 · 高速校验"
        case .sha256: return "SHA-256 · 严格校验"
        }
    }
}

public enum CopyError: Error, LocalizedError {
    case interrupted(String)
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .interrupted(let msg): return "导入中断: \(msg)"
        case .failed(let msg): return "导入失败: \(msg)"
        }
    }
}

public struct CopyFileResult: Sendable {
    public let bytesCopied: Int64
    public let md5Src: String
    public let md5Dst: String
    public let retryCount: Int

    public init(bytesCopied: Int64, md5Src: String, md5Dst: String, retryCount: Int = 0) {
        self.bytesCopied = bytesCopied
        self.md5Src = md5Src
        self.md5Dst = md5Dst
        self.retryCount = retryCount
    }
}

public struct MultiCopyFileResult: Sendable {
    public let bytesCopied: Int64
    public let algorithm: HashAlgorithm
    public let srcHash: String
    /// Lightweight 3-window (Head/Mid/Tail 1 MiB each) digest computed zero-cost during source read (`srcHash` when `<= 3 MiB`).
    public let sampleHash: String
    public let dstHashes: [String]
    public let retryCount: Int
}

public enum Copier {
    /// Files `<= 3 MiB` use their full digest; larger files use 3 disjoint `1 MiB` windows (Head / Mid / Tail).
    public static let spotWindowBytes: Int64 = 1024 * 1024
    public static let spotFullHashThresholdBytes: Int64 = 3 * 1024 * 1024

    public static func spotSampleRanges(for expectedSize: Int64) -> [Range<Int64>] {
        guard expectedSize > spotFullHashThresholdBytes else {
            return [0..<max(0, expectedSize)]
        }
        let w = spotWindowBytes
        let midStart = (expectedSize / 2) - (w / 2)
        let tailStart = expectedSize - w
        return [
            0..<w,
            midStart..<(midStart + w),
            tailStart..<expectedSize
        ]
    }
    /// Copies `srcURL` to `dstURL` in 8 MiB chunks, computing source hash while reading,
    /// setting destination mtime, then re-reading destination to verify size and hash with automatic retry on mismatch.
    /// Source is opened strictly read-only and never modified.
    public static func copyAndVerify(
        srcURL: URL,
        dstURL: URL,
        sourceRoot: URL,
        expectedSize: Int64,
        mtime: Date,
        algorithm: HashAlgorithm = .md5,
        maxRetries: Int = 3
    ) throws -> CopyFileResult {
        let multi = try copyToMultipleAndVerify(
            srcURL: srcURL,
            dstURLs: [dstURL],
            sourceRoot: sourceRoot,
            expectedSize: expectedSize,
            mtime: mtime,
            algorithm: algorithm,
            maxRetries: maxRetries
        )
        return CopyFileResult(
            bytesCopied: multi.bytesCopied,
            md5Src: multi.srcHash,
            md5Dst: multi.dstHashes.first ?? multi.srcHash,
            retryCount: multi.retryCount
        )
    }

    /// Single-read, concurrent multi-destination copy with pre/post hash comparison and automatic per-destination re-copy on mismatch.
    public static func copyToMultipleAndVerify(
        srcURL: URL,
        dstURLs: [URL],
        sourceRoot: URL,
        expectedSize: Int64,
        mtime: Date,
        algorithm: HashAlgorithm = .md5,
        maxRetries: Int = 3,
        verifyImmediately: Bool = true,
        syncOnClose: Bool = true,
        simulateCorruptOnceDestIndex: Int? = nil,
        onDestBytes: ((Int, Int64) -> Void)? = nil
    ) throws -> MultiCopyFileResult {
        guard !dstURLs.isEmpty else {
            throw CopyError.failed("未指定任何目标路径")
        }

        let fm = FileManager.default
        for dstURL in dstURLs {
            let parentDir = dstURL.deletingLastPathComponent()
            do {
                try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)
            } catch {
                throw CopyError.failed("无法创建目标目录 \(parentDir.path): \(error.localizedDescription)")
            }
            if fm.fileExists(atPath: dstURL.path) {
                try? fm.removeItem(at: dstURL)
            }
        }

        let srcHandle: FileHandle
        do {
            srcHandle = try FileHandle(forReadingFrom: srcURL)
        } catch {
            if !fm.fileExists(atPath: sourceRoot.path) || !fm.fileExists(atPath: srcURL.path) {
                throw CopyError.interrupted("源设备或源文件已断开: \(srcURL.lastPathComponent)")
            }
            throw CopyError.failed("无法只读打开源文件 \(srcURL.path): \(error.localizedDescription)")
        }
        defer { try? srcHandle.close() }

        var dstHandles: [FileHandle] = []
        dstHandles.reserveCapacity(dstURLs.count)
        for dstURL in dstURLs {
            guard fm.createFile(atPath: dstURL.path, contents: nil) else {
                for h in dstHandles { try? h.close() }
                throw CopyError.failed("无法创建目标文件 \(dstURL.path)")
            }
            do {
                dstHandles.append(try FileHandle(forWritingTo: dstURL))
            } catch {
                for h in dstHandles { try? h.close() }
                throw CopyError.failed("无法打开目标文件写入 \(dstURL.path): \(error.localizedDescription)")
            }
        }

        var md5Hasher = Insecure.MD5()
        var shaHasher = SHA256()
        var sampleMD5Hasher = Insecure.MD5()
        var sampleSHAHasher = SHA256()
        let useWindowSample = expectedSize > spotFullHashThresholdBytes
        let sampleRanges = useWindowSample ? spotSampleRanges(for: expectedSize) : []
        var totalRead: Int64 = 0
        var perDestWritten = [Int64](repeating: 0, count: dstURLs.count)
        let writeQueue = DispatchQueue(label: "io.github.ditautoimport.multiwrite", qos: .userInitiated, attributes: .concurrent)

        do {
            while true {
                let chunk: Data
                do {
                    chunk = try srcHandle.read(upToCount: DITConfig.copyChunkSize) ?? Data()
                } catch {
                    for h in dstHandles { try? h.close() }
                    if !fm.fileExists(atPath: sourceRoot.path) {
                        throw CopyError.interrupted("读取源数据时设备拔出: \(srcURL.lastPathComponent)")
                    }
                    throw CopyError.failed("读取源文件出错 \(srcURL.lastPathComponent): \(error.localizedDescription)")
                }

                if chunk.isEmpty { break }

                let chunkStart = totalRead
                let chunkEnd = chunkStart + Int64(chunk.count)

                switch algorithm {
                case .md5: md5Hasher.update(data: chunk)
                case .sha256: shaHasher.update(data: chunk)
                }

                if useWindowSample {
                    for range in sampleRanges {
                        let lo = max(chunkStart, range.lowerBound)
                        let hi = min(chunkEnd, range.upperBound)
                        if lo < hi {
                            let subStart = chunk.startIndex + Int(lo - chunkStart)
                            let subEnd = chunk.startIndex + Int(hi - chunkStart)
                            let slice = chunk[subStart..<subEnd]
                            switch algorithm {
                            case .md5: sampleMD5Hasher.update(data: slice)
                            case .sha256: sampleSHAHasher.update(data: slice)
                            }
                        }
                    }
                }
                totalRead = chunkEnd

                if dstHandles.count == 1 {
                    try dstHandles[0].write(contentsOf: chunk)
                    perDestWritten[0] += Int64(chunk.count)
                    onDestBytes?(0, perDestWritten[0])
                } else {
                    let grp = DispatchGroup()
                    let errLock = NSLock()
                    var firstErr: Error?
                    for idx in 0..<dstHandles.count {
                        let handle = dstHandles[idx]
                        let dstPath = dstURLs[idx].path
                        grp.enter()
                        writeQueue.async {
                            defer { grp.leave() }
                            do {
                                try handle.write(contentsOf: chunk)
                                errLock.lock()
                                perDestWritten[idx] += Int64(chunk.count)
                                let written = perDestWritten[idx]
                                errLock.unlock()
                                onDestBytes?(idx, written)
                            } catch {
                                errLock.lock()
                                if firstErr == nil {
                                    firstErr = CopyError.failed("写入目标文件出错 \(dstPath): \(error.localizedDescription)")
                                }
                                errLock.unlock()
                            }
                        }
                    }
                    grp.wait()
                    if let e = firstErr {
                        throw e
                    }
                }
            }

            for h in dstHandles {
                if syncOnClose {
                    try h.synchronize()
                }
                try h.close()
            }
        } catch let err as CopyError {
            for h in dstHandles { try? h.close() }
            throw err
        } catch {
            for h in dstHandles { try? h.close() }
            throw CopyError.failed("写入目标文件出错 \(srcURL.lastPathComponent): \(error.localizedDescription)")
        }

        for dstURL in dstURLs {
            try? fm.setAttributes([.modificationDate: mtime], ofItemAtPath: dstURL.path)
        }

        let srcHash: String = {
            switch algorithm {
            case .md5: return digestHex(md5Hasher.finalize())
            case .sha256: return digestHex(shaHasher.finalize())
            }
        }()

        let computedSampleHash: String = {
            guard useWindowSample else { return srcHash }
            switch algorithm {
            case .md5: return digestHex(sampleMD5Hasher.finalize())
            case .sha256: return digestHex(sampleSHAHasher.finalize())
            }
        }()

        guard totalRead == expectedSize else {
            throw CopyError.failed("\(srcURL.lastPathComponent) 字节数不一致: 源预期 \(expectedSize), 读取 \(totalRead)")
        }

        // Deterministic test hook: corrupt 1 byte on target dest before post-copy verification
        if let corruptIdx = simulateCorruptOnceDestIndex, corruptIdx >= 0, corruptIdx < dstURLs.count {
            corruptOneByteForTest(at: dstURLs[corruptIdx])
        }

        if !verifyImmediately {
            return MultiCopyFileResult(
                bytesCopied: totalRead,
                algorithm: algorithm,
                srcHash: srcHash,
                sampleHash: computedSampleHash,
                dstHashes: [String](repeating: srcHash, count: dstURLs.count),
                retryCount: 0
            )
        }

        var dstHashes = [String](repeating: "", count: dstURLs.count)
        var totalRetries = 0

        for idx in 0..<dstURLs.count {
            let dstURL = dstURLs[idx]
            var verified = false
            var lastMismatch = ""

            for attempt in 0...max(0, maxRetries) {
                if attempt > 0 {
                    totalRetries += 1
                    try? fm.removeItem(at: dstURL)
                    let rewritten = try copySingleDestination(
                        srcURL: srcURL,
                        dstURL: dstURL,
                        sourceRoot: sourceRoot,
                        mtime: mtime
                    )
                    if rewritten != expectedSize {
                        lastMismatch = "重拷第 \(attempt) 次字节数不一致 (\(rewritten)/\(expectedSize))"
                        continue
                    }
                }

                let check = try hashAndSize(of: dstURL, algorithm: algorithm)
                if check.size == expectedSize && check.hash == srcHash {
                    dstHashes[idx] = check.hash
                    verified = true
                    break
                } else {
                    lastMismatch = "\(dstURL.lastPathComponent) \(algorithm.shortName) 校验不通过: 源 \(srcHash) != 目标 \(check.hash) (size \(check.size)/\(expectedSize))"
                }
            }

            if !verified {
                throw CopyError.failed("\(lastMismatch)（已自动重拷 \(maxRetries) 次仍失败）")
            }
        }

        return MultiCopyFileResult(
            bytesCopied: totalRead,
            algorithm: algorithm,
            srcHash: srcHash,
            sampleHash: computedSampleHash,
            dstHashes: dstHashes,
            retryCount: totalRetries
        )
    }

    /// Lightweight spot-sample verification (`<= 3 MiB` Head/Mid/Tail read regardless of file size).
    /// Returns `(ok: true, detail: "")` when size and sample digest match.
    public static func spotVerifyDestination(
        at url: URL,
        expectedSize: Int64,
        expectedFullHash: String,
        expectedSampleHash: String?,
        algorithm: HashAlgorithm
    ) throws -> (ok: Bool, detail: String) {
        let fm = FileManager.default
        guard let attrs = try? fm.attributesOfItem(atPath: url.path),
              let actualSize = (attrs[.size] as? NSNumber)?.int64Value else {
            return (false, "目标文件不存在或无法读取大小: \(url.lastPathComponent)")
        }
        guard actualSize == expectedSize else {
            return (false, "\(url.lastPathComponent) 大小不符: \(actualSize)/\(expectedSize)")
        }

        if expectedSize <= spotFullHashThresholdBytes || expectedSampleHash == nil {
            let full = try hashAndSize(of: url, algorithm: algorithm)
            let ok = (full.size == expectedSize && full.hash == expectedFullHash)
            return (ok, ok ? "" : "\(url.lastPathComponent) 抽样摘要不符: \(full.hash)/\(expectedFullHash)")
        }

        let fh: FileHandle
        do {
            fh = try FileHandle(forReadingFrom: url)
        } catch {
            throw CopyError.failed("抽样校验打开失败 \(url.path): \(error.localizedDescription)")
        }
        defer { try? fh.close() }

        var md5Hasher = Insecure.MD5()
        var shaHasher = SHA256()
        for range in spotSampleRanges(for: expectedSize) {
            let length = Int(range.upperBound - range.lowerBound)
            guard length > 0 else { continue }
            try fh.seek(toOffset: UInt64(range.lowerBound))
            let data = try fh.read(upToCount: length) ?? Data()
            if data.count != length {
                return (false, "\(url.lastPathComponent) 抽样块长度不足: \(data.count)/\(length)")
            }
            switch algorithm {
            case .md5: md5Hasher.update(data: data)
            case .sha256: shaHasher.update(data: data)
            }
        }
        let actualSample: String = {
            switch algorithm {
            case .md5: return digestHex(md5Hasher.finalize())
            case .sha256: return digestHex(shaHasher.finalize())
            }
        }()
        let targetSample = expectedSampleHash ?? expectedFullHash
        let ok = (actualSample == targetSample)
        return (ok, ok ? "" : "\(url.lastPathComponent) 首中尾轻量抽样不匹配: \(actualSample)/\(targetSample)")
    }

    private static func copySingleDestination(
        srcURL: URL,
        dstURL: URL,
        sourceRoot: URL,
        mtime: Date
    ) throws -> Int64 {
        let fm = FileManager.default
        let srcHandle: FileHandle
        do {
            srcHandle = try FileHandle(forReadingFrom: srcURL)
        } catch {
            if !fm.fileExists(atPath: sourceRoot.path) || !fm.fileExists(atPath: srcURL.path) {
                throw CopyError.interrupted("重拷时源设备断开: \(srcURL.lastPathComponent)")
            }
            throw CopyError.failed("重拷读取源失败 \(srcURL.path): \(error.localizedDescription)")
        }
        defer { try? srcHandle.close() }

        guard fm.createFile(atPath: dstURL.path, contents: nil) else {
            throw CopyError.failed("重拷创建目标文件失败 \(dstURL.path)")
        }
        let dstHandle = try FileHandle(forWritingTo: dstURL)
        defer { try? dstHandle.close() }

        var written: Int64 = 0
        while true {
            let chunk = try srcHandle.read(upToCount: DITConfig.copyChunkSize) ?? Data()
            if chunk.isEmpty { break }
            try dstHandle.write(contentsOf: chunk)
            written += Int64(chunk.count)
        }
        try dstHandle.synchronize()
        try? fm.setAttributes([.modificationDate: mtime], ofItemAtPath: dstURL.path)
        return written
    }

    private static func corruptOneByteForTest(at url: URL) {
        guard let fh = try? FileHandle(forUpdating: url) else { return }
        defer { try? fh.close() }
        if let first = try? fh.read(upToCount: 1), let b = first.first {
            try? fh.seek(toOffset: 0)
            try? fh.write(contentsOf: Data([b ^ 0xFF]))
            try? fh.synchronize()
        }
    }

    public static func hashAndSize(of url: URL, algorithm: HashAlgorithm = .md5) throws -> (hash: String, size: Int64) {
        let fh: FileHandle
        do {
            fh = try FileHandle(forReadingFrom: url)
        } catch {
            throw CopyError.failed("校验读取失败 \(url.path): \(error.localizedDescription)")
        }
        defer { try? fh.close() }

        var md5Hasher = Insecure.MD5()
        var shaHasher = SHA256()
        var total: Int64 = 0
        while true {
            let chunk = try fh.read(upToCount: DITConfig.copyChunkSize) ?? Data()
            if chunk.isEmpty { break }
            switch algorithm {
            case .md5: md5Hasher.update(data: chunk)
            case .sha256: shaHasher.update(data: chunk)
            }
            total += Int64(chunk.count)
        }
        let hex: String = {
            switch algorithm {
            case .md5: return digestHex(md5Hasher.finalize())
            case .sha256: return digestHex(shaHasher.finalize())
            }
        }()
        return (hex, total)
    }

    public static func md5AndSize(of url: URL) throws -> (md5: String, size: Int64) {
        let res = try hashAndSize(of: url, algorithm: .md5)
        return (res.hash, res.size)
    }

    private static func digestHex<D: Digest>(_ digest: D) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}
