import Foundation
import AVFoundation
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers

public struct LivePhotoVerifyResult: Sendable {
    public let totalPairs: Int
    public let matchedPairs: Int
    public let durationErrors: [String]
    public let idErrors: [String]

    public var isOK: Bool {
        totalPairs > 0 && matchedPairs == totalPairs && durationErrors.isEmpty && idErrors.isEmpty
    }
}

public enum LivePhotoError: Error, LocalizedError {
    case generationFailed([String])
    case verificationFailed(LivePhotoVerifyResult)

    public var errorDescription: String? {
        switch self {
        case .generationFailed(let msgs):
            return "实况照片生成失败: \(msgs.joined(separator: "; "))"
        case .verificationFailed(let res):
            let errs = res.idErrors + res.durationErrors
            return "实况配对校验失败 (\(res.matchedPairs)/\(res.totalPairs)): \(errs.prefix(5).joined(separator: "; "))"
        }
    }
}

/// Direct library port of `~/.workbuddy/skills/dji-livephoto-maker/scripts/livephoto-gen.swift` (Apple HEIC+MOV only).
public enum LivePhotoGenerator {
    public static func generateBatch(
        mp4URLs: [URL],
        appleDir: URL,
        progress: ((Int, Int, String) -> Void)? = nil
    ) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: appleDir, withIntermediateDirectories: true)

        let sorted = mp4URLs.sorted { $0.lastPathComponent < $1.lastPathComponent }
        let total = sorted.count
        var errors: [String] = []

        for (index, src) in sorted.enumerated() {
            let f = src.lastPathComponent
            let base = baseName(f)
            let date = dateFromName(f) ?? Date()

            let asset = AVURLAsset(url: src)
            let dur = CMTimeGetSeconds(asset.duration)
            guard dur > 0.5 else {
                errors.append("\(f): 时长异常 (\(dur)s)")
                continue
            }

            let t = bestFrameTime(asset, duration: dur)
            guard let img = fullResFrame(asset, at: t) else {
                errors.append("\(base): 取帧失败")
                continue
            }

            let uuid = UUID().uuidString.uppercased()
            let heicURL = appleDir.appendingPathComponent(base + ".HEIC")
            let movURL = appleDir.appendingPathComponent(base + ".MOV")

            try? fm.removeItem(at: heicURL)
            try? fm.removeItem(at: movURL)

            let okH = writeHEIC(img, to: heicURL, uuid: uuid, date: date)
            let movErr = writeMOV(asset, to: movURL, uuid: uuid)

            if !okH || movErr != nil {
                errors.append("\(base): HEIC=\(okH) MOV=\(movErr ?? "ok")")
            }

            progress?(index + 1, total, base)
        }

        if !errors.isEmpty {
            throw LivePhotoError.generationFailed(errors)
        }
    }

    public static func verifyBatch(dir: URL) -> LivePhotoVerifyResult {
        let fm = FileManager.default
        let heics = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? [])
            .filter { $0.uppercased().hasSuffix(".HEIC") }
            .sorted()

        var matched = 0
        var idErrors: [String] = []
        var durationErrors: [String] = []

        for h in heics {
            let base = String(h.dropLast(5))
            let heicPath = dir.appendingPathComponent(h).path
            let movPath = dir.appendingPathComponent(base + ".MOV").path

            let hId = makerApple17(heicPath)
            let (mId, dur) = movInfo(movPath)

            if let hId = hId, let mId = mId, hId == mId {
                matched += 1
            } else {
                idErrors.append("\(base) HEIC=\(hId ?? "nil") MOV=\(mId ?? "nil")")
            }

            if dur < DITConfig.movValidMinDurationSeconds || dur > DITConfig.movValidMaxDurationSeconds {
                durationErrors.append("\(base) MOV 时长异常 \(String(format: "%.3f", dur))s")
            }
        }

        return LivePhotoVerifyResult(
            totalPairs: heics.count,
            matchedPairs: matched,
            durationErrors: durationErrors,
            idErrors: idErrors
        )
    }

    public static func writeLivePhotoReadme(in folderURL: URL) {
        let content = """
        Apple 实况照片使用提醒
        ======================

        1. 导入手机/Mac 相册时，必须把 apple/ 目录下的同名 .HEIC 与 .MOV 两个文件**一起**导入（例如通过隔空投送 AirDrop 或同时拖入「照片」App），相册才会自动配对为可长按播放的实况照片。
        2. 微信、QQ 等社交软件默认发送会压缩图片并丢弃动态视频流，导致实况失效；如需分享请使用隔空投送（AirDrop）或文件原图发送。
        3. 本目录外层的 .MP4 与 .LRF 为相机原始 3 秒视频及代理文件，已完整保留供归档或剪辑使用。
        """
        let readmeURL = folderURL.appendingPathComponent("README.txt")
        try? content.write(to: readmeURL, atomically: true, encoding: .utf8)
    }

    // MARK: - Ported helpers from livephoto-gen.swift

    private static func dateFromName(_ name: String) -> Date? {
        guard let r = name.range(of: #"(\d{8})(\d{6})"#, options: .regularExpression) else { return nil }
        let s = String(name[r])
        let f = DateFormatter()
        f.dateFormat = "yyyyMMddHHmmss"
        f.timeZone = TimeZone(secondsFromGMT: 0)
        return f.date(from: s)
    }

    private static func exifDate(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        f.timeZone = TimeZone.current
        return f.string(from: d)
    }

    private static func baseName(_ f: String) -> String {
        return f.uppercased().hasSuffix(".MP4") ? String(f.dropLast(4)) : (f as NSString).deletingPathExtension
    }

    private static func grayBuffer(_ img: CGImage) -> (buf: [UInt8], w: Int, h: Int)? {
        let w = img.width, h = img.height
        var buf = [UInt8](repeating: 0, count: w * h)
        let cs = CGColorSpaceCreateDeviceGray()
        let ok: Bool = buf.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h,
                                      bitsPerComponent: 8, bytesPerRow: w, space: cs,
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? (buf, w, h) : nil
    }

    private static func laplacianVariance(_ g: [UInt8], _ w: Int, _ h: Int) -> Double {
        var sum = 0.0, sum2 = 0.0, n = 0.0
        for y in 1..<(h - 1) {
            let row = y * w
            for x in 1..<(w - 1) {
                let i = row + x
                let v = 4.0 * Double(g[i]) - Double(g[i - 1]) - Double(g[i + 1])
                    - Double(g[i - w]) - Double(g[i + w])
                sum += v; sum2 += v * v; n += 1
            }
        }
        guard n > 0 else { return 0 }
        let m = sum / n
        return sum2 / n - m * m
    }

    private static func makeGenerator(_ asset: AVURLAsset, maxSize: CGSize?, tolerance: CMTime) -> AVAssetImageGenerator {
        let g = AVAssetImageGenerator(asset: asset)
        g.appliesPreferredTrackTransform = true
        g.requestedTimeToleranceBefore = tolerance
        g.requestedTimeToleranceAfter = tolerance
        if let m = maxSize { g.maximumSize = m }
        return g
    }

    private static func grabBatch(_ g: AVAssetImageGenerator, times: [CMTime]) -> [(CMTime, CGImage?)] {
        var out = [(CMTime, CGImage?)](repeating: (CMTime.zero, nil), count: times.count)
        let sem = DispatchSemaphore(value: 0)
        var idx: [CMTime: Int] = [:]
        for (i, t) in times.enumerated() { idx[t] = i }
        var pending = times.count
        let lock = NSLock()
        g.generateCGImagesAsynchronously(forTimes: times.map { NSValue(time: $0) }) { req, img, _, result, _ in
            lock.lock()
            if let i = idx[req] {
                out[i] = (req, result == .succeeded ? img : nil)
            }
            pending -= 1
            let done = (pending == 0)
            lock.unlock()
            if done { sem.signal() }
        }
        sem.wait()
        return out
    }

    private static func bestFrameTime(_ asset: AVURLAsset, duration: Double) -> Double {
        let lo = duration * 0.08, hi = duration * 0.92
        let samples = 46
        var times: [CMTime] = []
        for i in 0..<samples {
            let t = lo + (hi - lo) * Double(i) / Double(samples - 1)
            times.append(CMTime(seconds: t, preferredTimescale: 600))
        }
        let gen = makeGenerator(asset, maxSize: CGSize(width: 640, height: 640),
                                tolerance: CMTime(seconds: 0.02, preferredTimescale: 600))
        let frames = grabBatch(gen, times: times)
        var bestT = (lo + hi) / 2, bestScore = -1.0
        for (t, img) in frames {
            guard let img = img, let (buf, w, h) = grayBuffer(img) else { continue }
            let s = laplacianVariance(buf, w, h)
            if s > bestScore { bestScore = s; bestT = t.seconds }
        }
        return bestT
    }

    private static func fullResFrame(_ asset: AVURLAsset, at t: Double) -> CGImage? {
        let gen = makeGenerator(asset, maxSize: nil, tolerance: .zero)
        let r = grabBatch(gen, times: [CMTime(seconds: t, preferredTimescale: 60000)])
        return r.first?.1
    }

    private static func writeHEIC(_ img: CGImage, to url: URL, uuid: String, date: Date) -> Bool {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.heic.identifier as CFString, 1, nil)
        else { return false }
        let dt = exifDate(date)
        let props: [CFString: Any] = [
            kCGImagePropertyMakerAppleDictionary: ["17": uuid],
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifDateTimeOriginal: dt,
                kCGImagePropertyExifDateTimeDigitized: dt,
            ],
            kCGImagePropertyTIFFDictionary: [
                kCGImagePropertyTIFFMake: "DJI",
                kCGImagePropertyTIFFModel: "OsmoPocket4",
                kCGImagePropertyTIFFDateTime: dt,
            ],
            kCGImageDestinationLossyCompressionQuality: 0.95,
        ]
        CGImageDestinationAddImage(dest, img, props as CFDictionary)
        return CGImageDestinationFinalize(dest)
    }

    private static func writeMOV(_ asset: AVURLAsset, to url: URL, uuid: String) -> String? {
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
            return "无法创建导出会话"
        }
        let item = AVMutableMetadataItem()
        item.identifier = .quickTimeMetadataContentIdentifier
        item.dataType = kCMMetadataBaseDataType_UTF8 as String
        item.value = uuid as NSString
        export.outputURL = url
        export.outputFileType = .mov
        export.metadata = [item]
        export.shouldOptimizeForNetworkUse = false

        let sem = DispatchSemaphore(value: 0)
        export.exportAsynchronously { sem.signal() }
        sem.wait()
        if export.status == .completed { return nil }
        return "导出失败: \(export.error?.localizedDescription ?? "未知") status=\(export.status.rawValue)"
    }

    public static func makerApple17(_ path: String) -> String? {
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let maker = props[kCGImagePropertyMakerAppleDictionary] as? [String: Any]
        else { return nil }
        return maker["17"] as? String
    }

    public static func movInfo(_ path: String) -> (id: String?, dur: Double) {
        let asset = AVURLAsset(url: URL(fileURLWithPath: path))
        let sem = DispatchSemaphore(value: 0)
        var id: String? = nil
        var dur = 0.0
        asset.loadValuesAsynchronously(forKeys: ["metadata", "duration"]) {
            id = asset.metadata.filter { $0.identifier == .quickTimeMetadataContentIdentifier }
                .first.flatMap { $0.value as? String }
            dur = CMTimeGetSeconds(asset.duration)
            sem.signal()
        }
        sem.wait()
        return (id, dur)
    }
}
