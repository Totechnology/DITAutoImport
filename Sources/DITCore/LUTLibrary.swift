import Foundation

public enum LUTBrandGroup: String, CaseIterable, Codable, Identifiable, Sendable {
    case all = "all"
    case fujifilm = "fujifilm"
    case kodak = "kodak"
    case polaroid = "polaroid"
    case custom = "custom"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .all: return "全部"
        case .fujifilm: return "富士"
        case .kodak: return "柯达"
        case .polaroid: return "拍立得"
        case .custom: return "自定义"
        }
    }
}

public struct LUTItem: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public var name: String
    public let category: String
    public let brandGroup: LUTBrandGroup
    public let isBuiltIn: Bool
    public let fileName: String?
    public let subtitle: String

    public init(
        id: String,
        name: String,
        category: String,
        brandGroup: LUTBrandGroup? = nil,
        isBuiltIn: Bool,
        fileName: String? = nil,
        subtitle: String
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.brandGroup = brandGroup ?? (isBuiltIn ? .kodak : .custom)
        self.isBuiltIn = isBuiltIn
        self.fileName = fileName
        self.subtitle = subtitle
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, category, brandGroup, isBuiltIn, fileName, subtitle
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        category = try c.decode(String.self, forKey: .category)
        isBuiltIn = try c.decode(Bool.self, forKey: .isBuiltIn)
        fileName = try c.decodeIfPresent(String.self, forKey: .fileName)
        subtitle = try c.decode(String.self, forKey: .subtitle)
        brandGroup = try c.decodeIfPresent(LUTBrandGroup.self, forKey: .brandGroup) ?? (isBuiltIn ? .kodak : .custom)
    }
}

public final class LUTLibrary: @unchecked Sendable {
    public static let shared = LUTLibrary()
    public static let defaultBuiltInID = "builtin_fuji_classic_neg"

    private let lutsDir: URL
    private let indexURL: URL
    private let lock = NSLock()
    private var customItems: [LUTItem] = []
    private var cubeCache: [String: ColorCubeData] = [:]

    /// 12 rich built-in film simulation & cinema print 3D LUTs (Fujifilm open-source inspired, Kodak, Polaroid)
    public static let builtInItems: [LUTItem] = [
        // MARK: Fujifilm (6)
        LUTItem(
            id: "builtin_fuji_classic_neg",
            name: "Fuji Classic Neg 经典负片",
            category: "富士胶片",
            brandGroup: .fujifilm,
            isBuiltIn: true,
            subtitle: "硬朗暗部微青 · 深琥珀红橙 · 街拍扫街灵魂"
        ),
        LUTItem(
            id: "builtin_classic_chrome",
            name: "Fuji Classic Chrome 正片",
            category: "富士胶片",
            brandGroup: .fujifilm,
            isBuiltIn: true,
            subtitle: "克制饱和度 · 冷冽蓝灰暗部 · 纪实人文质感"
        ),
        LUTItem(
            id: "builtin_fuji_eterna",
            name: "Fuji Eterna 电影软片 · 开源",
            category: "富士电影",
            brandGroup: .fujifilm,
            isBuiltIn: true,
            subtitle: "极宽容柔调高光 · 奶油暗部压缩 · 影视级直出"
        ),
        LUTItem(
            id: "builtin_fuji_velvia",
            name: "Fuji Velvia 50 反转片",
            category: "富士风光",
            brandGroup: .fujifilm,
            isBuiltIn: true,
            subtitle: "浓郁翠绿宝蓝 · 高微反差通透感 · 日出山海首选"
        ),
        LUTItem(
            id: "builtin_fuji_pro400h",
            name: "Fuji Pro 400H 日系空气感",
            category: "富士日系",
            brandGroup: .fujifilm,
            isBuiltIn: true,
            subtitle: "青绿薄荷高光 · 清透奶油肤色 · 婚礼户外人像"
        ),
        LUTItem(
            id: "builtin_fuji_acros",
            name: "Fuji ACROS 100 银盐黑白",
            category: "富士黑白",
            brandGroup: .fujifilm,
            isBuiltIn: true,
            subtitle: "细腻绵密灰阶过渡 · 高微反差银盐纹理"
        ),

        // MARK: Kodak (4)
        LUTItem(
            id: "builtin_kodak_portra_400",
            name: "Kodak Portra 400 黄金人像",
            category: "柯达胶片",
            brandGroup: .kodak,
            isBuiltIn: true,
            subtitle: "丝滑金蜜桃肤色 · 温润宽容阴影 · 人像之王"
        ),
        LUTItem(
            id: "builtin_kodak_2383",
            name: "Kodak 2383 电影拷贝曲线",
            category: "柯达电影",
            brandGroup: .kodak,
            isBuiltIn: true,
            subtitle: "D65 醇厚暖高光 · 青蓝深沉暗部 · 院线级胶片感"
        ),
        LUTItem(
            id: "builtin_kodak_gold_200",
            name: "Kodak Gold 200 复古暖阳",
            category: "柯达胶片",
            brandGroup: .kodak,
            isBuiltIn: true,
            subtitle: "金黄怀旧日光 · 暖绿草木色调 · 旅行胶片感"
        ),
        LUTItem(
            id: "builtin_cinestill_800t",
            name: "CineStill 800T 霓虹夜景",
            category: "柯达电影",
            brandGroup: .kodak,
            isBuiltIn: true,
            subtitle: "钨丝冷青底色 · 迷幻红橙霓虹高光 · 夜晚街头"
        ),

        // MARK: Polaroid (2)
        LUTItem(
            id: "builtin_polaroid_sx70",
            name: "Polaroid SX-70 经典宝丽来",
            category: "拍立得",
            brandGroup: .polaroid,
            isBuiltIn: true,
            subtitle: "青绿哑光阴影 · 奶油褪色柔光 · 标志性怀旧相纸"
        ),
        LUTItem(
            id: "builtin_polaroid_600",
            name: "Polaroid 600 午后蓝调",
            category: "拍立得",
            brandGroup: .polaroid,
            isBuiltIn: true,
            subtitle: "品红微醺暗部 · 柔焦高光溢出 · 即影即有质感"
        )
    ]

    public init(baseSupportDir: URL = JournalStore.defaultAppSupportDir()) {
        self.lutsDir = baseSupportDir.appendingPathComponent("luts", isDirectory: true)
        self.indexURL = self.lutsDir.appendingPathComponent("library.json")
        load()
    }

    /// Pre-computes all 12 built-in 33³ 3D LUT cubes concurrently on a background queue for < 1ms LUT switching.
    public func prewarmBuiltInCubesAsync() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            DispatchQueue.concurrentPerform(iterations: Self.builtInItems.count) { idx in
                let id = Self.builtInItems[idx].id
                _ = try? self.cubeData(for: id)
            }
        }
    }

    public func allLUTs() -> [LUTItem] {
        lock.lock()
        let custom = customItems
        lock.unlock()
        return Self.builtInItems + custom
    }

    public func luts(in group: LUTBrandGroup) -> [LUTItem] {
        let all = allLUTs()
        switch group {
        case .all: return all
        case .custom: return all.filter { !$0.isBuiltIn }
        default: return all.filter { $0.brandGroup == group }
        }
    }

    public func item(for id: String?) -> LUTItem? {
        guard let id = id, !id.isEmpty else { return nil }
        return allLUTs().first { $0.id == id }
    }

    public func lutName(for id: String?) -> String {
        guard let id = id, !id.isEmpty else { return "不使用 LUT" }
        if let found = item(for: id) { return found.name }
        switch id {
        case "builtin_teal_orange": return "电影青橙质感"
        case "builtin_noir_bw": return "高反差黑白"
        default: return "自定义 LUT"
        }
    }

    public func importCubeFile(from sourceURL: URL, customName: String? = nil) throws -> LUTItem {
        let parsed = try ColorPipeline.parseCubeFile(at: sourceURL)

        let fm = FileManager.default
        try fm.createDirectory(at: lutsDir, withIntermediateDirectories: true)

        let id = "custom_\(UUID().uuidString.prefix(8))"
        let safeStem = NoteSanitizer.sanitize(customName ?? sourceURL.deletingPathExtension().lastPathComponent)
        let displayName = safeStem.isEmpty ? sourceURL.deletingPathExtension().lastPathComponent : safeStem
        let storedFileName = "\(id)_\(sourceURL.lastPathComponent)"
        let dstURL = lutsDir.appendingPathComponent(storedFileName)

        if fm.fileExists(atPath: dstURL.path) {
            try fm.removeItem(at: dstURL)
        }
        try fm.copyItem(at: sourceURL, to: dstURL)

        let newItem = LUTItem(
            id: id,
            name: displayName,
            category: "自定义 .cube",
            brandGroup: .custom,
            isBuiltIn: false,
            fileName: storedFileName,
            subtitle: "\(parsed.dimension)×\(parsed.dimension)×\(parsed.dimension) 3D LUT"
        )

        lock.lock()
        customItems.insert(newItem, at: 0)
        cubeCache[id] = parsed
        saveLocked()
        lock.unlock()

        return newItem
    }

    public func deleteCustomLUT(id: String) throws {
        lock.lock()
        defer { lock.unlock() }
        guard let idx = customItems.firstIndex(where: { $0.id == id }) else { return }
        let removed = customItems.remove(at: idx)
        cubeCache.removeValue(forKey: id)
        if let fn = removed.fileName {
            let fileURL = lutsDir.appendingPathComponent(fn)
            try? FileManager.default.removeItem(at: fileURL)
        }
        saveLocked()
    }

    public func cubeData(for id: String) throws -> ColorCubeData {
        lock.lock()
        if let cached = cubeCache[id] {
            lock.unlock()
            return cached
        }
        let customMatch = customItems.first(where: { $0.id == id })
        lock.unlock()

        if let item = customMatch, let fn = item.fileName {
            let fileURL = lutsDir.appendingPathComponent(fn)
            let parsed = try ColorPipeline.parseCubeFile(at: fileURL)
            lock.lock()
            cubeCache[id] = parsed
            lock.unlock()
            return parsed
        }

        if let builtInCube = generateBuiltInCube(for: id) {
            lock.lock()
            cubeCache[id] = builtInCube
            lock.unlock()
            return builtInCube
        }
        throw ColorPipelineError.lutNotFound(id)
    }

    private func load() {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: indexURL) else { return }
        if let decoded = try? JSONDecoder().decode([LUTItem].self, from: data) {
            let fm = FileManager.default
            customItems = decoded.filter { item in
                guard !item.isBuiltIn, let fn = item.fileName else { return false }
                return fm.fileExists(atPath: lutsDir.appendingPathComponent(fn).path)
            }
        }
    }

    private func saveLocked() {
        try? FileManager.default.createDirectory(at: lutsDir, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted]
        if let data = try? enc.encode(customItems) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }

    // MARK: - Precision Film Science 3D LUT Generators (33×33×33)

    private func generateBuiltInCube(for id: String) -> ColorCubeData? {
        let supportedLegacy: Set<String> = ["builtin_teal_orange", "builtin_noir_bw"]
        guard Self.builtInItems.contains(where: { $0.id == id }) || supportedLegacy.contains(id) else {
            return nil
        }

        let dim = 33
        let count = dim * dim * dim * 4
        var floats = [Float](repeating: 1.0, count: count)
        let inv = 1.0 / Double(dim - 1)
        let planeStride = dim * dim * 4

        floats.withUnsafeMutableBufferPointer { buf in
            guard let basePtr = buf.baseAddress else { return }
            let rawAddress = UInt(bitPattern: basePtr)
            DispatchQueue.concurrentPerform(iterations: dim) { bIdx in
                let ptr = UnsafeMutablePointer<Float>(bitPattern: rawAddress)!
                let b = Double(bIdx) * inv
                var offset = bIdx * planeStride
                for gIdx in 0..<dim {
                    let g = Double(gIdx) * inv
                    for rIdx in 0..<dim {
                        let r = Double(rIdx) * inv
                        let (or, og, ob) = evaluateBuiltIn(id: id, r: r, g: g, b: b)
                        ptr[offset] = Float(min(1.0, max(0.0, or)))
                        ptr[offset + 1] = Float(min(1.0, max(0.0, og)))
                        ptr[offset + 2] = Float(min(1.0, max(0.0, ob)))
                        ptr[offset + 3] = 1.0
                        offset += 4
                    }
                }
            }
        }

        let data = floats.withUnsafeBufferPointer { Data(buffer: $0) }
        return ColorCubeData(dimension: dim, data: data)
    }

    // MARK: Film Color Math Primitives

    private func clamp01(_ x: Double) -> Double {
        min(1.0, max(0.0, x))
    }

    private func smoothSCurve(_ x: Double, strength: Double) -> Double {
        let c = clamp01(x)
        let s = c * c * (3.0 - 2.0 * c)
        return c + (s - c) * strength
    }

    private func filmicToeShoulder(_ x: Double, toeLift: Double, shoulderRoll: Double, gamma: Double, contrast: Double) -> Double {
        let c = clamp01(x)
        let p = pow(c, gamma)
        let s = p * p * (3.0 - 2.0 * p)
        let mixed = p + (s - p) * contrast
        let lifted = mixed * (1.0 - toeLift) + toeLift * pow(1.0 - c, 2.2)
        // Smooth shoulder compression
        let high = max(0.0, lifted - 0.72)
        return clamp01(lifted - shoulderRoll * high * high * 3.5)
    }

    private func adjustSaturation(_ r: Double, _ g: Double, _ b: Double, factor: Double) -> (Double, Double, Double) {
        let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
        return (
            luma + (r - luma) * factor,
            luma + (g - luma) * factor,
            luma + (b - luma) * factor
        )
    }

    private func rgbToHSL(_ r: Double, _ g: Double, _ b: Double) -> (h: Double, s: Double, l: Double) {
        let maxV = max(r, max(g, b))
        let minV = min(r, min(g, b))
        let l = (maxV + minV) * 0.5
        let d = maxV - minV
        if d < 1e-6 {
            return (0, 0, l)
        }
        let s = l > 0.5 ? d / (2.0 - maxV - minV) : d / (maxV + minV)
        var h: Double
        if maxV == r {
            h = (g - b) / d + (g < b ? 6.0 : 0.0)
        } else if maxV == g {
            h = (b - r) / d + 2.0
        } else {
            h = (r - g) / d + 4.0
        }
        h *= 60.0
        return (h, s, l)
    }

    private func hslToRGB(h: Double, s: Double, l: Double) -> (Double, Double, Double) {
        if s < 1e-6 { return (l, l, l) }
        let hn = ((h.truncatingRemainder(dividingBy: 360.0)) + 360.0).truncatingRemainder(dividingBy: 360.0) / 360.0
        let q = l < 0.5 ? l * (1.0 + s) : l + s - l * s
        let p = 2.0 * l - q
        func hue2rgb(_ tIn: Double) -> Double {
            var t = tIn
            if t < 0 { t += 1.0 }
            if t > 1 { t -= 1.0 }
            if t < 1.0 / 6.0 { return p + (q - p) * 6.0 * t }
            if t < 1.0 / 2.0 { return q }
            if t < 2.0 / 3.0 { return p + (q - p) * (2.0 / 3.0 - t) * 6.0 }
            return p
        }
        return (hue2rgb(hn + 1.0 / 3.0), hue2rgb(hn), hue2rgb(hn - 1.0 / 3.0))
    }

    /// Circular Gaussian weight in degrees around `centerDeg` with half-width `widthDeg`.
    private func hueWeight(_ hueDeg: Double, center: Double, width: Double) -> Double {
        var diff = abs(hueDeg - center)
        if diff > 180.0 { diff = 360.0 - diff }
        if diff >= width { return 0.0 }
        let t = 1.0 - diff / width
        return t * t * (3.0 - 2.0 * t)
    }

    private func evaluateBuiltIn(id: String, r: Double, g: Double, b: Double) -> (Double, Double, Double) {
        let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b

        switch id {
        case "builtin_fuji_classic_neg":
            // Fujifilm Classic Neg (Superia print film inspired):
            // - Punchy contrast with subtle teal shadow cast & warm copper/amber reds
            // - Greens shift deeper & slightly cyan-jade; blues gain cyan depth
            var (hr, hg, hb) = (r, g, b)
            var (h, s, l) = rgbToHSL(hr, hg, hb)
            let wRed = hueWeight(h, center: 6.0, width: 42.0)
            let wYellow = hueWeight(h, center: 54.0, width: 38.0)
            let wGreen = hueWeight(h, center: 120.0, width: 55.0)
            let wBlue = hueWeight(h, center: 220.0, width: 50.0)
            h += 7.0 * wRed - 10.0 * wYellow + 18.0 * wGreen - 10.0 * wBlue
            s = clamp01(s * (1.0 + 0.10 * wRed - 0.14 * wGreen - 0.08 * wBlue))
            l = clamp01(l - 0.035 * s * wGreen - 0.025 * s * wBlue)
            (hr, hg, hb) = hslToRGB(h: h, s: s, l: l)

            var cr = filmicToeShoulder(hr, toeLift: 0.018, shoulderRoll: 0.14, gamma: 0.98, contrast: 0.56)
            var cg = filmicToeShoulder(hg, toeLift: 0.022, shoulderRoll: 0.12, gamma: 0.99, contrast: 0.54)
            var cb = filmicToeShoulder(hb, toeLift: 0.028, shoulderRoll: 0.15, gamma: 1.00, contrast: 0.55)
            // Teal shadows + warm subtle highlights
            let sh = pow(max(0.0, 1.0 - luma * 1.4), 1.7)
            let hi = pow(max(0.0, luma - 0.45) / 0.55, 1.2)
            cr += -0.026 * sh + 0.022 * hi
            cg += 0.012 * sh + 0.008 * hi
            cb += 0.028 * sh - 0.018 * hi
            return (cr, cg, cb)

        case "builtin_classic_chrome":
            // Fujifilm Classic Chrome: documentary subdued chroma, hard shadows, crisp neutral-cyan highlights
            var cr = filmicToeShoulder(r, toeLift: 0.010, shoulderRoll: 0.10, gamma: 1.02, contrast: 0.46)
            var cg = filmicToeShoulder(g, toeLift: 0.012, shoulderRoll: 0.10, gamma: 1.01, contrast: 0.46)
            var cb = filmicToeShoulder(b, toeLift: 0.016, shoulderRoll: 0.10, gamma: 1.00, contrast: 0.46)
            var (h, s, l) = rgbToHSL(cr, cg, cb)
            let wSky = hueWeight(h, center: 215.0, width: 50.0)
            h -= 12.0 * wSky
            s = clamp01(s * (0.76 - 0.08 * hueWeight(h, center: 115.0, width: 55.0)))
            (cr, cg, cb) = hslToRGB(h: h, s: s, l: l)
            let sh = pow(max(0.0, 1.0 - luma * 1.6), 1.5)
            cr -= 0.018 * sh
            cg += 0.006 * sh
            cb += 0.024 * sh
            return (cr, cg, cb)

        case "builtin_fuji_eterna":
            // Fujifilm ETERNA Cinema (open-source cinema emulation style):
            // Ultra-wide highlight rolloff, soft creamy shadows, restrained natural skin/foliage chroma
            var (cr, cg, cb) = adjustSaturation(r, g, b, factor: 0.80)
            cr = filmicToeShoulder(cr, toeLift: 0.032, shoulderRoll: 0.28, gamma: 0.96, contrast: 0.20)
            cg = filmicToeShoulder(cg, toeLift: 0.034, shoulderRoll: 0.28, gamma: 0.96, contrast: 0.20)
            cb = filmicToeShoulder(cb, toeLift: 0.036, shoulderRoll: 0.28, gamma: 0.97, contrast: 0.20)
            // Subtle silver-emerald cast in midtones/shadows
            let mid = sin(luma * Double.pi)
            cg += 0.009 * mid
            cb += 0.010 * (1.0 - luma) * 0.6
            return (cr, cg, cb)

        case "builtin_fuji_velvia":
            // Fujifilm Velvia 50 Slide Film: rich vibrant micro-contrast, luminous emerald greens & deep sapphire blues
            var (h, s, l) = rgbToHSL(r, g, b)
            let wGreen = hueWeight(h, center: 120.0, width: 55.0)
            let wBlue = hueWeight(h, center: 225.0, width: 55.0)
            let wWarm = hueWeight(h, center: 25.0, width: 45.0)
            s = clamp01(s * (1.26 + 0.16 * wGreen + 0.14 * wBlue - 0.05 * wWarm))
            h += 5.0 * wBlue - 4.0 * hueWeight(h, center: 55.0, width: 35.0)
            let (sr, sg, sb) = hslToRGB(h: h, s: s, l: l)
            let cr = filmicToeShoulder(sr, toeLift: 0.004, shoulderRoll: 0.08, gamma: 1.03, contrast: 0.62)
            let cg = filmicToeShoulder(sg, toeLift: 0.004, shoulderRoll: 0.08, gamma: 1.02, contrast: 0.62)
            let cb = filmicToeShoulder(sb, toeLift: 0.006, shoulderRoll: 0.08, gamma: 1.03, contrast: 0.62)
            return (cr, cg, cb)

        case "builtin_fuji_pro400h":
            // Fujifilm Pro 400H Overexposed Airy Pastel Look: lifted soft blacks, minty-cyan greens, clean peach skin
            var (h, s, l) = rgbToHSL(r, g, b)
            let wGreen = hueWeight(h, center: 115.0, width: 55.0)
            let wSkin = hueWeight(h, center: 26.0, width: 36.0)
            h += 14.0 * wGreen + 4.0 * wSkin
            s = clamp01(s * (0.90 - 0.10 * wGreen))
            l = clamp01(l + 0.035 * (1.0 - abs(l - 0.55) * 1.4))
            let (sr, sg, sb) = hslToRGB(h: h, s: s, l: l)
            let cr = filmicToeShoulder(sr, toeLift: 0.030, shoulderRoll: 0.18, gamma: 0.90, contrast: 0.24)
            var cg = filmicToeShoulder(sg, toeLift: 0.036, shoulderRoll: 0.16, gamma: 0.90, contrast: 0.24)
            var cb = filmicToeShoulder(sb, toeLift: 0.038, shoulderRoll: 0.15, gamma: 0.91, contrast: 0.24)
            let hi = max(0.0, luma - 0.4) / 0.6
            cg += 0.014 * hi
            cb += 0.012 * hi
            return (cr, cg, cb)

        case "builtin_fuji_acros":
            // Fujifilm ACROS 100 Yellow-Filtered Silver-Gelatin B&W
            let mono = clamp01(0.35 * r + 0.56 * g + 0.09 * b)
            let c = filmicToeShoulder(mono, toeLift: 0.010, shoulderRoll: 0.14, gamma: 1.01, contrast: 0.72)
            // Tiny warm-silver platinum tone tint
            return (clamp01(c + 0.004 * (1.0 - c)), c, clamp01(c - 0.004 * c))

        case "builtin_kodak_portra_400":
            // Kodak Portra 400: warm golden peach skin tones, lifted open shadows, silky greens
            var (h, s, l) = rgbToHSL(r, g, b)
            let wSkin = hueWeight(h, center: 24.0, width: 38.0)
            let wYellow = hueWeight(h, center: 55.0, width: 38.0)
            let wGreen = hueWeight(h, center: 120.0, width: 50.0)
            h += 4.0 * wSkin - 9.0 * wYellow + 8.0 * wGreen
            s = clamp01(s * (0.94 + 0.12 * wSkin - 0.12 * wGreen))
            let (sr, sg, sb) = hslToRGB(h: h, s: s, l: l)
            var cr = filmicToeShoulder(sr, toeLift: 0.026, shoulderRoll: 0.20, gamma: 0.93, contrast: 0.34)
            var cg = filmicToeShoulder(sg, toeLift: 0.022, shoulderRoll: 0.18, gamma: 0.94, contrast: 0.34)
            var cb = filmicToeShoulder(sb, toeLift: 0.020, shoulderRoll: 0.18, gamma: 0.96, contrast: 0.34)
            let hi = pow(max(0.0, luma - 0.35) / 0.65, 1.1)
            cr += 0.026 * hi
            cg += 0.014 * hi
            cb -= 0.020 * hi
            return (cr, cg, cb)

        case "builtin_kodak_2383":
            // Kodak 2383 D65 Print Film Curve: deep teal blacks, warm golden highlights, iconic cinema separation
            var cr = filmicToeShoulder(r, toeLift: 0.012, shoulderRoll: 0.15, gamma: 1.00, contrast: 0.52)
            var cg = filmicToeShoulder(g, toeLift: 0.015, shoulderRoll: 0.14, gamma: 1.00, contrast: 0.50)
            var cb = filmicToeShoulder(b, toeLift: 0.019, shoulderRoll: 0.16, gamma: 1.01, contrast: 0.50)
            let shadow = max(0.0, 1.0 - luma * 2.0)
            let high = max(0.0, (luma - 0.36) / 0.64)
            cr += 0.036 * high - 0.020 * shadow
            cg += 0.016 * high + 0.008 * shadow
            cb -= 0.040 * high - 0.028 * shadow
            return (cr, cg, cb)

        case "builtin_kodak_gold_200":
            // Kodak Gold 200: nostalgic amber sunlight, warm golds & warm reds
            var (h, s, l) = rgbToHSL(r, g, b)
            let wGreen = hueWeight(h, center: 115.0, width: 55.0)
            let wYellow = hueWeight(h, center: 55.0, width: 45.0)
            h -= 12.0 * wGreen + 8.0 * wYellow
            s = clamp01(s * (1.06 + 0.12 * wYellow))
            let (sr, sg, sb) = hslToRGB(h: h, s: s, l: l)
            var cr = filmicToeShoulder(sr, toeLift: 0.018, shoulderRoll: 0.16, gamma: 0.96, contrast: 0.42)
            var cg = filmicToeShoulder(sg, toeLift: 0.015, shoulderRoll: 0.16, gamma: 0.98, contrast: 0.42)
            var cb = filmicToeShoulder(sb, toeLift: 0.010, shoulderRoll: 0.18, gamma: 1.03, contrast: 0.42)
            cr += 0.028 * (0.3 + 0.7 * luma)
            cg += 0.015 * (0.2 + 0.8 * luma)
            cb -= 0.032 * luma
            return (cr, cg, cb)

        case "builtin_cinestill_800t":
            // CineStill 800T Tungsten Motion Picture Film (Kodak Vision3 500T without remjet):
            // Cool tungsten cyan/teal blues in shadows & midtones + fiery crimson-amber halation in highlights
            var (h, s, l) = rgbToHSL(r, g, b)
            let wBlue = hueWeight(h, center: 220.0, width: 60.0)
            let wWarm = hueWeight(h, center: 20.0, width: 45.0)
            h += -16.0 * wBlue - 8.0 * wWarm
            s = clamp01(s * (1.05 + 0.14 * wBlue + 0.15 * wWarm))
            let (sr, sg, sb) = hslToRGB(h: h, s: s, l: l)
            var cr = filmicToeShoulder(sr, toeLift: 0.018, shoulderRoll: 0.14, gamma: 1.02, contrast: 0.50)
            var cg = filmicToeShoulder(sg, toeLift: 0.024, shoulderRoll: 0.16, gamma: 0.99, contrast: 0.50)
            var cb = filmicToeShoulder(sb, toeLift: 0.036, shoulderRoll: 0.18, gamma: 0.96, contrast: 0.50)
            let coolLow = pow(max(0.0, 1.0 - luma * 1.25), 1.4)
            let haloHigh = pow(max(0.0, luma - 0.58) / 0.42, 1.5)
            cr += -0.055 * coolLow + 0.075 * haloHigh
            cg += 0.018 * coolLow + 0.012 * haloHigh
            cb += 0.085 * coolLow - 0.035 * haloHigh
            return (cr, cg, cb)

        case "builtin_polaroid_sx70":
            // Polaroid SX-70 Integral Instant Film: lifted cyan-slate faded blacks, muted greens, warm creamy highlights
            var (cr, cg, cb) = adjustSaturation(r, g, b, factor: 0.82)
            cr = filmicToeShoulder(cr, toeLift: 0.055, shoulderRoll: 0.22, gamma: 0.96, contrast: 0.30)
            cg = filmicToeShoulder(cg, toeLift: 0.068, shoulderRoll: 0.20, gamma: 0.95, contrast: 0.30)
            cb = filmicToeShoulder(cb, toeLift: 0.064, shoulderRoll: 0.24, gamma: 0.98, contrast: 0.30)
            let sh = max(0.0, 1.0 - luma * 1.6)
            let hi = max(0.0, luma - 0.4) / 0.6
            cr += -0.022 * sh + 0.035 * hi
            cg += 0.026 * sh + 0.018 * hi
            cb += 0.020 * sh - 0.038 * hi
            return (cr, cg, cb)

        case "builtin_polaroid_600":
            // Polaroid 600 Vintage Afternoon: faded dusty magenta-blue shadow cast, soft yellow-ivory highlights
            var (cr, cg, cb) = adjustSaturation(r, g, b, factor: 0.86)
            cr = filmicToeShoulder(cr, toeLift: 0.052, shoulderRoll: 0.20, gamma: 0.95, contrast: 0.28)
            cg = filmicToeShoulder(cg, toeLift: 0.044, shoulderRoll: 0.20, gamma: 0.96, contrast: 0.28)
            cb = filmicToeShoulder(cb, toeLift: 0.065, shoulderRoll: 0.22, gamma: 0.96, contrast: 0.28)
            let sh = max(0.0, 1.0 - luma * 1.5)
            let hi = max(0.0, luma - 0.45) / 0.55
            cr += 0.024 * sh + 0.028 * hi
            cg += -0.012 * sh + 0.020 * hi
            cb += 0.046 * sh - 0.026 * hi
            return (cr, cg, cb)

        case "builtin_teal_orange":
            var cr = smoothSCurve(r, strength: 0.38)
            var cg = smoothSCurve(g, strength: 0.38)
            var cb = smoothSCurve(b, strength: 0.38)
            let sh = pow(max(0.0, 1.0 - luma), 1.6)
            let hi = pow(max(0.0, luma), 1.2)
            cr += -0.08 * sh + 0.065 * hi
            cg += 0.025 * sh + 0.015 * hi
            cb += 0.095 * sh - 0.075 * hi
            return (cr, cg, cb)

        case "builtin_noir_bw":
            let mono = 0.36 * r + 0.54 * g + 0.10 * b
            let contrasted = smoothSCurve(mono, strength: 0.72)
            return (contrasted, contrasted, contrasted)

        default:
            return (r, g, b)
        }
    }
}
