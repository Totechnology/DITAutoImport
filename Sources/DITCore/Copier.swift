import Foundation
import CryptoKit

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
}

public enum Copier {
    /// Copies `srcURL` to `dstURL` in 8 MiB chunks, computing source MD5 while reading,
    /// setting destination mtime, then re-reading destination to verify size and MD5.
    /// Source is opened strictly read-only and never modified.
    public static func copyAndVerify(
        srcURL: URL,
        dstURL: URL,
        sourceRoot: URL,
        expectedSize: Int64,
        mtime: Date
    ) throws -> CopyFileResult {
        let fm = FileManager.default
        let parentDir = dstURL.deletingLastPathComponent()
        do {
            try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)
        } catch {
            throw CopyError.failed("无法创建目标目录 \(parentDir.path): \(error.localizedDescription)")
        }

        if fm.fileExists(atPath: dstURL.path) {
            try? fm.removeItem(at: dstURL)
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

        guard fm.createFile(atPath: dstURL.path, contents: nil) else {
            throw CopyError.failed("无法创建目标文件 \(dstURL.path)")
        }

        let dstHandle: FileHandle
        do {
            dstHandle = try FileHandle(forWritingTo: dstURL)
        } catch {
            throw CopyError.failed("无法打开目标文件写入 \(dstURL.path): \(error.localizedDescription)")
        }

        var srcHasher = Insecure.MD5()
        var totalWritten: Int64 = 0

        do {
            while true {
                let chunk: Data
                do {
                    chunk = try srcHandle.read(upToCount: DITConfig.copyChunkSize) ?? Data()
                } catch {
                    try? dstHandle.close()
                    if !fm.fileExists(atPath: sourceRoot.path) {
                        throw CopyError.interrupted("读取源数据时设备拔出: \(srcURL.lastPathComponent)")
                    }
                    throw CopyError.failed("读取源文件出错 \(srcURL.lastPathComponent): \(error.localizedDescription)")
                }

                if chunk.isEmpty { break }

                srcHasher.update(data: chunk)
                try dstHandle.write(contentsOf: chunk)
                totalWritten += Int64(chunk.count)
            }
            try dstHandle.synchronize()
            try dstHandle.close()
        } catch let err as CopyError {
            throw err
        } catch {
            try? dstHandle.close()
            throw CopyError.failed("写入目标文件出错 \(dstURL.path): \(error.localizedDescription)")
        }

        // Preserve original mtime on destination only
        try? fm.setAttributes([.modificationDate: mtime], ofItemAtPath: dstURL.path)

        let md5Src = digestHex(srcHasher.finalize())

        guard totalWritten == expectedSize else {
            throw CopyError.failed("\(srcURL.lastPathComponent) 字节数不一致: 源预期 \(expectedSize), 写入 \(totalWritten)")
        }

        let dstCheck = try md5AndSize(of: dstURL)
        guard dstCheck.size == expectedSize else {
            throw CopyError.failed("\(dstURL.lastPathComponent) 落盘体积不一致: 预期 \(expectedSize), 实际 \(dstCheck.size)")
        }
        guard dstCheck.md5 == md5Src else {
            throw CopyError.failed("\(dstURL.lastPathComponent) MD5 校验不通过: 源 \(md5Src) != 目标 \(dstCheck.md5)")
        }

        return CopyFileResult(bytesCopied: totalWritten, md5Src: md5Src, md5Dst: dstCheck.md5)
    }

    public static func md5AndSize(of url: URL) throws -> (md5: String, size: Int64) {
        let fh: FileHandle
        do {
            fh = try FileHandle(forReadingFrom: url)
        } catch {
            throw CopyError.failed("校验读取失败 \(url.path): \(error.localizedDescription)")
        }
        defer { try? fh.close() }

        var hasher = Insecure.MD5()
        var total: Int64 = 0
        while true {
            let chunk = try fh.read(upToCount: DITConfig.copyChunkSize) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
            total += Int64(chunk.count)
        }
        return (digestHex(hasher.finalize()), total)
    }

    private static func digestHex(_ digest: Insecure.MD5Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}
