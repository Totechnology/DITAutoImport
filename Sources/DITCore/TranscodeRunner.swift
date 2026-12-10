import Foundation

public enum TranscodeCategory: String, CaseIterable, Codable, Identifiable, Sendable {
    case prores
    case delivery
    case cinema
    case archive

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .prores: return "ProRes 全系"
        case .delivery: return "H.265 / 264"
        case .cinema: return "DNxHR 影视"
        case .archive: return "AV1 / 无损"
        }
    }
}

public enum TranscodeCodecPreset: String, CaseIterable, Codable, Identifiable, Sendable {
    // 1. Apple ProRes Full Series (.mov)
    case prores422Proxy = "prores_422_proxy"
    case prores422LT = "prores_422_lt"
    case prores422 = "prores_422"
    case prores422HQ = "prores_422_hq"
    case prores4444 = "prores_4444"
    case prores4444XQ = "prores_4444_xq"

    // 2. H.265 / H.264 Delivery & Log 10-bit
    case vtH265_10bit = "vt_h265_10bit"
    case vtH265_8bit = "vt_h265_8bit"
    case vtH264 = "vt_h264"
    case x265_10bit = "x265_10bit"
    case x265_12bit = "x265_12bit"
    case x264_10bit = "x264_10bit"
    case x264_8bit = "x264_8bit"

    // 3. Avid DNxHR Editing Series (.mkv via HandBrakeCLI)
    case dnxhrLB = "dnxhr_lb"
    case dnxhrSQ = "dnxhr_sq"
    case dnxhrHQ = "dnxhr_hq"
    case dnxhrHQX = "dnxhr_hqx"
    case dnxhr444 = "dnxhr_444"

    // 4. Next-gen & Mathematical Lossless Archive
    case svtAV1_10bit = "svt_av1_10bit"
    case vp9_10bit = "vp9_10bit"
    case ffv1Lossless = "ffv1_lossless"

    public var id: String { rawValue }

    public var category: TranscodeCategory {
        switch self {
        case .prores422Proxy, .prores422LT, .prores422, .prores422HQ, .prores4444, .prores4444XQ:
            return .prores
        case .vtH265_10bit, .vtH265_8bit, .vtH264, .x265_10bit, .x265_12bit, .x264_10bit, .x264_8bit:
            return .delivery
        case .dnxhrLB, .dnxhrSQ, .dnxhrHQ, .dnxhrHQX, .dnxhr444:
            return .cinema
        case .svtAV1_10bit, .vp9_10bit, .ffv1Lossless:
            return .archive
        }
    }

    public var isProRes: Bool { category == .prores }

    public var usesAVFoundationNativeEngine: Bool {
        if isProRes { return true }
        return false
    }

    public var supportsNativeColorPass: Bool {
        switch self {
        case .prores422Proxy, .prores422LT, .prores422, .prores422HQ, .prores4444, .prores4444XQ,
             .vtH265_10bit, .vtH265_8bit, .vtH264:
            return true
        default:
            return false
        }
    }

    public var usesQualityRF: Bool {
        switch self {
        case .prores422Proxy, .prores422LT, .prores422, .prores422HQ, .prores4444, .prores4444XQ,
             .dnxhrLB, .dnxhrSQ, .dnxhrHQ, .dnxhrHQX, .dnxhr444, .ffv1Lossless:
            return false
        default:
            return true
        }
    }

    public var qualityDescription: String {
        switch self {
        case .prores422Proxy: return "Apple ProRes 422 Proxy · 轻量化粗剪代理 (~45 Mbps @ 1080p)"
        case .prores422LT: return "Apple ProRes 422 LT · 轻量外拍/新闻剪辑 (~102 Mbps @ 1080p)"
        case .prores422: return "Apple ProRes 422 · 标准后期剪辑母版 (~147 Mbps @ 1080p)"
        case .prores422HQ: return "Apple ProRes 422 HQ · 10-bit 广播调色母版 (~220 Mbps)"
        case .prores4444: return "Apple ProRes 4444 · 12-bit 4:4:4:4 无损级调色母版"
        case .prores4444XQ: return "Apple ProRes 4444 XQ · 12-bit 最高动态范围母版 (~500 Mbps)"
        case .dnxhrLB, .dnxhrSQ, .dnxhrHQ, .dnxhrHQX, .dnxhr444:
            return "Avid DNxHR · 恒定码率电影中期剪辑规范"
        case .ffv1Lossless:
            return "FFV1 · 逐像素数学无损长期归档"
        default:
            return "CRF / 硬件动态码率控制"
        }
    }

    public var displayName: String {
        switch self {
        case .prores422Proxy: return "Apple ProRes 422 Proxy (粗剪代理 .mov)"
        case .prores422LT: return "Apple ProRes 422 LT (轻量剪辑 .mov)"
        case .prores422: return "Apple ProRes 422 (标准母版 .mov)"
        case .prores422HQ: return "Apple ProRes 422 HQ (10-bit 调色母版 .mov)"
        case .prores4444: return "Apple ProRes 4444 (12-bit 4:4:4:4 .mov)"
        case .prores4444XQ: return "Apple ProRes 4444 XQ (12-bit 旗舰动态 .mov)"
        case .vtH265_10bit: return "H.265 10-bit (Apple 硬件 · Log 推荐)"
        case .vtH265_8bit: return "H.265 8-bit (Apple 硬件加速)"
        case .vtH264: return "H.264 (Apple 硬件高兼容)"
        case .x265_10bit: return "x265 10-bit (CPU 电影精压)"
        case .x265_12bit: return "x265 12-bit (CPU 超高色深)"
        case .x264_10bit: return "x264 10-bit (CPU 高阶编码)"
        case .x264_8bit: return "x264 8-bit (CPU 通用成片)"
        case .dnxhrLB: return "Avid DNxHR LB (离线代理)"
        case .dnxhrSQ: return "Avid DNxHR SQ (标准剪辑)"
        case .dnxhrHQ: return "Avid DNxHR HQ (8-bit 高画质)"
        case .dnxhrHQX: return "Avid DNxHR HQX (10-bit 调色母版)"
        case .dnxhr444: return "Avid DNxHR 444 (10-bit 4:4:4)"
        case .svtAV1_10bit: return "SVT-AV1 10-bit (次世代超清)"
        case .vp9_10bit: return "VP9 10-bit (Web HDR 交付)"
        case .ffv1Lossless: return "FFV1 数学无损归档"
        }
    }

    public var shortBadge: String {
        switch self {
        case .prores422Proxy: return "ProRes Proxy"
        case .prores422LT: return "ProRes 422 LT"
        case .prores422: return "ProRes 422"
        case .prores422HQ: return "ProRes 422 HQ"
        case .prores4444: return "ProRes 4444"
        case .prores4444XQ: return "ProRes 4444 XQ"
        case .vtH265_10bit: return "H.265 10-bit"
        case .vtH265_8bit: return "H.265 8-bit"
        case .vtH264: return "H.264 HW"
        case .x265_10bit: return "x265 10-bit"
        case .x265_12bit: return "x265 12-bit"
        case .x264_10bit: return "x264 10-bit"
        case .x264_8bit: return "x264 8-bit"
        case .dnxhrLB: return "DNxHR LB"
        case .dnxhrSQ: return "DNxHR SQ"
        case .dnxhrHQ: return "DNxHR HQ"
        case .dnxhrHQX: return "DNxHR HQX"
        case .dnxhr444: return "DNxHR 444"
        case .svtAV1_10bit: return "AV1 10-bit"
        case .vp9_10bit: return "VP9 10-bit"
        case .ffv1Lossless: return "FFV1 无损"
        }
    }

    public var supportedContainers: [TranscodeContainer] {
        switch self {
        case .prores422Proxy, .prores422LT, .prores422, .prores422HQ, .prores4444, .prores4444XQ:
            return [.mov]
        case .vtH265_10bit, .vtH265_8bit, .vtH264:
            return [.mp4, .mov, .mkv]
        case .dnxhrLB, .dnxhrSQ, .dnxhrHQ, .dnxhrHQX, .dnxhr444, .ffv1Lossless:
            return [.mkv]
        case .x265_10bit, .x265_12bit, .x264_10bit, .x264_8bit, .svtAV1_10bit, .vp9_10bit:
            return [.mp4, .mkv]
        }
    }

    public var defaultContainer: TranscodeContainer {
        supportedContainers.first ?? .mp4
    }

    public var handBrakeEncoderName: String {
        switch self {
        case .vtH265_10bit: return "vt_h265_10bit"
        case .vtH265_8bit: return "vt_h265"
        case .vtH264: return "vt_h264"
        case .x265_10bit: return "x265_10bit"
        case .x265_12bit: return "x265_12bit"
        case .x264_10bit: return "x264_10bit"
        case .x264_8bit: return "x264"
        case .dnxhrLB, .dnxhrSQ, .dnxhrHQ: return "dnxhr"
        case .dnxhrHQX, .dnxhr444: return "dnxhr_10bit"
        case .svtAV1_10bit: return "svt_av1_10bit"
        case .vp9_10bit: return "VP9_10bit"
        case .ffv1Lossless: return "ffv1"
        case .prores422Proxy, .prores422LT, .prores422, .prores422HQ, .prores4444, .prores4444XQ:
            return "vt_prores"
        }
    }

    public var handBrakeEncoderProfile: String? {
        switch self {
        case .dnxhrLB: return "lb"
        case .dnxhrSQ: return "sq"
        case .dnxhrHQ: return "hq"
        case .dnxhrHQX: return "hqx"
        case .dnxhr444: return "444"
        default: return nil
        }
    }

    public static func presets(in category: TranscodeCategory) -> [TranscodeCodecPreset] {
        allCases.filter { $0.category == category }
    }
}

public enum TranscodeContainer: String, CaseIterable, Codable, Identifiable, Sendable {
    case mov = "av_mov"
    case mp4 = "av_mp4"
    case mkv = "av_mkv"

    public var id: String { rawValue }

    public var fileExtension: String {
        switch self {
        case .mov: return "mov"
        case .mp4: return "mp4"
        case .mkv: return "mkv"
        }
    }

    public var displayName: String {
        switch self {
        case .mov: return "MOV"
        case .mp4: return "MP4"
        case .mkv: return "MKV"
        }
    }
}

public enum TranscodeResolutionCap: String, CaseIterable, Codable, Identifiable, Sendable {
    case original = "original"
    case uhd4K = "4k"
    case fhd1080p = "1080p"
    case hd720p = "720p"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .original: return "原片分辨率"
        case .uhd4K: return "最高 4K (3840×2160)"
        case .fhd1080p: return "最高 1080p (1920×1080)"
        case .hd720p: return "最高 720p (1280×720)"
        }
    }

    public var dimensions: (width: Int, height: Int)? {
        switch self {
        case .original: return nil
        case .uhd4K: return (3840, 2160)
        case .fhd1080p: return (1920, 1080)
        case .hd720p: return (1280, 720)
        }
    }
}

public enum TranscodeScenario: String, CaseIterable, Codable, Identifiable, Sendable {
    case proxy
    case archive
    case delivery

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .proxy: return "代理制作"
        case .archive: return "存档备份"
        case .delivery: return "分发预览"
        }
    }

    public var subtitle: String {
        switch self {
        case .proxy: return "轻量化 1080p 离线剪辑代理 · 流畅不卡顿，参数可自由微调"
        case .archive: return "原片分辨率 10-bit 调色母版 · 长期冷备归档，保留完整宽容度"
        case .delivery: return "高兼容 Rec.709 MP4 · 甲方审片与平台分发直出，码率画质可调"
        }
    }
}

public enum TranscodeFrameRateCap: String, CaseIterable, Codable, Identifiable, Sendable {
    case original = "original"
    case fps24 = "24"
    case fps25 = "25"
    case fps30 = "30"
    case fps60 = "60"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .original: return "原片帧率"
        case .fps24: return "24 fps"
        case .fps25: return "25 fps"
        case .fps30: return "30 fps"
        case .fps60: return "60 fps"
        }
    }

    public var numericFPS: String? {
        self == .original ? nil : rawValue
    }
}

public enum TranscodeAudioPreset: String, CaseIterable, Codable, Identifiable, Sendable {
    case copyPassthru = "copy"
    case aac256 = "aac256"
    case aac128 = "aac128"
    case mute = "mute"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .copyPassthru: return "原音直通"
        case .aac256: return "AAC 256k"
        case .aac128: return "AAC 128k"
        case .mute: return "静音导出"
        }
    }
}

public struct TranscodeOptions: Sendable {
    public var scenario: TranscodeScenario
    public var codecPreset: TranscodeCodecPreset
    public var format: TranscodeContainer
    public var grading: ColorGradingConfig
    public var qualityRF: Int
    public var targetBitrateMbps: Int?
    public var maxResolution: TranscodeResolutionCap
    public var targetFPS: TranscodeFrameRateCap
    public var audioPreset: TranscodeAudioPreset
    public var outputDir: URL

    public init(
        scenario: TranscodeScenario = .archive,
        codecPreset: TranscodeCodecPreset = .prores422HQ,
        format: TranscodeContainer? = nil,
        grading: ColorGradingConfig = ColorGradingConfig(),
        qualityRF: Int = 20,
        targetBitrateMbps: Int? = nil,
        maxResolution: TranscodeResolutionCap = .original,
        targetFPS: TranscodeFrameRateCap = .original,
        audioPreset: TranscodeAudioPreset = .copyPassthru,
        outputDir: URL = TranscodeOptions.defaultOutputDir()
    ) {
        self.scenario = scenario
        self.codecPreset = codecPreset
        let resolvedFormat = format.flatMap { codecPreset.supportedContainers.contains($0) ? $0 : nil }
            ?? codecPreset.defaultContainer
        self.format = resolvedFormat
        self.grading = grading
        self.qualityRF = qualityRF
        self.targetBitrateMbps = targetBitrateMbps
        self.maxResolution = maxResolution
        self.targetFPS = targetFPS
        self.audioPreset = audioPreset
        self.outputDir = outputDir
    }

    public mutating func applyScenario(_ scenario: TranscodeScenario) {
        self.scenario = scenario
        switch scenario {
        case .proxy:
            selectCodecPreset(.prores422Proxy)
            self.format = .mov
            self.maxResolution = .fhd1080p
            self.targetFPS = .original
            self.audioPreset = .aac128
            self.qualityRF = 24
            self.targetBitrateMbps = nil
            self.grading.enableCST = true
            self.grading.outputSpace = .rec709
            self.grading.advancedOutputEnabled = false
        case .archive:
            selectCodecPreset(.prores422HQ)
            self.format = .mov
            self.maxResolution = .original
            self.targetFPS = .original
            self.audioPreset = .copyPassthru
            self.qualityRF = 18
            self.targetBitrateMbps = nil
            self.grading.enableCST = false
        case .delivery:
            selectCodecPreset(.vtH265_10bit)
            self.format = .mp4
            self.maxResolution = .fhd1080p
            self.targetFPS = .original
            self.audioPreset = .aac256
            self.qualityRF = 20
            self.targetBitrateMbps = 18
            self.grading.enableCST = true
            self.grading.outputSpace = .rec709
            self.grading.advancedOutputEnabled = false
        }
    }

    public mutating func selectCodecPreset(_ preset: TranscodeCodecPreset) {
        self.codecPreset = preset
        if !preset.supportedContainers.contains(self.format) {
            self.format = preset.defaultContainer
        }
        if !preset.usesQualityRF {
            self.targetBitrateMbps = nil
        }
    }

    public static func defaultOutputDir() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Desktop/DIT-Transcode", isDirectory: true)
    }
}

public struct TranscodeProgress: Sendable {
    public let fraction: Double // 0.0...1.0
    public let fps: Double?
    public let eta: String?
    public let rawLine: String

    public init(fraction: Double, fps: Double?, eta: String?, rawLine: String) {
        self.fraction = fraction
        self.fps = fps
        self.eta = eta
        self.rawLine = rawLine
    }
}

public enum TranscodeError: Error, LocalizedError {
    case engineNotFound
    case sourceMissing(String)
    case cancelled
    case processFailed(Int32, String)
    case outputVerificationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .engineNotFound:
            return "未找到内置 HandBrakeCLI 引擎"
        case .sourceMissing(let path):
            return "源视频不存在: \(path)"
        case .cancelled:
            return "用户已停止转码"
        case .processFailed(let code, let detail):
            return "转码退出码 \(code): \(detail)"
        case .outputVerificationFailed(let msg):
            return "转码输出校验失败: \(msg)"
        }
    }
}

public enum HandBrakeLocator {
    private static let lock = NSLock()
    private static var cachedVersion: String?

    public static func locateBinary() -> URL? {
        let fm = FileManager.default
        var candidates: [URL] = []

        if let resURL = Bundle.main.resourceURL {
            candidates.append(resURL.appendingPathComponent("Bin/HandBrakeCLI"))
        }
        let execDir = URL(fileURLWithPath: CommandLine.arguments.first ?? "").deletingLastPathComponent()
        candidates.append(execDir.appendingPathComponent("Resources/Bin/HandBrakeCLI"))
        candidates.append(execDir.appendingPathComponent("../Resources/Bin/HandBrakeCLI").standardizedFileURL)

        let cwd = URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true)
        candidates.append(cwd.appendingPathComponent("Resources/Bin/HandBrakeCLI"))
        candidates.append(URL(fileURLWithPath: "/opt/homebrew/bin/HandBrakeCLI"))
        candidates.append(URL(fileURLWithPath: "/usr/local/bin/HandBrakeCLI"))

        for url in candidates {
            if fm.isExecutableFile(atPath: url.path) {
                return url
            }
        }
        return nil
    }

    public static func engineVersion() -> String? {
        lock.lock()
        if let v = cachedVersion {
            lock.unlock()
            return v
        }
        lock.unlock()

        guard let bin = locateBinary() else { return nil }
        let proc = Process()
        proc.executableURL = bin
        proc.arguments = ["--version"]
        let pipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = errPipe
        do {
            try proc.run()
            proc.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            if let text = String(data: data, encoding: .utf8) {
                let lines = text.components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                let versionLine = lines.first { $0.hasPrefix("HandBrake ") } ?? lines.first
                if let line = versionLine {
                    lock.lock()
                    cachedVersion = line
                    lock.unlock()
                    return line
                }
            }
        } catch {
            return nil
        }
        return nil
    }
}

public final class TranscodeRunner {
    private static let progressRegex = try! NSRegularExpression(pattern: #"Encoding: task \d+ of \d+,\s*([\d.]+)\s*%"#)
    private static let fpsRegex = try! NSRegularExpression(pattern: #"\(([\d.]+)\s*fps,\s*avg\s*([\d.]+)\s*fps,\s*ETA\s*([^)]+)\)"#)

    private let lock = NSLock()
    private static let outputNamingLock = NSLock()
    private var currentProcess: Process?
    private let proResTranscoder = ProResLogTranscoder()
    private var childRunners: [TranscodeRunner] = []
    private var cancelled = false

    public init() {}

    public func registerChildRunner(_ child: TranscodeRunner) {
        lock.lock()
        let alreadyCancelled = cancelled
        if !alreadyCancelled {
            childRunners.append(child)
        }
        lock.unlock()
        if alreadyCancelled {
            child.cancel()
        }
    }

    public func clearChildRunners() {
        lock.lock()
        childRunners.removeAll()
        lock.unlock()
    }

    public func cancel() {
        lock.lock()
        cancelled = true
        let proc = currentProcess
        let children = childRunners
        lock.unlock()
        proResTranscoder.cancel()
        for child in children {
            child.cancel()
        }
        if let p = proc, p.isRunning {
            p.terminate()
        }
    }

    public func transcode(
        sourceURL: URL,
        options: TranscodeOptions,
        lutLibrary: LUTLibrary = .shared,
        progress: ((TranscodeProgress) -> Void)? = nil
    ) throws -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: sourceURL.path) else {
            throw TranscodeError.sourceMissing(sourceURL.path)
        }

        lock.lock()
        cancelled = false
        lock.unlock()

        try fm.createDirectory(at: options.outputDir, withIntermediateDirectories: true)

        let stem = sourceURL.deletingPathExtension().lastPathComponent
        let suffixTag = makeFilenameTag(options: options)
        let effectiveContainer: TranscodeContainer = options.codecPreset.supportedContainers.contains(options.format)
            ? options.format
            : options.codecPreset.defaultContainer
        let ext = effectiveContainer.fileExtension

        let partialURL = options.outputDir.appendingPathComponent(".partial-\(UUID().uuidString).\(ext)")
        try? fm.removeItem(at: partialURL)

        let useNativeOnly = options.codecPreset.isProRes ||
            (options.grading.isActive && options.codecPreset.supportsNativeColorPass && effectiveContainer != .mkv)

        if useNativeOnly {
            try proResTranscoder.transcode(
                sourceURL: sourceURL,
                outputPartialURL: partialURL,
                codecPreset: options.codecPreset,
                container: effectiveContainer,
                grading: options.grading,
                lutLibrary: lutLibrary,
                maxResolution: options.maxResolution,
                qualityRF: options.qualityRF,
                targetBitrateMbps: options.targetBitrateMbps,
                progress: progress
            )
        } else if options.grading.isActive {
            // 2-stage pipeline: Color Space Transform + LUT + Resizing into temporary ProRes 422 HQ -> HandBrakeCLI target codec
            let intermediateURL = options.outputDir.appendingPathComponent(".color-stage-\(UUID().uuidString).mov")
            defer { try? fm.removeItem(at: intermediateURL) }

            try proResTranscoder.transcode(
                sourceURL: sourceURL,
                outputPartialURL: intermediateURL,
                codecPreset: .prores422HQ,
                container: .mov,
                grading: options.grading,
                lutLibrary: lutLibrary,
                maxResolution: options.maxResolution,
                qualityRF: 18,
                progress: { p in
                    progress?(TranscodeProgress(fraction: p.fraction * 0.45, fps: p.fps, eta: p.eta, rawLine: p.rawLine))
                }
            )

            try runHandBrakeCLI(
                sourceURL: intermediateURL,
                partialURL: partialURL,
                container: effectiveContainer,
                options: options,
                progress: { p in
                    progress?(TranscodeProgress(fraction: 0.45 + p.fraction * 0.55, fps: p.fps, eta: p.eta, rawLine: p.rawLine))
                }
            )
        } else {
            try runHandBrakeCLI(
                sourceURL: sourceURL,
                partialURL: partialURL,
                container: effectiveContainer,
                options: options,
                progress: progress
            )
        }

        let attrs = try? fm.attributesOfItem(atPath: partialURL.path)
        let outSize = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        guard fm.fileExists(atPath: partialURL.path), outSize > 0 else {
            try? fm.removeItem(at: partialURL)
            throw TranscodeError.outputVerificationFailed("输出文件为空或不存在")
        }

        Self.outputNamingLock.lock()
        defer { Self.outputNamingLock.unlock() }
        let committedURL = resolveUniqueOutputURL(dir: options.outputDir, stem: "\(stem)_\(suffixTag)", ext: ext, fm: fm)
        try fm.moveItem(at: partialURL, to: committedURL)
        return committedURL
    }

    private func makeFilenameTag(options: TranscodeOptions) -> String {
        let cleanCodec = options.codecPreset.rawValue.replacingOccurrences(of: "_", with: "-")
        let colorTag = options.grading.filenameTag
        if colorTag.isEmpty {
            return cleanCodec
        }
        return "\(cleanCodec)_\(colorTag)"
    }

    public static func buildHandBrakeArguments(
        sourceURL: URL,
        partialURL: URL,
        container: TranscodeContainer,
        options: TranscodeOptions
    ) -> [String] {
        var args: [String] = [
            "-i", sourceURL.path,
            "-o", partialURL.path,
            "-f", container.rawValue,
            "-e", options.codecPreset.handBrakeEncoderName
        ]

        if let prof = options.codecPreset.handBrakeEncoderProfile {
            args.append(contentsOf: ["--encoder-profile", prof])
        }
        if options.codecPreset.usesQualityRF {
            if let mbps = options.targetBitrateMbps, mbps > 0 {
                args.append(contentsOf: ["-b", "\(mbps * 1000)"])
            } else {
                args.append(contentsOf: ["-q", "\(options.qualityRF)"])
            }
        }
        if let dims = options.maxResolution.dimensions {
            args.append(contentsOf: ["--maxWidth", "\(dims.width)", "--maxHeight", "\(dims.height)"])
        }
        if let fps = options.targetFPS.numericFPS {
            args.append(contentsOf: ["-r", fps, "--cfr"])
        }
        switch options.audioPreset {
        case .copyPassthru:
            args.append(contentsOf: ["--all-audio", "--aencoder", "copy:aac,copy:ac3,copy:eac3,copy:mp3", "--audio-fallback", "av_aac"])
        case .aac256:
            args.append(contentsOf: ["--aencoder", "av_aac", "-B", "256"])
        case .aac128:
            args.append(contentsOf: ["--aencoder", "av_aac", "-B", "128"])
        case .mute:
            args.append(contentsOf: ["--audio", "none"])
        }
        return args
    }

    private func runHandBrakeCLI(
        sourceURL: URL,
        partialURL: URL,
        container: TranscodeContainer,
        options: TranscodeOptions,
        progress: ((TranscodeProgress) -> Void)?
    ) throws {
        let fm = FileManager.default
        guard let bin = HandBrakeLocator.locateBinary() else {
            throw TranscodeError.engineNotFound
        }

        let args = Self.buildHandBrakeArguments(
            sourceURL: sourceURL,
            partialURL: partialURL,
            container: container,
            options: options
        )

        let proc = Process()
        proc.executableURL = bin
        proc.arguments = args

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        proc.standardOutput = stdoutPipe
        proc.standardError = stderrPipe

        let outHandle = stdoutPipe.fileHandleForReading
        var lineBuffer = Data()
        var lastLines: [String] = []
        let lineLock = NSLock()

        outHandle.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty { return }
            lineLock.lock()
            lineBuffer.append(chunk)
            while let range = lineBuffer.firstRange(of: Data([0x0D])) ?? lineBuffer.firstRange(of: Data([0x0A])) {
                let lineData = lineBuffer.subdata(in: 0..<range.lowerBound)
                lineBuffer.removeSubrange(0..<range.upperBound)
                if let line = String(data: lineData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !line.isEmpty {
                    lastLines.append(line)
                    if lastLines.count > 20 { lastLines.removeFirst() }
                    if let parsed = Self.parseProgressLine(line) {
                        progress?(parsed)
                    }
                }
            }
            lineLock.unlock()
        }

        lock.lock()
        let alreadyCancelled = cancelled
        if !alreadyCancelled {
            currentProcess = proc
        }
        lock.unlock()

        if alreadyCancelled {
            outHandle.readabilityHandler = nil
            throw TranscodeError.cancelled
        }

        do {
            try proc.run()
        } catch {
            outHandle.readabilityHandler = nil
            try? fm.removeItem(at: partialURL)
            throw TranscodeError.processFailed(-1, error.localizedDescription)
        }

        proc.waitUntilExit()
        outHandle.readabilityHandler = nil

        let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        let errTail = String(data: errData, encoding: .utf8)?
            .components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .suffix(6)
            .joined(separator: " | ") ?? ""

        lock.lock()
        let wasCancelled = cancelled
        currentProcess = nil
        lock.unlock()

        if wasCancelled {
            try? fm.removeItem(at: partialURL)
            throw TranscodeError.cancelled
        }

        guard proc.terminationStatus == 0 else {
            try? fm.removeItem(at: partialURL)
            lineLock.lock()
            let outTail = lastLines.suffix(4).joined(separator: " | ")
            lineLock.unlock()
            throw TranscodeError.processFailed(proc.terminationStatus, errTail.isEmpty ? outTail : errTail)
        }
    }

    private func resolveUniqueOutputURL(dir: URL, stem: String, ext: String, fm: FileManager) -> URL {
        var candidate = dir.appendingPathComponent("\(stem).\(ext)")
        var idx = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent(String(format: "%@-%02d.%@", stem, idx, ext))
            idx += 1
        }
        return candidate
    }

    public static func parseProgressLine(_ line: String) -> TranscodeProgress? {
        let nsRange = NSRange(line.startIndex..<line.endIndex, in: line)
        guard let m = progressRegex.firstMatch(in: line, range: nsRange),
              m.numberOfRanges >= 2,
              let rPct = Range(m.range(at: 1), in: line),
              let pct = Double(line[rPct]) else {
            return nil
        }

        var fpsVal: Double?
        var etaVal: String?
        if let fm = fpsRegex.firstMatch(in: line, range: nsRange), fm.numberOfRanges >= 4 {
            if let rFps = Range(fm.range(at: 1), in: line) {
                fpsVal = Double(line[rFps])
            }
            if let rEta = Range(fm.range(at: 3), in: line) {
                etaVal = String(line[rEta]).trimmingCharacters(in: .whitespaces)
            }
        }

        let frac = min(1.0, max(0.0, pct / 100.0))
        return TranscodeProgress(fraction: frac, fps: fpsVal, eta: etaVal, rawLine: line)
    }
}
