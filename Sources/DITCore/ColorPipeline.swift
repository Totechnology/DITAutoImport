import Foundation
import CoreImage

public enum ColorSpaceTransform: String, CaseIterable, Codable, Identifiable, Sendable {
    case keepOriginal = "keep_original"
    case rec709ToLog3G10 = "rec709_to_log3g10"
    case slog3ToLog3G10 = "slog3_to_log3g10"
    case dlogToLog3G10 = "dlog_to_log3g10"
    case clog3ToLog3G10 = "clog3_to_log3g10"
    case flog2ToLog3G10 = "flog2_to_log3g10"
    case vlogToLog3G10 = "vlog_to_log3g10"
    case log3G10ToRec709 = "log3g10_to_rec709"
    case slog3ToRec709 = "slog3_to_rec709"
    case dlogToRec709 = "dlog_to_rec709"
    case clog3ToRec709 = "clog3_to_rec709"
    case flog2ToRec709 = "flog2_to_rec709"
    case vlogToRec709 = "vlog_to_rec709"
    case customCubeLUT = "custom_cube_lut"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .keepOriginal: return "保持原片色彩 (原生透传)"
        case .rec709ToLog3G10: return "Rec.709 → RED Log3G10 / RWG"
        case .slog3ToLog3G10: return "Sony S-Log3 → RED Log3G10 / RWG"
        case .dlogToLog3G10: return "DJI D-Log → RED Log3G10 / RWG"
        case .clog3ToLog3G10: return "Canon C-Log3 → RED Log3G10 / RWG"
        case .flog2ToLog3G10: return "Fujifilm F-Log2 → RED Log3G10 / RWG"
        case .vlogToLog3G10: return "Panasonic V-Log → RED Log3G10 / RWG"
        case .log3G10ToRec709: return "RED Log3G10 / RWG → Rec.709 还原"
        case .slog3ToRec709: return "Sony S-Log3 → Rec.709 还原"
        case .dlogToRec709: return "DJI D-Log → Rec.709 还原"
        case .clog3ToRec709: return "Canon C-Log3 → Rec.709 还原"
        case .flog2ToRec709: return "Fujifilm F-Log2 → Rec.709 还原"
        case .vlogToRec709: return "Panasonic V-Log → Rec.709 还原"
        case .customCubeLUT: return "加载自定义 .cube 3D LUT"
        }
    }

    public var shortBadge: String {
        switch self {
        case .keepOriginal: return "原片色彩"
        case .rec709ToLog3G10: return "709→Log3G10"
        case .slog3ToLog3G10: return "SLog3→Log3G10"
        case .dlogToLog3G10: return "DLog→Log3G10"
        case .clog3ToLog3G10: return "CLog3→Log3G10"
        case .flog2ToLog3G10: return "FLog2→Log3G10"
        case .vlogToLog3G10: return "VLog→Log3G10"
        case .log3G10ToRec709: return "Log3G10→709"
        case .slog3ToRec709: return "SLog3→709"
        case .dlogToRec709: return "DLog→709"
        case .clog3ToRec709: return "CLog3→709"
        case .flog2ToRec709: return "FLog2→709"
        case .vlogToRec709: return "VLog→709"
        case .customCubeLUT: return "3D LUT"
        }
    }

    public var targetsRec709: Bool {
        switch self {
        case .log3G10ToRec709, .slog3ToRec709, .dlogToRec709, .clog3ToRec709, .flog2ToRec709, .vlogToRec709:
            return true
        default:
            return false
        }
    }

    public var targetsLog3G10: Bool {
        switch self {
        case .rec709ToLog3G10, .slog3ToLog3G10, .dlogToLog3G10, .clog3ToLog3G10, .flog2ToLog3G10, .vlogToLog3G10:
            return true
        default:
            return false
        }
    }
}

public struct ColorCubeData: Sendable {
    public let dimension: Int
    public let data: Data
}

public enum ColorPipelineError: Error, LocalizedError {
    case missingCustomLUT
    case invalidCubeLUT(String)

    public var errorDescription: String? {
        switch self {
        case .missingCustomLUT:
            return "请选择 .cube 格式的 3D LUT 文件"
        case .invalidCubeLUT(let msg):
            return "无法解析 .cube 3D LUT：\(msg)"
        }
    }
}

public enum ColorPipeline {
    private static let cubeCacheLock = NSLock()
    private static var cubeCache: [ColorSpaceTransform: ColorCubeData] = [:]

    // MARK: - Transfer Functions (Log / Linear Math)

    /// RED Log3G10 Whitepaper: a=0.224282, b=155.975327, c=0.01, g=15.1927
    public static func linearToLog3G10(_ linear: Double) -> Double {
        let a = 0.224282
        let b = 155.975327
        let c = 0.01
        let g = 15.1927
        let x = linear + c
        if x < 0.0 {
            return x * g
        }
        return a * log10(x * b + 1.0)
    }

    public static func log3G10ToLinear(_ y: Double) -> Double {
        let a = 0.224282
        let b = 155.975327
        let c = 0.01
        let g = 15.1927
        if y < 0.0 {
            return (y / g) - c
        }
        return ((pow(10.0, y / a) - 1.0) / b) - c
    }

    public static func rec709ToLinear(_ v: Double) -> Double {
        let clamped = max(0.0, v)
        if clamped < 0.081 {
            return clamped / 4.5
        }
        return pow((clamped + 0.099) / 1.099, 1.0 / 0.45)
    }

    public static func linearToRec709(_ l: Double) -> Double {
        let clamped = max(0.0, l)
        if clamped < 0.018 {
            return 4.5 * clamped
        }
        return min(1.0, 1.099 * pow(clamped, 0.45) - 0.099)
    }

    public static func slog3ToLinear(_ y: Double) -> Double {
        let x10 = y * 1023.0
        if y >= (171.2102946929 / 1023.0) {
            return pow(10.0, (x10 - 420.0) / 261.5) * (0.18 + 0.01) - 0.01
        }
        return (x10 - 95.0) * 0.01125000 / (171.2102946929 - 95.0)
    }

    public static func dlogToLinear(_ y: Double) -> Double {
        if y <= 0.14 {
            return (y - 0.0929) / 6.025
        }
        return (pow(10.0, (y - 0.389616) / 0.256663) - 0.0108) / 0.9892
    }

    public static func clog3ToLinear(_ y: Double) -> Double {
        if y < 0.097465473 {
            return -(pow(10.0, (0.12783901 - y) / 0.36726845) - 1.0) / 14.98325
        } else if y <= 0.15277891 {
            return (y - 0.12512219) / 1.9754998
        }
        return (pow(10.0, (y - 0.12267544) / 0.36726845) - 1.0) / 14.98325
    }

    public static func flog2ToLinear(_ y: Double) -> Double {
        let a = 5.555556
        let b = 0.064829
        let c = 0.245281
        let d = 0.384316
        let e = 8.799461
        let f = 0.092864
        let cut2 = 0.100686685370811
        if y >= cut2 {
            return (pow(10.0, (y - d) / c) - b) / a
        }
        return (y - f) / e
    }

    public static func vlogToLinear(_ y: Double) -> Double {
        let b = 0.00873
        let c = 0.241514
        let d = 0.598206
        let cut2 = 0.181
        if y < cut2 {
            return (y - 0.125) / 5.6
        }
        return pow(10.0, (y - d) / c) - b
    }

    // MARK: - CIE 1931 Gamut Matrices (All D65 White Point)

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
        case redWideGamutRGB
        case sGamut3Cine
        case djiDGamut
        case canonCinemaGamut
        case bt2020
        case vGamut

        var primaries: RGBPrimaries {
            switch self {
            case .rec709:
                return RGBPrimaries(rx: 0.6400, ry: 0.3300, gx: 0.3000, gy: 0.6000, bx: 0.1500, by: 0.0600, wx: 0.3127, wy: 0.3290)
            case .redWideGamutRGB:
                return RGBPrimaries(rx: 0.780308, ry: 0.304253, gx: 0.121595, gy: 1.493994, bx: 0.095612, by: -0.084589, wx: 0.3127, wy: 0.3290)
            case .sGamut3Cine:
                return RGBPrimaries(rx: 0.76600, ry: 0.27500, gx: 0.22500, gy: 0.80000, bx: 0.08900, by: -0.08700, wx: 0.3127, wy: 0.3290)
            case .djiDGamut:
                return RGBPrimaries(rx: 0.7100, ry: 0.3100, gx: 0.2100, gy: 0.8800, bx: 0.0900, by: -0.0800, wx: 0.3127, wy: 0.3290)
            case .canonCinemaGamut:
                return RGBPrimaries(rx: 0.7400, ry: 0.2700, gx: 0.1700, gy: 1.1400, bx: 0.0800, by: -0.1000, wx: 0.3127, wy: 0.3290)
            case .bt2020:
                return RGBPrimaries(rx: 0.7080, ry: 0.2920, gx: 0.1700, gy: 0.7970, bx: 0.1310, by: 0.0460, wx: 0.3127, wy: 0.3290)
            case .vGamut:
                return RGBPrimaries(rx: 0.7300, ry: 0.2800, gx: 0.1650, gy: 0.8400, bx: 0.1000, by: -0.0300, wx: 0.3127, wy: 0.3290)
            }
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

    private static func conversionMatrix(from src: Gamut, to dst: Gamut) -> Mat3 {
        if src == dst { return .identity }
        let mSrc = rgbToXYZMatrix(src.primaries)
        let mDstInv = rgbToXYZMatrix(dst.primaries).inverted()
        return mDstInv.mul(mSrc)
    }

    /// Gentle filmic highlight rolloff above 0.50 linear so Log super-whites map smoothly into Rec.709 [0, 1]
    private static func filmicShoulder(_ x: Double) -> Double {
        if x <= 0.0 { return 0.0 }
        let pivot = 0.18
        if x <= pivot { return x }
        // Parametric knee mapping high stops into [pivot, 1.0] while preserving derivative near pivot
        let over = x - pivot
        let head = 1.0 - pivot
        return pivot + (over / (1.0 + over / head))
    }

    // MARK: - Cube Builder & Cache

    public static func cubeData(for transform: ColorSpaceTransform, customLUTURL: URL? = nil) throws -> ColorCubeData? {
        if transform == .keepOriginal { return nil }
        if transform == .customCubeLUT {
            guard let lutURL = customLUTURL else {
                throw ColorPipelineError.missingCustomLUT
            }
            return try parseCubeFile(at: lutURL)
        }

        cubeCacheLock.lock()
        if let cached = cubeCache[transform] {
            cubeCacheLock.unlock()
            return cached
        }
        cubeCacheLock.unlock()

        let dim = 33
        var floats = [Float]()
        floats.reserveCapacity(dim * dim * dim * 4)

        let spec = transformSpec(for: transform)
        let matrix = conversionMatrix(from: spec.srcGamut, to: spec.dstGamut)

        for bIdx in 0..<dim {
            let fb = Double(bIdx) / Double(dim - 1)
            let lb = spec.decode(fb)
            for gIdx in 0..<dim {
                let fg = Double(gIdx) / Double(dim - 1)
                let lg = spec.decode(fg)
                for rIdx in 0..<dim {
                    let fr = Double(rIdx) / Double(dim - 1)
                    let lr = spec.decode(fr)

                    var (mr, mg, mb) = matrix.mulVec(lr, lg, lb)
                    if spec.applyRec709Rolloff {
                        mr = filmicShoulder(max(0.0, mr))
                        mg = filmicShoulder(max(0.0, mg))
                        mb = filmicShoulder(max(0.0, mb))
                    }

                    let outR = Float(min(1.0, max(0.0, spec.encode(mr))))
                    let outG = Float(min(1.0, max(0.0, spec.encode(mg))))
                    let outB = Float(min(1.0, max(0.0, spec.encode(mb))))

                    floats.append(outR)
                    floats.append(outG)
                    floats.append(outB)
                    floats.append(1.0)
                }
            }
        }

        let data = floats.withUnsafeBufferPointer { Data(buffer: $0) }
        let cube = ColorCubeData(dimension: dim, data: data)

        cubeCacheLock.lock()
        cubeCache[transform] = cube
        cubeCacheLock.unlock()
        return cube
    }

    private struct TransformSpec {
        let srcGamut: Gamut
        let dstGamut: Gamut
        let decode: (Double) -> Double
        let encode: (Double) -> Double
        let applyRec709Rolloff: Bool
    }

    private static func transformSpec(for transform: ColorSpaceTransform) -> TransformSpec {
        switch transform {
        case .rec709ToLog3G10:
            return TransformSpec(srcGamut: .rec709, dstGamut: .redWideGamutRGB, decode: rec709ToLinear, encode: linearToLog3G10, applyRec709Rolloff: false)
        case .slog3ToLog3G10:
            return TransformSpec(srcGamut: .sGamut3Cine, dstGamut: .redWideGamutRGB, decode: slog3ToLinear, encode: linearToLog3G10, applyRec709Rolloff: false)
        case .dlogToLog3G10:
            return TransformSpec(srcGamut: .djiDGamut, dstGamut: .redWideGamutRGB, decode: dlogToLinear, encode: linearToLog3G10, applyRec709Rolloff: false)
        case .clog3ToLog3G10:
            return TransformSpec(srcGamut: .canonCinemaGamut, dstGamut: .redWideGamutRGB, decode: clog3ToLinear, encode: linearToLog3G10, applyRec709Rolloff: false)
        case .flog2ToLog3G10:
            return TransformSpec(srcGamut: .bt2020, dstGamut: .redWideGamutRGB, decode: flog2ToLinear, encode: linearToLog3G10, applyRec709Rolloff: false)
        case .vlogToLog3G10:
            return TransformSpec(srcGamut: .vGamut, dstGamut: .redWideGamutRGB, decode: vlogToLinear, encode: linearToLog3G10, applyRec709Rolloff: false)
        case .log3G10ToRec709:
            return TransformSpec(srcGamut: .redWideGamutRGB, dstGamut: .rec709, decode: log3G10ToLinear, encode: linearToRec709, applyRec709Rolloff: true)
        case .slog3ToRec709:
            return TransformSpec(srcGamut: .sGamut3Cine, dstGamut: .rec709, decode: slog3ToLinear, encode: linearToRec709, applyRec709Rolloff: true)
        case .dlogToRec709:
            return TransformSpec(srcGamut: .djiDGamut, dstGamut: .rec709, decode: dlogToLinear, encode: linearToRec709, applyRec709Rolloff: true)
        case .clog3ToRec709:
            return TransformSpec(srcGamut: .canonCinemaGamut, dstGamut: .rec709, decode: clog3ToLinear, encode: linearToRec709, applyRec709Rolloff: true)
        case .flog2ToRec709:
            return TransformSpec(srcGamut: .bt2020, dstGamut: .rec709, decode: flog2ToLinear, encode: linearToRec709, applyRec709Rolloff: true)
        case .vlogToRec709:
            return TransformSpec(srcGamut: .vGamut, dstGamut: .rec709, decode: vlogToLinear, encode: linearToRec709, applyRec709Rolloff: true)
        case .keepOriginal, .customCubeLUT:
            return TransformSpec(srcGamut: .rec709, dstGamut: .rec709, decode: { $0 }, encode: { $0 }, applyRec709Rolloff: false)
        }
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
                // Normalize if domain differs from [0,1]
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
