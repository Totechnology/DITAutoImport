import Foundation
import CoreImage
import CoreGraphics
import Accelerate

public enum ColorSpaceVendorGroup: String, CaseIterable, Codable, Identifiable, Sendable {
    case standard
    case sony
    case dji
    case canon
    case fujifilm
    case panasonic
    case cinema

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .standard: return "基础 / 标准"
        case .sony: return "Sony 索尼"
        case .dji: return "DJI 大疆"
        case .canon: return "Canon 佳能"
        case .fujifilm: return "Fujifilm 富士"
        case .panasonic: return "Panasonic 松下"
        case .cinema: return "电影机与工作空间"
        }
    }
}

public enum ColorSpaceProfile: String, CaseIterable, Codable, Identifiable, Sendable {
    // Standard
    case rec709 = "rec709"
    case displayP3 = "display_p3"
    case linear = "linear"

    // Sony
    case sonySLog3Cine = "sony_slog3_cine"
    case sonySLog3 = "sony_slog3"
    case sonySLog2 = "sony_slog2"

    // DJI
    case djiDLogM = "dji_dlog_m"
    case djiDLog = "dji_dlog"

    // Canon
    case canonCLog3 = "canon_clog3"
    case canonCLog2 = "canon_clog2"
    case canonCLog = "canon_clog"

    // Fujifilm
    case fujiFLog2 = "fuji_flog2"
    case fujiFLog = "fuji_flog"

    // Panasonic
    case panasonicVLog = "panasonic_vlog"

    // Cinema & Mobile / Working Spaces
    case redLog3G10 = "red_log3g10"
    case davinciIntermediate = "davinci_intermediate"
    case arriLogC3 = "arri_logc3"
    case arriLogC4 = "arri_logc4"
    case acesCCT = "aces_cct"
    case appleLog = "apple_log"
    case nikonNLog = "nikon_nlog"
    case bmdFilmGen5 = "bmd_film_gen5"

    public var id: String { rawValue }

    public var vendorGroup: ColorSpaceVendorGroup {
        switch self {
        case .rec709, .displayP3, .linear: return .standard
        case .sonySLog3Cine, .sonySLog3, .sonySLog2: return .sony
        case .djiDLogM, .djiDLog: return .dji
        case .canonCLog3, .canonCLog2, .canonCLog: return .canon
        case .fujiFLog2, .fujiFLog: return .fujifilm
        case .panasonicVLog: return .panasonic
        case .redLog3G10, .davinciIntermediate, .arriLogC3, .arriLogC4, .acesCCT, .appleLog, .nikonNLog, .bmdFilmGen5:
            return .cinema
        }
    }

    public var isLogSpace: Bool {
        switch self {
        case .rec709, .displayP3, .linear: return false
        default: return true
        }
    }

    public var isDisplayReferred: Bool {
        self == .rec709 || self == .displayP3
    }

    public var displayName: String {
        switch self {
        case .rec709: return "Rec.709 (标准监看)"
        case .displayP3: return "Display P3 (Apple 广色域)"
        case .linear: return "Linear Rec.709 (线性光)"
        case .sonySLog3Cine: return "Sony S-Log3 / S-Gamut3.Cine"
        case .sonySLog3: return "Sony S-Log3 / S-Gamut3"
        case .sonySLog2: return "Sony S-Log2 / S-Gamut"
        case .djiDLogM: return "DJI D-Log M (Pocket 3 · Action)"
        case .djiDLog: return "DJI D-Log / D-Gamut (Pocket 4)"
        case .canonCLog3: return "Canon C-Log3 / Cinema Gamut"
        case .canonCLog2: return "Canon C-Log2 / Cinema Gamut"
        case .canonCLog: return "Canon C-Log / BT.709"
        case .fujiFLog2: return "Fujifilm F-Log2 / F-Gamut"
        case .fujiFLog: return "Fujifilm F-Log / F-Gamut"
        case .panasonicVLog: return "Panasonic V-Log / V-Gamut"
        case .redLog3G10: return "RED Log3G10 / REDWideGamutRGB"
        case .davinciIntermediate: return "DaVinci Wide Gamut / Intermediate"
        case .arriLogC3: return "ARRI LogC3 (EI800) / AWG3"
        case .arriLogC4: return "ARRI LogC4 / AWG4"
        case .acesCCT: return "ACEScct / AP1"
        case .appleLog: return "Apple Log / Rec.2020"
        case .nikonNLog: return "Nikon N-Log / Rec.2020"
        case .bmdFilmGen5: return "Blackmagic Film Gen 5"
        }
    }

    public var shortBadge: String {
        switch self {
        case .rec709: return "Rec.709"
        case .displayP3: return "Display P3"
        case .linear: return "Linear"
        case .sonySLog3Cine: return "S-Log3.Cine"
        case .sonySLog3: return "S-Log3"
        case .sonySLog2: return "S-Log2"
        case .djiDLogM: return "D-Log M"
        case .djiDLog: return "D-Log"
        case .canonCLog3: return "C-Log3"
        case .canonCLog2: return "C-Log2"
        case .canonCLog: return "C-Log"
        case .fujiFLog2: return "F-Log2"
        case .fujiFLog: return "F-Log"
        case .panasonicVLog: return "V-Log"
        case .redLog3G10: return "Log3G10"
        case .davinciIntermediate: return "DWG"
        case .arriLogC3: return "LogC3"
        case .arriLogC4: return "LogC4"
        case .acesCCT: return "ACEScct"
        case .appleLog: return "Apple Log"
        case .nikonNLog: return "N-Log"
        case .bmdFilmGen5: return "BMD Gen5"
        }
    }

    public static var advancedOutputProfiles: [ColorSpaceProfile] {
        [
            .rec709,
            .displayP3,
            .redLog3G10,
            .davinciIntermediate,
            .arriLogC3,
            .arriLogC4,
            .acesCCT,
            .sonySLog3Cine,
            .sonySLog3,
            .djiDLogM,
            .djiDLog,
            .canonCLog3,
            .canonCLog2,
            .fujiFLog2,
            .panasonicVLog,
            .appleLog,
            .nikonNLog,
            .bmdFilmGen5,
            .linear
        ]
    }

    public static func profiles(in group: ColorSpaceVendorGroup) -> [ColorSpaceProfile] {
        allCases.filter { $0.vendorGroup == group }
    }

    public static func recommendedInput(for vendor: CameraVendor, modelToken: String? = nil) -> ColorSpaceProfile {
        switch vendor {
        case .sony: return .sonySLog3Cine
        case .dji:
            let m = (modelToken ?? "").uppercased()
            if m.filter({ $0.isLetter || $0.isNumber }).contains("POCKET4") { return .djiDLog }
            if m.contains("POCKET") || m.contains("ACTION") || m.contains("AIR3") || m.contains("MINI4") {
                return .djiDLogM
            }
            return .djiDLog
        case .canon: return .canonCLog3
        case .fujifilm: return .fujiFLog2
        case .panasonic: return .panasonicVLog
        case .unknown: return .rec709
        }
    }

    /// Read-only inspection of Sony M4ROOT/CLIP sidecar XML metadata (`CaptureGammaEquation` & `CaptureColorPrimaries`).
    public static func detectFromSonyXML(url: URL) -> (profile: ColorSpaceProfile, reason: String)? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        guard let data = try? fh.read(upToCount: 16 * 1024),
              let content = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii) else {
            return nil
        }

        func extractAttribute(itemName: String) -> String? {
            let pattern = #"<Item[^>]*name\s*=\s*["']\#(itemName)["'][^>]*value\s*=\s*["']([^"']+)["']"#
            let altPattern = #"<Item[^>]*value\s*=\s*["']([^"']+)["'][^>]*name\s*=\s*["']\#(itemName)["']"#
            for pat in [pattern, altPattern] {
                if let regex = try? NSRegularExpression(pattern: pat, options: [.caseInsensitive]),
                   let match = regex.firstMatch(in: content, range: NSRange(content.startIndex..., in: content)),
                   let r = Range(match.range(at: 1), in: content) {
                    return String(content[r]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                }
            }
            return nil
        }

        guard let gamma = extractAttribute(itemName: "CaptureGammaEquation") else {
            return nil
        }
        let primaries = extractAttribute(itemName: "CaptureColorPrimaries") ?? ""

        if gamma.contains("s-log3") || gamma.contains("slog3") {
            if gamma.contains("cine") || primaries.contains("cine") {
                return (.sonySLog3Cine, "XML 识别：S-Log3.Cine")
            }
            return (.sonySLog3, "XML 识别：S-Log3")
        }
        if gamma.contains("s-log2") || gamma.contains("slog2") {
            return (.sonySLog2, "XML 识别：S-Log2")
        }
        if gamma.contains("rec709") || gamma.contains("itu709") || gamma.contains("s-cinetone") || gamma.contains("cinetone") || gamma == "std" {
            return (.rec709, "XML 识别：标准 Rec.709")
        }
        return nil
    }

    /// Automatic per-card video color profile detection (strictly read-only).
    public static func detectCardVideoColorSpace(
        root: URL,
        vendor: CameraVendor,
        modelToken: String?,
        files: [SourceFile]
    ) -> (profile: ColorSpaceProfile, reason: String) {
        if vendor == .sony {
            for f in files where f.isSidecar && (f.fileName as NSString).pathExtension.uppercased() == "XML" {
                let xmlURL = root.appendingPathComponent(f.relPath)
                if let xmlResult = detectFromSonyXML(url: xmlURL) {
                    return xmlResult
                }
            }
        }
        let rec = recommendedInput(for: vendor, modelToken: modelToken)
        if rec == .rec709 {
            return (.rec709, "标准 Rec.709")
        }
        return (rec, "设备识别：\(rec.shortBadge)")
    }
}

public struct ColorGradingConfig: Equatable, Codable, Sendable {
    public var enableCST: Bool
    public var inputSpace: ColorSpaceProfile
    public var advancedOutputEnabled: Bool
    public var outputSpace: ColorSpaceProfile
    public var applyToneMapping: Bool
    public var lutID: String?
    public var lutIntensity: Double

    public init(
        enableCST: Bool = false,
        inputSpace: ColorSpaceProfile = .sonySLog3Cine,
        advancedOutputEnabled: Bool = false,
        outputSpace: ColorSpaceProfile = .rec709,
        applyToneMapping: Bool = true,
        lutID: String? = nil,
        lutIntensity: Double = 1.0
    ) {
        self.enableCST = enableCST
        self.inputSpace = inputSpace
        self.advancedOutputEnabled = advancedOutputEnabled
        self.outputSpace = outputSpace
        self.applyToneMapping = applyToneMapping
        self.lutID = lutID
        self.lutIntensity = min(1.0, max(0.0, lutIntensity))
    }

    public var effectiveOutputSpace: ColorSpaceProfile {
        advancedOutputEnabled ? outputSpace : .rec709
    }

    public var hasActiveCST: Bool {
        enableCST && inputSpace != effectiveOutputSpace
    }

    public var hasActiveLUT: Bool {
        guard let id = lutID, !id.isEmpty else { return false }
        return lutIntensity > 0.001
    }

    public var isActive: Bool {
        hasActiveCST || hasActiveLUT
    }

    public var shortBadge: String {
        var parts: [String] = []
        if hasActiveCST {
            parts.append("\(inputSpace.shortBadge)→\(effectiveOutputSpace.shortBadge)")
        }
        if hasActiveLUT {
            let pct = Int((lutIntensity * 100).rounded())
            parts.append("LUT \(pct)%")
        }
        return parts.isEmpty ? "原片色彩" : parts.joined(separator: " + ")
    }

    public var filenameTag: String {
        var parts: [String] = []
        if hasActiveCST {
            parts.append("\(inputSpace.rawValue)-to-\(effectiveOutputSpace.rawValue)")
        }
        if let id = lutID, !id.isEmpty, lutIntensity > 0.001 {
            let cleanID = id
                .replacingOccurrences(of: "builtin_", with: "")
                .replacingOccurrences(of: "custom_", with: "lut_")
                .prefix(18)
            parts.append(String(cleanID))
        }
        return parts.joined(separator: "_")
    }
}

public struct ColorCubeData: Sendable {
    public let dimension: Int
    public let data: Data

    public init(dimension: Int, data: Data) {
        self.dimension = dimension
        self.data = data
    }
}

public enum ColorPipelineError: Error, LocalizedError {
    case missingCustomLUT
    case invalidCubeLUT(String)
    case lutNotFound(String)

    public var errorDescription: String? {
        switch self {
        case .missingCustomLUT:
            return "请选择 .cube 格式的 3D LUT 文件"
        case .invalidCubeLUT(let msg):
            return "无法解析 .cube 3D LUT：\(msg)"
        case .lutNotFound(let id):
            return "未找到指定 LUT (\(id))"
        }
    }
}

public enum ColorPipeline {
    private struct CSTCacheKey: Hashable {
        let input: ColorSpaceProfile
        let output: ColorSpaceProfile
        let toneMap: Bool
    }

    private static let cubeCacheLock = NSLock()
    private static var cstCubeCache: [CSTCacheKey: ColorCubeData] = [:]

    // MARK: - Math Transfer Functions (Forward Linear->Encoded & Inverse Encoded->Linear)

    public static func toLinear(_ v: Double, profile: ColorSpaceProfile) -> Double {
        switch profile {
        case .rec709: return rec709ToLinear(v)
        case .displayP3: return srgbToLinear(v)
        case .linear: return v
        case .sonySLog3Cine, .sonySLog3: return slog3ToLinear(v)
        case .sonySLog2: return slog2ToLinear(v)
        case .djiDLogM: return dlogMToLinear(v)
        case .djiDLog: return dlogToLinear(v)
        case .canonCLog3: return clog3ToLinear(v)
        case .canonCLog2: return clog2ToLinear(v)
        case .canonCLog: return clogToLinear(v)
        case .fujiFLog2: return flog2ToLinear(v)
        case .fujiFLog: return flogToLinear(v)
        case .panasonicVLog: return vlogToLinear(v)
        case .redLog3G10: return log3G10ToLinear(v)
        case .davinciIntermediate: return davinciIntermediateToLinear(v)
        case .arriLogC3: return logC3ToLinear(v)
        case .arriLogC4: return logC4ToLinear(v)
        case .acesCCT: return acesCCTToLinear(v)
        case .appleLog: return appleLogToLinear(v)
        case .nikonNLog: return nlogToLinear(v)
        case .bmdFilmGen5: return bmdGen5ToLinear(v)
        }
    }

    public static func fromLinear(_ l: Double, profile: ColorSpaceProfile) -> Double {
        switch profile {
        case .rec709: return linearToRec709(l)
        case .displayP3: return linearToSRGB(l)
        case .linear: return min(1.0, max(0.0, l))
        case .sonySLog3Cine, .sonySLog3: return linearToSLog3(l)
        case .sonySLog2: return linearToSLog2(l)
        case .djiDLogM: return linearToDLogM(l)
        case .djiDLog: return linearToDLog(l)
        case .canonCLog3: return linearToCLog3(l)
        case .canonCLog2: return linearToCLog2(l)
        case .canonCLog: return linearToCLog(l)
        case .fujiFLog2: return linearToFLog2(l)
        case .fujiFLog: return linearToFLog(l)
        case .panasonicVLog: return linearToVLog(l)
        case .redLog3G10: return linearToLog3G10(l)
        case .davinciIntermediate: return linearToDaVinciIntermediate(l)
        case .arriLogC3: return linearToLogC3(l)
        case .arriLogC4: return linearToLogC4(l)
        case .acesCCT: return linearToACESCCT(l)
        case .appleLog: return linearToAppleLog(l)
        case .nikonNLog: return linearToNLog(l)
        case .bmdFilmGen5: return linearToBMDGen5(l)
        }
    }

    // 1. ITU-R BT.709
    public static func rec709ToLinear(_ v: Double) -> Double {
        let clamped = max(0.0, v)
        return clamped < 0.081 ? clamped / 4.5 : pow((clamped + 0.099) / 1.099, 1.0 / 0.45)
    }

    public static func linearToRec709(_ l: Double) -> Double {
        let clamped = max(0.0, l)
        let res = clamped < 0.018 ? 4.5 * clamped : 1.099 * pow(clamped, 0.45) - 0.099
        return min(1.0, max(0.0, res))
    }

    // 2. sRGB / Display P3 OETF
    public static func srgbToLinear(_ v: Double) -> Double {
        let x = max(0.0, v)
        return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
    }

    public static func linearToSRGB(_ l: Double) -> Double {
        let x = max(0.0, l)
        let res = x <= 0.0031308 ? 12.92 * x : 1.055 * pow(x, 1.0 / 2.4) - 0.055
        return min(1.0, max(0.0, res))
    }

    // 3. RED Log3G10
    public static func linearToLog3G10(_ linear: Double) -> Double {
        let a = 0.224282, b = 155.975327, c = 0.01, g = 15.1927
        let x = linear + c
        return x < 0.0 ? x * g : a * log10(x * b + 1.0)
    }

    public static func log3G10ToLinear(_ y: Double) -> Double {
        let a = 0.224282, b = 155.975327, c = 0.01, g = 15.1927
        return y < 0.0 ? (y / g) - c : ((pow(10.0, y / a) - 1.0) / b) - c
    }

    // 4. Sony S-Log3 & S-Log2
    public static func slog3ToLinear(_ y: Double) -> Double {
        let x10 = y * 1023.0
        if y >= (171.2102946929 / 1023.0) {
            return pow(10.0, (x10 - 420.0) / 261.5) * (0.18 + 0.01) - 0.01
        }
        return (x10 - 95.0) * 0.01125000 / (171.2102946929 - 95.0)
    }

    public static func linearToSLog3(_ x: Double) -> Double {
        if x >= 0.01125000 {
            return (420.0 + log10((x + 0.01) / (0.18 + 0.01)) * 261.5) / 1023.0
        }
        return ((x * (171.2102946929 - 95.0) / 0.01125000) + 95.0) / 1023.0
    }

    public static func slog2ToLinear(_ y: Double) -> Double {
        let cut = 0.030001222851889303
        let k = 0.9
        let c = y / 1.0
        if c >= cut {
            return 0.219 * ((pow(10.0, (c - 0.616596 - 0.03) / 0.432699) - 0.037584) / 0.644) / k
        }
        return (c - cut) / (3.53881278538813 * k)
    }

    public static func linearToSLog2(_ x: Double) -> Double {
        let scaled = x * 0.9 / 0.219
        if x >= 0.0 {
            return 0.432699 * log10(scaled * 0.644 + 0.037584) + 0.616596 + 0.03
        }
        return x * 3.53881278538813 * 0.9 + 0.030001222851889303
    }

    // 5. DJI D-Log & D-Log M
    /// DJI D-Log (DJI Cinema Color System whitepaper, Rev 1.0 / X9 revision).
    /// Forward: out = 6.025*in + 0.0929 (in <= 0.0078); otherwise log10(in*0.9892 + 0.0108)*0.256663 + 0.584555.
    /// The 0.584555 offset is what puts 18% grey at code 0.3987 (10-bit 408) and 4200% at 1.0.
    public static func dlogToLinear(_ y: Double) -> Double {
        if y <= 0.14 {
            return (y - 0.0929) / 6.025
        }
        return (pow(10.0, 3.89616 * y - 2.27752) - 0.0108) / 0.9892
    }

    public static func linearToDLog(_ x: Double) -> Double {
        if x <= 0.0078 {
            return 6.025 * x + 0.0929
        }
        return log10(x * 0.9892 + 0.0108) * 0.256663 + 0.584555
    }

    // DJI D-Log M — DJI never published the curve. These constants are Thatcher Freeman's
    // empirical fit to recorded DJI Pocket 3 D-Log M clips (`dwg-transforms` RCM IDTs),
    // the same fit the Resolve community uses for Pocket / Action / Mini bodies.
    // 18% grey lands at encoded 0.4000, signal 1.0 decodes to ~2.47 scene-linear.
    private static let dlogMXShift = -2.428226947784424
    private static let dlogMYShift = 0.9327186346054077
    private static let dlogMScale = 5.612990379333496
    private static let dlogMSlope = 1.0151796340942383
    private static let dlogMSlope2 = 1.8734303712844849
    private static let dlogMIntercept = 0.5178895592689514
    private static let dlogMCut = 0.6034245491027832
    private static let dlogMMidGrayScale = 0.18 / 12.4054

    public static func dlogMToLinear(_ y: Double) -> Double {
        let tmp = pow(2.0, y * dlogMScale + dlogMYShift) + dlogMXShift
        let out = tmp < dlogMCut ? (tmp * dlogMSlope + dlogMIntercept) : (tmp * dlogMSlope2)
        return out * dlogMMidGrayScale
    }

    public static func linearToDLogM(_ x: Double) -> Double {
        let out = x / dlogMMidGrayScale
        let tmp = out >= (dlogMCut * dlogMSlope2) ? (out / dlogMSlope2) : ((out - dlogMIntercept) / dlogMSlope)
        let arg = max(1e-9, tmp - dlogMXShift)
        return (log2(arg) - dlogMYShift) / dlogMScale
    }

    // 6. Canon C-Log3, C-Log2, C-Log
    public static func clog3ToLinear(_ y: Double) -> Double {
        if y < 0.097465473 {
            return -(pow(10.0, (0.12783901 - y) / 0.36726845) - 1.0) / 14.98325
        } else if y <= 0.15277891 {
            return (y - 0.12512219) / 1.9754998
        }
        return (pow(10.0, (y - 0.12267544) / 0.36726845) - 1.0) / 14.98325
    }

    public static func linearToCLog3(_ x: Double) -> Double {
        if x < -0.014 {
            return -0.36726845 * log10(1.0 - 14.98325 * x) + 0.12783901
        } else if x <= 0.014 {
            return 1.9754998 * x + 0.12512219
        }
        return 0.36726845 * log10(14.98325 * x + 1.0) + 0.12267544
    }

    public static func clog2ToLinear(_ y: Double) -> Double {
        if y < 0.092864125 {
            return -(pow(10.0, (0.092864125 - y) / 0.24136077) - 1.0) / 87.099375 * 0.9
        }
        return (pow(10.0, (y - 0.092864125) / 0.24136077) - 1.0) / 87.099375 * 0.9
    }

    public static func linearToCLog2(_ x: Double) -> Double {
        if x < 0.0 {
            return -0.24136077 * log10(1.0 - 87.099375 * (x / 0.9)) + 0.092864125
        }
        return 0.24136077 * log10(87.099375 * (x / 0.9) + 1.0) + 0.092864125
    }

    public static func clogToLinear(_ y: Double) -> Double {
        if y < 0.0730597 {
            return -(pow(10.0, (0.0730597 - y) / 0.529136) - 1.0) / 10.1596 * 0.9
        }
        return (pow(10.0, (y - 0.0730597) / 0.529136) - 1.0) / 10.1596 * 0.9
    }

    public static func linearToCLog(_ x: Double) -> Double {
        if x < 0.0 {
            return -0.529136 * log10(1.0 - 10.1596 * (x / 0.9)) + 0.0730597
        }
        return 0.529136 * log10(10.1596 * (x / 0.9) + 1.0) + 0.0730597
    }

    // 7. Fujifilm F-Log2 & F-Log
    public static func flog2ToLinear(_ y: Double) -> Double {
        let a = 5.555556, b = 0.064829, c = 0.245281, d = 0.384316, e = 8.799461, f = 0.092864
        let cut2 = 0.100686685370811
        return y >= cut2 ? (pow(10.0, (y - d) / c) - b) / a : (y - f) / e
    }

    public static func linearToFLog2(_ x: Double) -> Double {
        let a = 5.555556, b = 0.064829, c = 0.245281, d = 0.384316, e = 8.799461, f = 0.092864
        let cut1 = 0.000889
        return x >= cut1 ? c * log10(a * x + b) + d : e * x + f
    }

    public static func flogToLinear(_ y: Double) -> Double {
        let a = 0.555556, b = 0.009468, c = 0.344676, d = 0.790453, e = 8.735631, f = 0.092864
        let cut2 = 0.100537775223865
        return y >= cut2 ? (pow(10.0, (y - d) / c) - b) / a : (y - f) / e
    }

    public static func linearToFLog(_ x: Double) -> Double {
        let a = 0.555556, b = 0.009468, c = 0.344676, d = 0.790453, e = 8.735631, f = 0.092864
        let cut1 = 0.00089
        return x >= cut1 ? c * log10(a * x + b) + d : e * x + f
    }

    // 8. Panasonic V-Log
    public static func vlogToLinear(_ y: Double) -> Double {
        let b = 0.00873, c = 0.241514, d = 0.598206, cut2 = 0.181
        return y < cut2 ? (y - 0.125) / 5.6 : pow(10.0, (y - d) / c) - b
    }

    public static func linearToVLog(_ x: Double) -> Double {
        let b = 0.00873, c = 0.241514, d = 0.598206, cut1 = 0.01
        return x < cut1 ? 5.6 * x + 0.125 : c * log10(x + b) + d
    }

    // 9. DaVinci Intermediate
    public static func davinciIntermediateToLinear(_ y: Double) -> Double {
        let A = 0.0075, B = 7.0, C = 0.07329248, M = 10.44426855, logCut = 0.02740668
        if y <= logCut {
            return y / M
        }
        return pow(2.0, (y / C) - B) - A
    }

    public static func linearToDaVinciIntermediate(_ x: Double) -> Double {
        let A = 0.0075, B = 7.0, C = 0.07329248, M = 10.44426855, linCut = 0.00262409
        if x <= linCut {
            return x * M
        }
        return (log2(x + A) + B) * C
    }

    // 10. ARRI LogC3 (EI 800) & ARRI LogC4
    public static func logC3ToLinear(_ y: Double) -> Double {
        let cut = 0.010591, a = 5.555556, b = 0.052272, c = 0.247190, d = 0.385537, e = 5.367655, f = 0.092809
        let eCut = e * cut + f
        return y > eCut ? (pow(10.0, (y - d) / c) - b) / a : (y - f) / e
    }

    public static func linearToLogC3(_ x: Double) -> Double {
        let cut = 0.010591, a = 5.555556, b = 0.052272, c = 0.247190, d = 0.385537, e = 5.367655, f = 0.092809
        return x > cut ? c * log10(a * x + b) + d : e * x + f
    }

    public static func logC4ToLinear(_ y: Double) -> Double {
        let a = 2231.8263090676883, b = 0.9071358748778103, c = 0.09286412512218964
        let s = (7.0 * log(2.0) * pow(2.0, 7.0 - 14.0 * c / b)) / (a * b)
        let t = (pow(2.0, 14.0 * (-c / b) + 6.0) - 64.0) / a
        if y < 0.0 {
            return y * s + t
        }
        let p = 14.0 * (y - c) / b + 6.0
        return (pow(2.0, p) - 64.0) / a
    }

    public static func linearToLogC4(_ x: Double) -> Double {
        let a = 2231.8263090676883, b = 0.9071358748778103, c = 0.09286412512218964
        let s = (7.0 * log(2.0) * pow(2.0, 7.0 - 14.0 * c / b)) / (a * b)
        let t = (pow(2.0, 14.0 * (-c / b) + 6.0) - 64.0) / a
        if x < t {
            return (x - t) / s
        }
        return (log2(a * x + 64.0) - 6.0) / 14.0 * b + c
    }

    // 11. ACEScct
    public static func acesCCTToLinear(_ y: Double) -> Double {
        let encCut = 0.155251141552511
        if y <= encCut {
            return (y - 0.0729055341958355) / 10.5402377416545
        }
        return pow(2.0, y * 17.52 - 9.72)
    }

    public static func linearToACESCCT(_ x: Double) -> Double {
        let linCut = 0.0078125
        if x <= linCut {
            return 10.5402377416545 * x + 0.0729055341958355
        }
        return (log2(x) + 9.72) / 17.52
    }

    // 12. Apple Log (Official Apple Log Profile whitepaper)
    public static func appleLogToLinear(_ y: Double) -> Double {
        let r0 = -0.05641088, rt = 0.01, c = 47.28711236, beta = 0.00964052, gamma = 0.08550479, delta = 0.69336945
        let pt = c * pow(rt - r0, 2.0)
        if y < pt {
            return sqrt(max(0.0, y) / c) + r0
        }
        return pow(2.0, (y - delta) / gamma) - beta
    }

    public static func linearToAppleLog(_ x: Double) -> Double {
        let r0 = -0.05641088, rt = 0.01, c = 47.28711236, beta = 0.00964052, gamma = 0.08550479, delta = 0.69336945
        if x < r0 {
            return 0.0
        } else if x < rt {
            return c * pow(x - r0, 2.0)
        }
        return gamma * log2(x + beta) + delta
    }

    // 13. Nikon N-Log
    public static func nlogToLinear(_ y: Double) -> Double {
        let cut = 452.0 / 1023.0
        if y < cut {
            return pow(max(0.0, y * 1023.0 / 650.0), 3.0) - 0.0075
        }
        return exp((y * 1023.0 - 619.0) / 150.0)
    }

    public static func linearToNLog(_ x: Double) -> Double {
        let cut = 0.328
        if x < cut {
            return (650.0 * pow(max(0.0, x + 0.0075), 1.0 / 3.0)) / 1023.0
        }
        return (150.0 * log(x) + 619.0) / 1023.0
    }

    // 14. Blackmagic Film Gen 5
    public static func bmdGen5ToLinear(_ y: Double) -> Double {
        let a = 0.08692876065491224, b = 0.005494072432257808, c = 0.5300133392291939
        let d = 8.283605932402494, e = 0.09246575342465753
        let logCut = 0.13388378308667
        if y < logCut {
            return (y - e) / d
        }
        return exp((y - c) / a) - b
    }

    public static func linearToBMDGen5(_ x: Double) -> Double {
        let a = 0.08692876065491224, b = 0.005494072432257808, c = 0.5300133392291939
        let d = 8.283605932402494, e = 0.09246575342465753
        let linCut = 0.005
        if x < linCut {
            return d * x + e
        }
        return a * log(x + b) + c
    }

    // MARK: - CIE 1931 Gamut Matrices

    private struct RGBPrimaries {
        let rx: Double, ry: Double
        let gx: Double, gy: Double
        let bx: Double, by: Double
        let wx: Double, wy: Double
    }

    private struct Mat3 {
        var m: (
            Double, Double, Double,
            Double, Double, Double,
            Double, Double, Double
        )

        static let identity = Mat3(m: (1, 0, 0, 0, 1, 0, 0, 0, 1))

        func mulVec(_ x: Double, _ y: Double, _ z: Double) -> (Double, Double, Double) {
            return (
                m.0 * x + m.1 * y + m.2 * z,
                m.3 * x + m.4 * y + m.5 * z,
                m.6 * x + m.7 * y + m.8 * z
            )
        }

        func mul(_ o: Mat3) -> Mat3 {
            return Mat3(m: (
                m.0 * o.m.0 + m.1 * o.m.3 + m.2 * o.m.6,
                m.0 * o.m.1 + m.1 * o.m.4 + m.2 * o.m.7,
                m.0 * o.m.2 + m.1 * o.m.5 + m.2 * o.m.8,

                m.3 * o.m.0 + m.4 * o.m.3 + m.5 * o.m.6,
                m.3 * o.m.1 + m.4 * o.m.4 + m.5 * o.m.7,
                m.3 * o.m.2 + m.4 * o.m.5 + m.5 * o.m.8,

                m.6 * o.m.0 + m.7 * o.m.3 + m.8 * o.m.6,
                m.6 * o.m.1 + m.7 * o.m.4 + m.8 * o.m.7,
                m.6 * o.m.2 + m.7 * o.m.5 + m.8 * o.m.8
            ))
        }

        func inverted() -> Mat3 {
            let a = m.0, b = m.1, c = m.2
            let d = m.3, e = m.4, f = m.5
            let g = m.6, h = m.7, i = m.8

            let c00 = e * i - f * h
            let c01 = -(d * i - f * g)
            let c02 = d * h - e * g
            let c10 = -(b * i - c * h)
            let c11 = a * i - c * g
            let c12 = -(a * h - b * g)
            let c20 = b * f - c * e
            let c21 = -(a * f - c * d)
            let c22 = a * e - b * d

            let det = a * c00 + b * c01 + c * c02
            guard abs(det) > 1e-12 else { return .identity }
            let invDet = 1.0 / det
            return Mat3(m: (
                c00 * invDet, c10 * invDet, c20 * invDet,
                c01 * invDet, c11 * invDet, c21 * invDet,
                c02 * invDet, c12 * invDet, c22 * invDet
            ))
        }
    }

    private enum Gamut {
        case rec709
        case displayP3
        case redWideGamutRGB
        case sGamut3Cine
        case sGamut3
        case djiDGamut
        case djiDLogM
        case canonCinemaGamut
        case bt2020
        case vGamut
        case davinciWideGamut
        case arriAWG3
        case arriAWG4
        case acesAP1
        case bmdWideGamutGen5

        var primaries: RGBPrimaries {
            switch self {
            case .rec709:
                return RGBPrimaries(rx: 0.6400, ry: 0.3300, gx: 0.3000, gy: 0.6000, bx: 0.1500, by: 0.0600, wx: 0.3127, wy: 0.3290)
            case .displayP3:
                return RGBPrimaries(rx: 0.6800, ry: 0.3200, gx: 0.2650, gy: 0.6900, bx: 0.1500, by: 0.0600, wx: 0.3127, wy: 0.3290)
            case .redWideGamutRGB:
                return RGBPrimaries(rx: 0.780308, ry: 0.304253, gx: 0.121595, gy: 1.493994, bx: 0.095612, by: -0.084589, wx: 0.3127, wy: 0.3290)
            case .sGamut3Cine:
                return RGBPrimaries(rx: 0.76600, ry: 0.27500, gx: 0.22500, gy: 0.80000, bx: 0.08900, by: -0.08700, wx: 0.3127, wy: 0.3290)
            case .sGamut3:
                return RGBPrimaries(rx: 0.7300, ry: 0.2800, gx: 0.1400, gy: 0.8550, bx: 0.1000, by: -0.0500, wx: 0.3127, wy: 0.3290)
            case .djiDGamut:
                return RGBPrimaries(rx: 0.7100, ry: 0.3100, gx: 0.2100, gy: 0.8800, bx: 0.0900, by: -0.0800, wx: 0.3127, wy: 0.3290)
            case .djiDLogM:
                // Estimated D-Log M primaries (Thatcher Freeman, fitted to a ColorChecker mini on Pocket 3).
                // D-Log M is NOT Rec.709 — treating it as 709 is what makes the restored image look wrong.
                return RGBPrimaries(rx: 0.74975796, ry: 0.27494141, gx: 0.23212818, gy: 0.67973281, bx: 0.14171257, by: -0.08093975, wx: 0.3127, wy: 0.3290)
            case .canonCinemaGamut:
                return RGBPrimaries(rx: 0.7400, ry: 0.2700, gx: 0.1700, gy: 1.1400, bx: 0.0800, by: -0.1000, wx: 0.3127, wy: 0.3290)
            case .bt2020:
                return RGBPrimaries(rx: 0.7080, ry: 0.2920, gx: 0.1700, gy: 0.7970, bx: 0.1310, by: 0.0460, wx: 0.3127, wy: 0.3290)
            case .vGamut:
                return RGBPrimaries(rx: 0.7300, ry: 0.2800, gx: 0.1650, gy: 0.8400, bx: 0.1000, by: -0.0300, wx: 0.3127, wy: 0.3290)
            case .davinciWideGamut:
                return RGBPrimaries(rx: 0.8000, ry: 0.3130, gx: 0.1682, gy: 0.9877, bx: 0.0790, by: -0.1155, wx: 0.3127, wy: 0.3290)
            case .arriAWG3:
                return RGBPrimaries(rx: 0.6840, ry: 0.3130, gx: 0.2210, gy: 0.8480, bx: 0.0861, by: -0.1020, wx: 0.3127, wy: 0.3290)
            case .arriAWG4:
                return RGBPrimaries(rx: 0.7347, ry: 0.2653, gx: 0.1424, gy: 0.8576, bx: 0.0991, by: -0.0308, wx: 0.3127, wy: 0.3290)
            case .acesAP1:
                // D60 white point adapted smoothly using AP1 primaries
                return RGBPrimaries(rx: 0.7130, ry: 0.2930, gx: 0.1650, gy: 0.8300, bx: 0.1280, by: 0.0440, wx: 0.32168, wy: 0.33767)
            case .bmdWideGamutGen5:
                return RGBPrimaries(rx: 0.7177215, ry: 0.3171181, gx: 0.2280410, gy: 0.8615690, bx: 0.1005841, by: -0.0820452, wx: 0.3127, wy: 0.3290)
            }
        }
    }

    private static func gamut(for profile: ColorSpaceProfile) -> Gamut {
        switch profile {
        case .rec709, .linear, .canonCLog: return .rec709
        case .displayP3: return .displayP3
        case .sonySLog3Cine: return .sGamut3Cine
        case .sonySLog3, .sonySLog2: return .sGamut3
        case .djiDLog: return .djiDGamut
        case .djiDLogM: return .djiDLogM
        case .canonCLog3, .canonCLog2: return .canonCinemaGamut
        case .fujiFLog2, .fujiFLog, .appleLog, .nikonNLog: return .bt2020
        case .panasonicVLog: return .vGamut
        case .redLog3G10: return .redWideGamutRGB
        case .davinciIntermediate: return .davinciWideGamut
        case .arriLogC3: return .arriAWG3
        case .arriLogC4: return .arriAWG4
        case .acesCCT: return .acesAP1
        case .bmdFilmGen5: return .bmdWideGamutGen5
        }
    }

    private static func rgbToXYZMatrix(_ p: RGBPrimaries) -> Mat3 {
        let xr = p.rx / p.ry, yr = 1.0, zr = (1.0 - p.rx - p.ry) / p.ry
        let xg = p.gx / p.gy, yg = 1.0, zg = (1.0 - p.gx - p.gy) / p.gy
        let xb = p.bx / p.by, yb = 1.0, zb = (1.0 - p.bx - p.by) / p.by

        let base = Mat3(m: (
            xr, xg, xb,
            yr, yg, yb,
            zr, zg, zb
        ))
        let Xw = p.wx / p.wy
        let Yw = 1.0
        let Zw = (1.0 - p.wx - p.wy) / p.wy
        let (sr, sg, sb) = base.inverted().mulVec(Xw, Yw, Zw)

        return Mat3(m: (
            sr * xr, sg * xg, sb * xb,
            sr * yr, sg * yg, sb * yb,
            sr * zr, sg * zg, sb * zb
        ))
    }

    /// 3x3 Bradford chromatic adaptation matrix when converting between D65 and ACES AP1 (D60)
    private static func conversionMatrix(from src: Gamut, to dst: Gamut) -> Mat3 {
        if src == dst { return .identity }
        let sp = src.primaries
        let dp = dst.primaries
        let mSrc = rgbToXYZMatrix(sp)
        let mDstInv = rgbToXYZMatrix(dp).inverted()

        if abs(sp.wx - dp.wx) < 1e-4 && abs(sp.wy - dp.wy) < 1e-4 {
            return mDstInv.mul(mSrc)
        }

        // Bradford CAT
        let bradford = Mat3(m: (
            0.8951, 0.2664, -0.1614,
            -0.7502, 1.7135, 0.0367,
            0.0389, -0.0685, 1.0296
        ))
        let bradfordInv = bradford.inverted()

        let ws = (sp.wx / sp.wy, 1.0, (1.0 - sp.wx - sp.wy) / sp.wy)
        let wd = (dp.wx / dp.wy, 1.0, (1.0 - dp.wx - dp.wy) / dp.wy)
        let (rS, gS, bS) = bradford.mulVec(ws.0, ws.1, ws.2)
        let (rD, gD, bD) = bradford.mulVec(wd.0, wd.1, wd.2)

        let scale = Mat3(m: (
            rD / rS, 0, 0,
            0, gD / gS, 0,
            0, 0, bD / bS
        ))
        let cat = bradfordInv.mul(scale.mul(bradford))
        return mDstInv.mul(cat.mul(mSrc))
    }

    static func liveMatrix(from input: ColorSpaceProfile, to output: ColorSpaceProfile) -> (SIMD3<Double>) -> SIMD3<Double> {
        let m = conversionMatrix(from: gamut(for: input), to: gamut(for: output))
        return { rgb in
            let (r,g,b) = m.mulVec(rgb.x, rgb.y, rgb.z)
            return SIMD3(r, g, b)
        }
    }

    // MARK: - Rendering Transform (ACES Reference Gamut Compression + AgX Base)

    /// ACES Reference Gamut Compression (S-2021-001) parameters, applied in ACEScg / AP1.
    /// Compresses distance-from-achromatic instead of clipping channels, so out-of-gamut
    /// saturated colours keep their hue instead of skewing into neon primaries.
    private static let rgcThreshold: (Double, Double, Double) = (0.815, 0.803, 0.880)
    private static let rgcLimit: (Double, Double, Double) = (1.147, 1.264, 1.312)
    private static let rgcPower: Double = 1.2

    private static func rgcCompressDistance(_ dist: Double, limit: Double, threshold: Double) -> Double {
        if dist < threshold { return dist }
        let scl = (limit - threshold) / pow(pow((1.0 - threshold) / (limit - threshold), -rgcPower) - 1.0, 1.0 / rgcPower)
        let nd = (dist - threshold) / scl
        return threshold + scl * nd / pow(1.0 + pow(nd, rgcPower), 1.0 / rgcPower)
    }

    private static func gamutCompressAP1(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        let ach = max(r, max(g, b))
        guard ach > 1e-9 else { return (r, g, b) }
        let absAch = abs(ach)
        let cr = rgcCompressDistance((ach - r) / absAch, limit: rgcLimit.0, threshold: rgcThreshold.0)
        let cg = rgcCompressDistance((ach - g) / absAch, limit: rgcLimit.1, threshold: rgcThreshold.1)
        let cb = rgcCompressDistance((ach - b) / absAch, limit: rgcLimit.2, threshold: rgcThreshold.2)
        return (ach - cr * absAch, ach - cg * absAch, ach - cb * absAch)
    }

    /// AgX inset matrix (Rec.2020 linear -> AgX base). Rows sum to 1 so neutrals stay neutral.
    private static let agxInset = Mat3(m: (
        0.856627153315983, 0.0951212405381588, 0.0482516061458583,
        0.137318972929847, 0.761241990602591, 0.101439036467562,
        0.11189821299995, 0.0767994186031903, 0.811302368396859
    ))

    /// AgX outset matrix (AgX base -> Rec.709 display, applied in the AgX encoded domain).
    private static let agxOutset = Mat3(m: (
        1.1271005818144368, -0.11060664309660323, -0.016493938717834573,
        -0.1413297634984383, 1.157823702216272, -0.016493938717834257,
        -0.14132976349843826, -0.11060664309660294, 1.2519364065950405
    ))

    private static let agxMinEV: Double = -12.47393
    private static let agxMaxEV: Double = 4.026069

    /// AgX default contrast approximation (6th order fit of the AgX base sigmoid).
    private static func agxContrast(_ x: Double) -> Double {
        let x2 = x * x
        let x4 = x2 * x2
        return 15.5 * x4 * x2
            - 40.14 * x4 * x
            + 31.96 * x4
            - 6.868 * x2 * x
            + 0.4298 * x2
            + 0.1191 * x
            - 0.00232
    }

    private static func agxLogEncode(_ v: Double) -> Double {
        let ev = log2(max(v, 1e-10))
        let t = min(1.0, max(0.0, (ev - agxMinEV) / (agxMaxEV - agxMinEV)))
        return min(1.0, max(0.0, agxContrast(t)))
    }

    /// Rec.2020 scene-linear -> Rec.709 display-linear through the AgX base rendering transform.
    /// AgX keeps mid grey where a video pipeline expects it, adds a real toe (camera log is flat)
    /// and desaturates highlights along a path to white instead of clipping per channel.
    private static func agxRenderToDisplayLinear(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        let (ir, ig, ib) = agxInset.mulVec(r, g, b)
        let (er, eg, eb) = (agxLogEncode(ir), agxLogEncode(ig), agxLogEncode(ib))
        let (or, og, ob) = agxOutset.mulVec(er, eg, eb)
        // AgX output is display-encoded (~gamma 2.2); linearize so the caller can re-encode
        // with the target display's own OETF (Rec.709 / sRGB).
        return (
            pow(min(1.0, max(0.0, or)), 2.2),
            pow(min(1.0, max(0.0, og)), 2.2),
            pow(min(1.0, max(0.0, ob)), 2.2)
        )
    }

    // MARK: - Cube Generation & Blending

    public static func cstCubeData(
        from input: ColorSpaceProfile,
        to output: ColorSpaceProfile,
        applyToneMapping: Bool = true
    ) -> ColorCubeData {
        let key = CSTCacheKey(input: input, output: output, toneMap: applyToneMapping)
        cubeCacheLock.lock()
        if let cached = cstCubeCache[key] {
            cubeCacheLock.unlock()
            return cached
        }
        cubeCacheLock.unlock()

        let dim = 33
        let totalFloats = dim * dim * dim * 4
        var floats = [Float](repeating: 1.0, count: totalFloats)

        // Log -> display goes through the full rendering transform:
        // camera linear -> AP1 -> ACES RGC -> Rec.2020 -> AgX -> Rec.709 display -> output gamut.
        let useRenderingTransform = applyToneMapping && input.isLogSpace && output.isDisplayReferred
        let inputToAP1 = conversionMatrix(from: gamut(for: input), to: .acesAP1)
        let ap1ToRec2020 = conversionMatrix(from: .acesAP1, to: .bt2020)
        let rec709ToOutput = conversionMatrix(from: .rec709, to: gamut(for: output))
        let plainMatrix = conversionMatrix(from: gamut(for: input), to: gamut(for: output))
        let clipPlain = (output == .rec709 || output == .displayP3 || output == .linear)

        floats.withUnsafeMutableBufferPointer { outBuf in
            guard let basePtr = outBuf.baseAddress else { return }
            let rawAddr = Int(bitPattern: basePtr)
            DispatchQueue.concurrentPerform(iterations: dim) { bIdx in
                let ptr = UnsafeMutablePointer<Float>(bitPattern: rawAddr)!
                let fb = Double(bIdx) / Double(dim - 1)
                let lb = toLinear(fb, profile: input)
                let sliceBase = bIdx * dim * dim * 4
                for gIdx in 0..<dim {
                    let fg = Double(gIdx) / Double(dim - 1)
                    let lg = toLinear(fg, profile: input)
                    let rowBase = sliceBase + gIdx * dim * 4
                    for rIdx in 0..<dim {
                        let fr = Double(rIdx) / Double(dim - 1)
                        let lr = toLinear(fr, profile: input)

                        var (mr, mg, mb): (Double, Double, Double)
                        if useRenderingTransform {
                            let (ar, ag, ab) = inputToAP1.mulVec(lr, lg, lb)
                            let (cr, cg, cb) = gamutCompressAP1(ar, ag, ab)
                            let (tr, tg, tb) = ap1ToRec2020.mulVec(cr, cg, cb)
                            let (dr, dg, db) = agxRenderToDisplayLinear(tr, tg, tb)
                            (mr, mg, mb) = rec709ToOutput.mulVec(dr, dg, db)
                        } else {
                            (mr, mg, mb) = plainMatrix.mulVec(lr, lg, lb)
                            if clipPlain {
                                mr = max(0.0, mr)
                                mg = max(0.0, mg)
                                mb = max(0.0, mb)
                            }
                        }

                        let idx = rowBase + rIdx * 4
                        ptr[idx]     = Float(min(1.0, max(0.0, fromLinear(mr, profile: output))))
                        ptr[idx + 1] = Float(min(1.0, max(0.0, fromLinear(mg, profile: output))))
                        ptr[idx + 2] = Float(min(1.0, max(0.0, fromLinear(mb, profile: output))))
                        ptr[idx + 3] = 1.0
                    }
                }
            }
        }

        let data = floats.withUnsafeBufferPointer { Data(buffer: $0) }
        let cube = ColorCubeData(dimension: dim, data: data)

        cubeCacheLock.lock()
        cstCubeCache[key] = cube
        cubeCacheLock.unlock()
        return cube
    }

    private static let identityCubeLock = NSLock()
    private static var identityCubeCache: [Int: [Float]] = [:]

    private static func identityFloats(dimension dim: Int) -> [Float] {
        identityCubeLock.lock()
        if let cached = identityCubeCache[dim] {
            identityCubeLock.unlock()
            return cached
        }
        identityCubeLock.unlock()

        let count = dim * dim * dim
        var buf = [Float](repeating: 1.0, count: count * 4)
        let denom = Float(max(1, dim - 1))
        for bIdx in 0..<dim {
            let idB = Float(bIdx) / denom
            for gIdx in 0..<dim {
                let idG = Float(gIdx) / denom
                for rIdx in 0..<dim {
                    let idR = Float(rIdx) / denom
                    let idx = (bIdx * dim * dim + gIdx * dim + rIdx) * 4
                    buf[idx] = idR
                    buf[idx + 1] = idG
                    buf[idx + 2] = idB
                    buf[idx + 3] = 1.0
                }
            }
        }
        identityCubeLock.lock()
        identityCubeCache[dim] = buf
        identityCubeLock.unlock()
        return buf
    }

    public static func blendCubeWithIdentity(_ cube: ColorCubeData, intensity: Double) -> ColorCubeData {
        var alpha = Float(min(1.0, max(0.0, intensity)))
        if alpha >= 0.999 { return cube }

        let dim = cube.dimension
        let floatCount = dim * dim * dim * 4
        let idFloats = identityFloats(dimension: dim)
        var outFloats = [Float](repeating: 1.0, count: floatCount)

        cube.data.withUnsafeBytes { raw in
            let src = raw.bindMemory(to: Float.self)
            guard let srcPtr = src.baseAddress, src.count >= floatCount else { return }
            var diff = [Float](repeating: 0.0, count: floatCount)
            // vDSP_vsub computes C = B - A (srcPtr - idPtr), then vDSP_vsma computes alpha * diff + idPtr
            idFloats.withUnsafeBufferPointer { idBuf in
                guard let idPtr = idBuf.baseAddress else { return }
                vDSP_vsub(idPtr, 1, srcPtr, 1, &diff, 1, vDSP_Length(floatCount))
                vDSP_vsma(diff, 1, &alpha, idPtr, 1, &outFloats, 1, vDSP_Length(floatCount))
            }
        }

        let blendedData = outFloats.withUnsafeBufferPointer { Data(buffer: $0) }
        return ColorCubeData(dimension: dim, data: blendedData)
    }

    /// Fuses two 3D LUT cubes (`second(first(rgb))`) via parallel trilinear interpolation so GPU runs 1 pass instead of 2.
    public static func fuseCubes(_ first: ColorCubeData, _ second: ColorCubeData) -> ColorCubeData {
        let dim1 = first.dimension
        let dim2 = second.dimension
        let count1 = dim1 * dim1 * dim1
        var outFloats = [Float](repeating: 1.0, count: count1 * 4)
        let maxIdx2 = Float(max(1, dim2 - 1))

        first.data.withUnsafeBytes { raw1 in
            second.data.withUnsafeBytes { raw2 in
                let f1 = raw1.bindMemory(to: Float.self)
                let f2 = raw2.bindMemory(to: Float.self)
                guard let p1 = f1.baseAddress, f1.count >= count1 * 4,
                      let p2 = f2.baseAddress, f2.count >= dim2 * dim2 * dim2 * 4 else { return }

                let addr1 = Int(bitPattern: p1)
                let addr2 = Int(bitPattern: p2)

                outFloats.withUnsafeMutableBufferPointer { outBuf in
                    guard let pOut = outBuf.baseAddress else { return }
                    let addrOut = Int(bitPattern: pOut)

                    DispatchQueue.concurrentPerform(iterations: dim1) { bSlice in
                        let src1 = UnsafePointer<Float>(bitPattern: addr1)!
                        let lut2 = UnsafePointer<Float>(bitPattern: addr2)!
                        let dst = UnsafeMutablePointer<Float>(bitPattern: addrOut)!
                        let sliceOffset = bSlice * dim1 * dim1
                        let strideG = dim2 * 4
                        let strideB = dim2 * dim2 * 4

                        for i in 0..<(dim1 * dim1) {
                            let vIdx = (sliceOffset + i) * 4
                            let r = min(1.0, max(0.0, src1[vIdx])) * maxIdx2
                            let g = min(1.0, max(0.0, src1[vIdx + 1])) * maxIdx2
                            let b = min(1.0, max(0.0, src1[vIdx + 2])) * maxIdx2

                            let r0 = min(dim2 - 1, Int(r))
                            let g0 = min(dim2 - 1, Int(g))
                            let b0 = min(dim2 - 1, Int(b))
                            let r1 = min(dim2 - 1, r0 + 1)
                            let g1 = min(dim2 - 1, g0 + 1)
                            let b1 = min(dim2 - 1, b0 + 1)

                            let fr = r - Float(r0)
                            let fg = g - Float(g0)
                            let fb = b - Float(b0)

                            let i000 = b0 * strideB + g0 * strideG + r0 * 4
                            let i100 = b0 * strideB + g0 * strideG + r1 * 4
                            let i010 = b0 * strideB + g1 * strideG + r0 * 4
                            let i110 = b0 * strideB + g1 * strideG + r1 * 4
                            let i001 = b1 * strideB + g0 * strideG + r0 * 4
                            let i101 = b1 * strideB + g0 * strideG + r1 * 4
                            let i011 = b1 * strideB + g1 * strideG + r0 * 4
                            let i111 = b1 * strideB + g1 * strideG + r1 * 4

                            for c in 0..<3 {
                                let c00 = lut2[i000 + c] + (lut2[i100 + c] - lut2[i000 + c]) * fr
                                let c10 = lut2[i010 + c] + (lut2[i110 + c] - lut2[i010 + c]) * fr
                                let c01 = lut2[i001 + c] + (lut2[i101 + c] - lut2[i001 + c]) * fr
                                let c11 = lut2[i011 + c] + (lut2[i111 + c] - lut2[i011 + c]) * fr
                                let c0 = c00 + (c10 - c00) * fg
                                let c1 = c01 + (c11 - c01) * fg
                                dst[vIdx + c] = min(1.0, max(0.0, c0 + (c1 - c0) * fb))
                            }
                            dst[vIdx + 3] = 1.0
                        }
                    }
                }
            }
        }

        let fusedData = outFloats.withUnsafeBufferPointer { Data(buffer: $0) }
        return ColorCubeData(dimension: dim1, data: fusedData)
    }

    public static func makeFilters(
        grading: ColorGradingConfig,
        lutLibrary: LUTLibrary = .shared
    ) throws -> [CIFilter] {
        var cstCube: ColorCubeData?
        if grading.hasActiveCST {
            cstCube = cstCubeData(
                from: grading.inputSpace,
                to: grading.effectiveOutputSpace,
                applyToneMapping: grading.applyToneMapping
            )
        }

        var lutCube: ColorCubeData?
        if let lutID = grading.lutID, !lutID.isEmpty, grading.lutIntensity > 0.001 {
            let rawLUT = try lutLibrary.cubeData(for: lutID)
            lutCube = blendCubeWithIdentity(rawLUT, intensity: grading.lutIntensity)
        }

        if let c1 = cstCube, let c2 = lutCube {
            let fused = fuseCubes(c1, c2)
            if let f = makeColorCubeFilter(cube: fused) {
                return [f]
            }
        }
        if let c1 = cstCube, let f = makeColorCubeFilter(cube: c1) {
            return [f]
        }
        if let c2 = lutCube, let f = makeColorCubeFilter(cube: c2) {
            return [f]
        }
        return []
    }

    public static func apply(filters: [CIFilter], to image: CIImage) -> CIImage {
        var current = image
        let extent = image.extent
        for filter in filters {
            filter.setValue(current, forKey: kCIInputImageKey)
            if let out = filter.outputImage {
                current = out.cropped(to: extent)
            }
        }
        return current
    }

    // MARK: - .cube 3D LUT Parser

    public static func parseCubeFile(at url: URL) throws -> ColorCubeData {
        let text = try String(contentsOf: url, encoding: .utf8)
        var size: Int?
        var domainMin: (Float, Float, Float) = (0, 0, 0)
        var domainMax: (Float, Float, Float) = (1, 1, 1)
        var entries: [Float] = []

        for rawLine in text.components(separatedBy: .newlines) {
            let stripped = rawLine.split(separator: "#", maxSplits: 1).first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if stripped.isEmpty { continue }
            let parts = stripped.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            if parts.isEmpty { continue }

            let keyword = parts[0].uppercased()
            if keyword == "TITLE" || keyword == "LUT_1D_SIZE" {
                if keyword == "LUT_1D_SIZE" {
                    throw ColorPipelineError.invalidCubeLUT("暂仅支持 3D LUT（LUT_3D_SIZE）")
                }
                continue
            } else if keyword == "LUT_3D_SIZE", parts.count >= 2, let n = Int(parts[1]), n >= 2, n <= 65 {
                size = n
                entries.reserveCapacity(n * n * n * 4)
                continue
            } else if keyword == "DOMAIN_MIN", parts.count >= 4,
                      let r = Float(parts[1]), let g = Float(parts[2]), let b = Float(parts[3]) {
                domainMin = (r, g, b)
                continue
            } else if keyword == "DOMAIN_MAX", parts.count >= 4,
                      let r = Float(parts[1]), let g = Float(parts[2]), let b = Float(parts[3]) {
                domainMax = (r, g, b)
                continue
            } else if parts.count >= 3,
                      let r = Float(parts[0]), let g = Float(parts[1]), let b = Float(parts[2]) {
                let nr = normalize(r, min: domainMin.0, max: domainMax.0)
                let ng = normalize(g, min: domainMin.1, max: domainMax.1)
                let nb = normalize(b, min: domainMin.2, max: domainMax.2)
                entries.append(min(1.0, max(0.0, nr)))
                entries.append(min(1.0, max(0.0, ng)))
                entries.append(min(1.0, max(0.0, nb)))
                entries.append(1.0)
            }
        }

        guard let dim = size else {
            throw ColorPipelineError.invalidCubeLUT("缺少 LUT_3D_SIZE 声明")
        }
        let expectedFloats = dim * dim * dim * 4
        guard entries.count == expectedFloats else {
            throw ColorPipelineError.invalidCubeLUT("采样点数量不匹配：预期 \(dim * dim * dim) 条，实际 \(entries.count / 4) 条")
        }

        let data = entries.withUnsafeBufferPointer { Data(buffer: $0) }
        return ColorCubeData(dimension: dim, data: data)
    }

    private static func normalize(_ v: Float, min: Float, max: Float) -> Float {
        let span = max - min
        guard span > 1e-6 else { return v }
        return (v - min) / span
    }

    public static func makeColorCubeFilter(cube: ColorCubeData) -> CIFilter? {
        guard let filter = CIFilter(name: "CIColorCube") else { return nil }
        filter.setValue(cube.dimension, forKey: "inputCubeDimension")
        filter.setValue(cube.data as NSData, forKey: "inputCubeData")
        return filter
    }
}
