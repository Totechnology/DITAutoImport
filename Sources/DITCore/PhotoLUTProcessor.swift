import Foundation
import CoreImage
import CoreGraphics
import ImageIO
import AVFoundation
import Metal
import UniformTypeIdentifiers

public enum PhotoLUTTargetStrategy: String, CaseIterable, Codable, Identifiable, Sendable {
    case jpgOnly = "jpg_only"
    case rawOnly = "raw_only"
    case bothJPGAndRAW = "both_jpg_raw"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .jpgOnly: return "仅处理 JPG / HEIC（推荐）"
        case .rawOnly: return "仅解 RAW 套 LUT"
        case .bothJPGAndRAW: return "JPG 与 RAW 同时处理"
        }
    }

    public var shortLabel: String {
        switch self {
        case .jpgOnly: return "仅 JPG"
        case .rawOnly: return "仅 RAW"
        case .bothJPGAndRAW: return "JPG+RAW"
        }
    }
}

public enum PhotoExportFormat: String, CaseIterable, Codable, Identifiable, Sendable {
    case jpegHigh = "jpg"
    case heic = "heic"
    case tiff16 = "tiff"

    public var id: String { rawValue }

    public var fileExtension: String { rawValue }

    public var utTypeIdentifier: CFString {
        switch self {
        case .jpegHigh: return UTType.jpeg.identifier as CFString
        case .heic: return UTType.heic.identifier as CFString
        case .tiff16: return UTType.tiff.identifier as CFString
        }
    }

    public var displayName: String {
        switch self {
        case .jpegHigh: return "JPG (95% 高画质)"
        case .heic: return "HEIC (高效高动态)"
        case .tiff16: return "TIFF (无损母版)"
        }
    }

    public var shortName: String {
        switch self {
        case .jpegHigh: return "JPG 95%"
        case .heic: return "HEIC"
        case .tiff16: return "TIFF"
        }
    }
}

public struct PhotoLUTOptions: Sendable {
    public var grading: ColorGradingConfig
    public var strategy: PhotoLUTTargetStrategy
    public var exportFormat: PhotoExportFormat
    public var outputDir: URL

    public init(
        grading: ColorGradingConfig = ColorGradingConfig(lutID: LUTLibrary.defaultBuiltInID, lutIntensity: 1.0),
        strategy: PhotoLUTTargetStrategy = .jpgOnly,
        exportFormat: PhotoExportFormat = .jpegHigh,
        outputDir: URL
    ) {
        self.grading = grading
        self.strategy = strategy
        self.exportFormat = exportFormat
        self.outputDir = outputDir
    }
}

public enum PhotoLUTError: Error, LocalizedError {
    case unreadableSource(String)
    case destinationWriteFailed(String)
    case strategyFilteredOut

    public var errorDescription: String? {
        switch self {
        case .unreadableSource(let path):
            return "无法解码照片文件: \(path)"
        case .destinationWriteFailed(let msg):
            return "写入套色照片失败: \(msg)"
        case .strategyFilteredOut:
            return "该文件已被当前 JPG/RAW 策略跳过"
        }
    }
}

public enum PhotoLUTProcessor {
    private static let rawExtensions: Set<String> = [
        "ARW", "CR3", "CR2", "RAF", "RW2", "DNG", "NEF", "ORF", "PEF", "SRW"
    ]
    private static let renderedExtensions: Set<String> = [
        "JPG", "JPEG", "HEIC", "HEIF", "PNG", "TIF", "TIFF"
    ]

    public static func isRAWImage(_ url: URL) -> Bool {
        rawExtensions.contains(url.pathExtension.uppercased())
    }

    public static func isJPGOrRenderedImage(_ url: URL) -> Bool {
        renderedExtensions.contains(url.pathExtension.uppercased())
    }

    public static func isSupportedPhoto(_ url: URL) -> Bool {
        isRAWImage(url) || isJPGOrRenderedImage(url)
    }

    public static func matches(url: URL, strategy: PhotoLUTTargetStrategy) -> Bool {
        switch strategy {
        case .jpgOnly: return isJPGOrRenderedImage(url)
        case .rawOnly: return isRAWImage(url)
        case .bothJPGAndRAW: return isSupportedPhoto(url)
        }
    }

    public static func processPhoto(
        sourceURL: URL,
        options: PhotoLUTOptions,
        lutLibrary: LUTLibrary = .shared
    ) throws -> URL {
        let fm = FileManager.default
        guard matches(url: sourceURL, strategy: options.strategy) else {
            throw PhotoLUTError.strategyFilteredOut
        }
        guard fm.fileExists(atPath: sourceURL.path) else {
            throw PhotoLUTError.unreadableSource(sourceURL.path)
        }

        let isRAW = isRAWImage(sourceURL)
        let originalMetadata = readMetadata(from: sourceURL)
        let inputImage = try loadNormalizedCIImage(from: sourceURL, isRAW: isRAW)

        let filters = try ColorPipeline.makeFilters(grading: options.grading, lutLibrary: lutLibrary)
        let graded = ColorPipeline.apply(filters: filters, to: inputImage)

        guard let srgbSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let outCG = HardwareAccelerator.shared.metalCIContext.createCGImage(graded, from: inputImage.extent, format: .RGBA8, colorSpace: srgbSpace) else {
            throw PhotoLUTError.destinationWriteFailed("无法渲染输出像素缓冲")
        }

        try fm.createDirectory(at: options.outputDir, withIntermediateDirectories: true)

        let ext = options.exportFormat.fileExtension
        let stem = sourceURL.deletingPathExtension().lastPathComponent
        let tag = options.grading.filenameTag.isEmpty ? "graded" : options.grading.filenameTag

        let partialURL = options.outputDir.appendingPathComponent(".partial-\(UUID().uuidString).\(ext)")
        try? fm.removeItem(at: partialURL)

        guard let dest = CGImageDestinationCreateWithURL(partialURL as CFURL, options.exportFormat.utTypeIdentifier, 1, nil) else {
            throw PhotoLUTError.destinationWriteFailed("无法创建目标编码器 (\(ext))")
        }

        var props = originalMetadata ?? [:]
        // Orientation was already applied when decoding CIImage
        props[kCGImagePropertyOrientation as String] = 1
        if options.exportFormat == .jpegHigh || options.exportFormat == .heic {
            props[kCGImageDestinationLossyCompressionQuality as String] = 0.95
        }
        CGImageDestinationAddImage(dest, outCG, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            try? fm.removeItem(at: partialURL)
            throw PhotoLUTError.destinationWriteFailed("图像文件封装写入失败")
        }

        let attrs = try? fm.attributesOfItem(atPath: partialURL.path)
        let outSize = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        guard outSize > 0 else {
            try? fm.removeItem(at: partialURL)
            throw PhotoLUTError.destinationWriteFailed("导出文件大小为 0")
        }

        let finalURL = resolveUniqueURL(dir: options.outputDir, stem: "\(stem)_\(tag)", ext: ext, fm: fm)
        try fm.moveItem(at: partialURL, to: finalURL)
        return finalURL
    }

    // MARK: - Live Metal-Accelerated Before / After Comparison Preview Renderer

    public static func renderPreviewPair(
        sourceURL: URL?,
        grading: ColorGradingConfig,
        maxDimension: CGFloat = 840,
        lutLibrary: LUTLibrary = .shared
    ) -> (before: CGImage, after: CGImage) {
        let baseCG = loadPreviewBaseCGImage(sourceURL: sourceURL, isVideo: false, maxDimension: maxDimension)
        return renderPreviewPair(baseCGImage: baseCG, grading: grading, lutLibrary: lutLibrary)
    }

    /// Loads a downscaled base CGImage once (for photo or video keyframe) on a background queue.
    public static func loadPreviewBaseCGImage(
        sourceURL: URL?,
        isVideo: Bool,
        maxDimension: CGFloat = 840
    ) -> CGImage {
        if let url = sourceURL {
            if isVideo {
                if let frame = extractVideoPreviewFrame(from: url, maxDimension: maxDimension) {
                    return frame
                }
            } else if let loaded = loadThumbnailCGImage(from: url, maxDimension: maxDimension) {
                return loaded
            }
        }
        if !isVideo, let sampleURL = locateDefaultLUTSamplePhoto(),
           let sampleThumb = loadThumbnailCGImage(from: sampleURL, maxDimension: maxDimension) {
            return sampleThumb
        }
        return makeCalibrationSampleCGImage(width: 840, height: 520)
    }

    public static func locateDefaultLUTSamplePhoto() -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []
        if let resURL = Bundle.main.resourceURL {
            candidates.append(resURL.appendingPathComponent("Assets/lut_sample_photo.png"))
        }
        let execDir = URL(fileURLWithPath: CommandLine.arguments.first ?? "").deletingLastPathComponent()
        candidates.append(execDir.appendingPathComponent("Resources/Assets/lut_sample_photo.png"))
        candidates.append(execDir.appendingPathComponent("../Resources/Assets/lut_sample_photo.png").standardizedFileURL)
        candidates.append(URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true)
            .appendingPathComponent("Resources/Assets/lut_sample_photo.png"))
        return candidates.first { fm.fileExists(atPath: $0.path) }
    }

    /// Renders 100% LUT onto an already-decoded preview CGImage using the shared Metal CIContext (< 5ms).
    /// UI intensity sliders can blend this image via GPU layer opacity at 120fps without re-rendering.
    public static func renderFullIntensityLUT(
        baseCGImage: CGImage,
        lutID: String?,
        lutLibrary: LUTLibrary = .shared
    ) -> CGImage {
        guard let lutID = lutID, !lutID.isEmpty else {
            return baseCGImage
        }
        let grading = ColorGradingConfig(enableCST: false, lutID: lutID, lutIntensity: 1.0)
        return renderPreviewPair(baseCGImage: baseCGImage, grading: grading, lutLibrary: lutLibrary).after
    }

    /// Applies CST/LUT grading directly onto an already-decoded preview CGImage without re-reading disk.
    public static func renderPreviewPair(
        baseCGImage: CGImage,
        grading: ColorGradingConfig,
        lutLibrary: LUTLibrary = .shared
    ) -> (before: CGImage, after: CGImage) {
        let baseCI = CIImage(cgImage: baseCGImage)
        let filters = (try? ColorPipeline.makeFilters(grading: grading, lutLibrary: lutLibrary)) ?? []
        let gradedCI = ColorPipeline.apply(filters: filters, to: baseCI)
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let afterCG = HardwareAccelerator.shared.metalCIContext.createCGImage(gradedCI, from: baseCI.extent, format: .RGBA8, colorSpace: srgb) ?? baseCGImage
        return (baseCGImage, afterCG)
    }

    /// Extracts a representative video keyframe (approx 20% in, fallback to 0s) as sRGB CGImage for Tab 3 video dyeing preview.
    public static func extractVideoPreviewFrame(from url: URL, maxDimension: CGFloat = 520) -> CGImage? {
        let asset = AVAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxDimension, height: maxDimension)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)

        let durationSec = synchronousAssetDurationSeconds(asset)
        let candidateTimes: [CMTime] = {
            if durationSec.isFinite && durationSec > 0.3 {
                return [
                    CMTime(seconds: durationSec * 0.2, preferredTimescale: 600),
                    CMTime.zero
                ]
            }
            return [CMTime.zero]
        }()

        for t in candidateTimes {
            if let cg = try? generator.copyCGImage(at: t, actualTime: nil) {
                return normalizeCGImageToSRGB(cg) ?? cg
            }
        }
        return nil
    }

    private static func synchronousAssetDurationSeconds(_ asset: AVAsset) -> Double {
        let sem = DispatchSemaphore(value: 0)
        final class Box: @unchecked Sendable { var seconds: Double = 0 }
        let box = Box()
        Task.detached {
            if let dur = try? await asset.load(.duration) {
                box.seconds = CMTimeGetSeconds(dur)
            }
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + 2.0)
        return box.seconds
    }

    private static func normalizeCGImageToSRGB(_ cg: CGImage) -> CGImage? {
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let ci = CIImage(cgImage: cg)
        return HardwareAccelerator.shared.metalCIContext.createCGImage(ci, from: ci.extent, format: .RGBA8, colorSpace: srgb)
    }

    private static func loadThumbnailCGImage(from url: URL, maxDimension: CGFloat) -> CGImage? {
        let isRAW = isRAWImage(url)
        // Fast hardware ImageIO subsampled decode for rendered photos (JPG / HEIC / PNG / TIFF)
        if !isRAW,
           let src = CGImageSourceCreateWithURL(url as CFURL, nil) {
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: Int(maxDimension)
            ]
            if let thumb = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) {
                return normalizeCGImageToSRGB(thumb) ?? thumb
            }
        }

        // RAW fallback (or if ImageIO thumbnail unavailable)
        if isRAW, let rawFilter = CIRAWFilter(imageURL: url) {
            rawFilter.scaleFactor = 0.25
            if let rawOut = rawFilter.outputImage {
                let maxSide = max(rawOut.extent.width, rawOut.extent.height)
                let scale = maxSide > maxDimension ? (maxDimension / maxSide) : 1.0
                let scaled = scale < 0.999 ? rawOut.transformed(by: CGAffineTransform(scaleX: scale, y: scale)) : rawOut
                let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
                return HardwareAccelerator.shared.metalCIContext.createCGImage(scaled, from: scaled.extent, format: .RGBA8, colorSpace: srgb)
            }
        }

        guard let full = try? loadNormalizedCIImage(from: url, isRAW: isRAW) else {
            return nil
        }
        let maxSide = max(full.extent.width, full.extent.height)
        let scale = maxSide > maxDimension ? (maxDimension / maxSide) : 1.0
        let scaled = scale < 0.999 ? full.transformed(by: CGAffineTransform(scaleX: scale, y: scale)) : full
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        return HardwareAccelerator.shared.metalCIContext.createCGImage(scaled, from: scaled.extent, format: .RGBA8, colorSpace: srgb)
    }

    private static func loadNormalizedCIImage(from url: URL, isRAW: Bool) throws -> CIImage {
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let neutralCtx = HardwareAccelerator.shared.colorManagedMetalCIContext

        if isRAW, let rawFilter = CIRAWFilter(imageURL: url), let rawOut = rawFilter.outputImage {
            // Render RAW decode cleanly into sRGB normalized [0,1] CGImage so .cube 3D LUTs map predictably
            if let cg = neutralCtx.createCGImage(rawOut, from: rawOut.extent, format: .RGBA8, colorSpace: srgb) {
                return CIImage(cgImage: cg)
            }
            return rawOut
        }

        guard let ci = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else {
            throw PhotoLUTError.unreadableSource(url.path)
        }
        if let cg = neutralCtx.createCGImage(ci, from: ci.extent, format: .RGBA8, colorSpace: srgb) {
            return CIImage(cgImage: cg)
        }
        return ci
    }

    private static func readMetadata(from url: URL) -> [String: Any]? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let dict = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any] else {
            return nil
        }
        return dict
    }

    private static func resolveUniqueURL(dir: URL, stem: String, ext: String, fm: FileManager) -> URL {
        var candidate = dir.appendingPathComponent("\(stem).\(ext)")
        var idx = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent(String(format: "%@-%02d.%@", stem, idx, ext))
            idx += 1
        }
        return candidate
    }

    /// Generates a rich cinematic sample scene (golden-hour sky, mountain ridge, foliage & skin-tone swatches) when no user photo is selected.
    public static func makeCalibrationSampleCGImage(width: Int, height: Int) -> CGImage {
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        let w = CGFloat(width)
        let h = CGFloat(height)

        // Sky gradient
        let skyColors = [
            CGColor(red: 0.22, green: 0.44, blue: 0.72, alpha: 1.0),
            CGColor(red: 0.56, green: 0.74, blue: 0.88, alpha: 1.0),
            CGColor(red: 0.96, green: 0.78, blue: 0.56, alpha: 1.0)
        ] as CFArray
        let skyGrad = CGGradient(colorsSpace: cs, colors: skyColors, locations: [0.0, 0.58, 1.0])!
        ctx.drawLinearGradient(skyGrad, start: CGPoint(x: 0, y: h), end: CGPoint(x: 0, y: h * 0.32), options: [])

        // Warm sun glow
        let sunColors = [
            CGColor(red: 1.0, green: 0.92, blue: 0.72, alpha: 0.95),
            CGColor(red: 1.0, green: 0.75, blue: 0.42, alpha: 0.0)
        ] as CFArray
        let sunGrad = CGGradient(colorsSpace: cs, colors: sunColors, locations: [0.0, 1.0])!
        let sunCenter = CGPoint(x: w * 0.74, y: h * 0.64)
        ctx.drawRadialGradient(sunGrad, startCenter: sunCenter, startRadius: 6, endCenter: sunCenter, endRadius: 110, options: [])

        // Distant mountain silhouette
        ctx.setFillColor(red: 0.27, green: 0.34, blue: 0.42, alpha: 1.0)
        ctx.beginPath()
        ctx.move(to: CGPoint(x: 0, y: h * 0.30))
        ctx.addLine(to: CGPoint(x: w * 0.18, y: h * 0.54))
        ctx.addLine(to: CGPoint(x: w * 0.39, y: h * 0.38))
        ctx.addLine(to: CGPoint(x: w * 0.63, y: h * 0.58))
        ctx.addLine(to: CGPoint(x: w * 0.86, y: h * 0.42))
        ctx.addLine(to: CGPoint(x: w, y: h * 0.49))
        ctx.addLine(to: CGPoint(x: w, y: 0))
        ctx.addLine(to: CGPoint(x: 0, y: 0))
        ctx.closePath()
        ctx.fillPath()

        // Lush foreground valley / lake
        let fgColors = [
            CGColor(red: 0.15, green: 0.33, blue: 0.24, alpha: 1.0),
            CGColor(red: 0.11, green: 0.22, blue: 0.20, alpha: 1.0)
        ] as CFArray
        let fgGrad = CGGradient(colorsSpace: cs, colors: fgColors, locations: [0.0, 1.0])!
        ctx.saveGState()
        ctx.beginPath()
        ctx.move(to: CGPoint(x: 0, y: h * 0.34))
        ctx.addCurve(to: CGPoint(x: w, y: h * 0.28), control1: CGPoint(x: w * 0.35, y: h * 0.24), control2: CGPoint(x: w * 0.7, y: h * 0.39))
        ctx.addLine(to: CGPoint(x: w, y: 0))
        ctx.addLine(to: CGPoint(x: 0, y: 0))
        ctx.closePath()
        ctx.clip()
        ctx.drawLinearGradient(fgGrad, start: CGPoint(x: 0, y: h * 0.36), end: CGPoint(x: 0, y: 0), options: [])
        ctx.restoreGState()

        // Skin-tone & color calibration swatches in bottom-left corner
        let swatches: [(CGFloat, CGFloat, CGFloat)] = [
            (0.84, 0.65, 0.55), // Warm portrait skin tone
            (0.74, 0.52, 0.42), // Mid skin tone
            (0.82, 0.28, 0.24), // Crimson
            (0.24, 0.62, 0.44), // Foliage green
            (0.20, 0.46, 0.78), // Sky blue
            (0.92, 0.74, 0.26)  // Amber gold
        ]
        for (i, c) in swatches.enumerated() {
            let rx = 18.0 + CGFloat(i) * 32.0
            let rect = CGRect(x: rx, y: 16, width: 26, height: 18)
            ctx.setFillColor(red: c.0, green: c.1, blue: c.2, alpha: 1.0)
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 4, cornerHeight: 4, transform: nil))
            ctx.fillPath()
        }

        return ctx.makeImage()!
    }
}
