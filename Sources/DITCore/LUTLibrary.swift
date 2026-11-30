import Foundation

public struct LUTItem: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public var name: String
    public let category: String
    public let isBuiltIn: Bool
    public let fileName: String?
    public let subtitle: String

    public init(
        id: String,
        name: String,
        category: String,
        isBuiltIn: Bool,
        fileName: String? = nil,
        subtitle: String
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.isBuiltIn = isBuiltIn
        self.fileName = fileName
        self.subtitle = subtitle
    }
}

public final class LUTLibrary {
    public static let shared = LUTLibrary()
    public static let defaultBuiltInID = "builtin_kodak_2383"

    private let lutsDir: URL
    private let indexURL: URL
    private let lock = NSLock()
    private var customItems: [LUTItem] = []
    private var cubeCache: [String: ColorCubeData] = [:]

    public static let builtInItems: [LUTItem] = [
        LUTItem(
            id: "builtin_kodak_2383",
            name: "Kodak 2383 暖调胶片",
            category: "内置胶片",
            isBuiltIn: true,
            subtitle: "微暖高光 · 柔和暗部对比 · 适合人像与街拍"
        ),
        LUTItem(
            id: "builtin_teal_orange",
            name: "电影青橙质感",
            category: "内置电影",
            isBuiltIn: true,
            subtitle: "高光金橘皮肤保护 · 阴影青蓝立体感"
        ),
        LUTItem(
            id: "builtin_classic_chrome",
            name: "胶片清冷纪实",
            category: "内置日系",
            isBuiltIn: true,
            subtitle: "克制饱和度 · 冷冽蓝灰层次 · 适合阴天与建筑"
        ),
        LUTItem(
            id: "builtin_noir_bw",
            name: "高反差人文黑白",
            category: "内置黑白",
            isBuiltIn: true,
            subtitle: "银盐经典 S 曲线 · 红橙通道肌理增强"
        )
    ]

    public init(baseSupportDir: URL = JournalStore.defaultAppSupportDir()) {
        self.lutsDir = baseSupportDir.appendingPathComponent("luts", isDirectory: true)
        self.indexURL = self.lutsDir.appendingPathComponent("library.json")
        load()
    }

    public func allLUTs() -> [LUTItem] {
        lock.lock()
        let custom = customItems
        lock.unlock()
        return Self.builtInItems + custom
    }

    public func item(for id: String?) -> LUTItem? {
        guard let id = id, !id.isEmpty else { return nil }
        return allLUTs().first { $0.id == id }
    }

    public func lutName(for id: String?) -> String {
        guard let id = id, !id.isEmpty else { return "不使用 LUT" }
        return item(for: id)?.name ?? "自定义 LUT"
    }

    public func importCubeFile(from sourceURL: URL, customName: String? = nil) throws -> LUTItem {
        // Validate .cube first before copying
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
            category: "导入 .cube",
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
        if let fileName = removed.fileName {
            let fileURL = lutsDir.appendingPathComponent(fileName)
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
        let custom = customItems.first { $0.id == id }
        lock.unlock()

        let cube: ColorCubeData
        if let builtIn = generateBuiltInCube(for: id) {
            cube = builtIn
        } else if let customItem = custom, let fileName = customItem.fileName {
            let fileURL = lutsDir.appendingPathComponent(fileName)
            cube = try ColorPipeline.parseCubeFile(at: fileURL)
        } else {
            throw ColorPipelineError.lutNotFound(id)
        }

        lock.lock()
        cubeCache[id] = cube
        lock.unlock()
        return cube
    }

    // MARK: - Persistence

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

    // MARK: - Built-in Mathematical Creative 3D LUT Generators

    private func generateBuiltInCube(for id: String) -> ColorCubeData? {
        guard Self.builtInItems.contains(where: { $0.id == id }) else { return nil }

        let dim = 33
        var floats = [Float]()
        floats.reserveCapacity(dim * dim * dim * 4)

        for bIdx in 0..<dim {
            let b = Double(bIdx) / Double(dim - 1)
            for gIdx in 0..<dim {
                let g = Double(gIdx) / Double(dim - 1)
                for rIdx in 0..<dim {
                    let r = Double(rIdx) / Double(dim - 1)

                    let (or, og, ob) = evaluateBuiltIn(id: id, r: r, g: g, b: b)
                    floats.append(Float(min(1.0, max(0.0, or))))
                    floats.append(Float(min(1.0, max(0.0, og))))
                    floats.append(Float(min(1.0, max(0.0, ob))))
                    floats.append(1.0)
                }
            }
        }

        let data = floats.withUnsafeBufferPointer { Data(buffer: $0) }
        return ColorCubeData(dimension: dim, data: data)
    }

    private func smoothSCurve(_ x: Double, strength: Double) -> Double {
        let clamped = min(1.0, max(0.0, x))
        let s = clamped * clamped * (3.0 - 2.0 * clamped)
        return clamped + (s - clamped) * strength
    }

    private func evaluateBuiltIn(id: String, r: Double, g: Double, b: Double) -> (Double, Double, Double) {
        let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
        switch id {
        case "builtin_kodak_2383":
            // Print-film toe lift + warm highlights + rich teal-leaning deep blacks
            var cr = smoothSCurve(r, strength: 0.45)
            var cg = smoothSCurve(g, strength: 0.45)
            var cb = smoothSCurve(b, strength: 0.45)
            let lift = 0.014
            cr = cr * (1.0 - lift) + lift
            cg = cg * (1.0 - lift) + lift
            cb = cb * (1.0 - lift) + lift

            let shadow = max(0.0, 1.0 - luma * 2.2)
            let high = max(0.0, (luma - 0.35) / 0.65)
            cr += 0.032 * high - 0.015 * shadow
            cg += 0.014 * high + 0.008 * shadow
            cb -= 0.038 * high - 0.022 * shadow
            return (cr, cg, cb)

        case "builtin_teal_orange":
            // Push shadows toward cool teal & mid/highlights toward warm orange-gold
            var cr = smoothSCurve(r, strength: 0.38)
            var cg = smoothSCurve(g, strength: 0.38)
            var cb = smoothSCurve(b, strength: 0.38)
            let sh = pow(max(0.0, 1.0 - luma), 1.6)
            let hi = pow(max(0.0, luma), 1.2)
            cr += -0.08 * sh + 0.065 * hi
            cg += 0.025 * sh + 0.015 * hi
            cb += 0.095 * sh - 0.075 * hi
            return (cr, cg, cb)

        case "builtin_classic_chrome":
            // Desaturated filmic chrome with cool crisp highlights & subtle slate shadows
            let cr0 = smoothSCurve(r, strength: 0.28)
            let cg0 = smoothSCurve(g, strength: 0.28)
            let cb0 = smoothSCurve(b, strength: 0.28)
            let l2 = 0.2126 * cr0 + 0.7152 * cg0 + 0.0722 * cb0
            let sat = 0.78
            let cr = l2 + (cr0 - l2) * sat
            let cg = l2 + (cg0 - l2) * sat
            let cb = l2 + (cb0 - l2) * sat
            return (
                cr - 0.015 * (1.0 - l2),
                cg,
                cb + 0.030 * (1.0 - l2 * 0.4)
            )

        case "builtin_noir_bw":
            // High-contrast silver gelatin monochrome (warm yellow/red filter weighting)
            let mono = 0.36 * r + 0.54 * g + 0.10 * b
            let contrasted = smoothSCurve(mono, strength: 0.72)
            return (contrasted, contrasted, contrasted)

        default:
            return (r, g, b)
        }
    }
}
