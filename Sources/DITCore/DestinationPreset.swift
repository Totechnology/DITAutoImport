import Foundation

public struct DestinationPreset: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var paths: [String]
    public let createdAt: Date

    public init(id: UUID = UUID(), name: String, paths: [String], createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.paths = paths
        self.createdAt = createdAt
    }

    public var displayBadge: String {
        "\(paths.count) 路径"
    }
}

public final class DestinationPresetStore: @unchecked Sendable {
    public static let shared = DestinationPresetStore()
    private let lock = NSLock()

    public init() {}

    public static func storeURL(baseSupportDir: URL = JournalStore.defaultAppSupportDir()) -> URL {
        baseSupportDir.appendingPathComponent("destination_presets.json")
    }

    public func list(baseSupportDir: URL = JournalStore.defaultAppSupportDir()) -> [DestinationPreset] {
        lock.lock()
        defer { lock.unlock() }
        let url = Self.storeURL(baseSupportDir: baseSupportDir)
        guard let data = try? Data(contentsOf: url) else { return [] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode([DestinationPreset].self, from: data)) ?? []
    }

    public func save(_ preset: DestinationPreset, baseSupportDir: URL = JournalStore.defaultAppSupportDir()) throws {
        lock.lock()
        defer { lock.unlock() }
        let url = Self.storeURL(baseSupportDir: baseSupportDir)
        var all: [DestinationPreset] = {
            guard let data = try? Data(contentsOf: url) else { return [] }
            let dec = JSONDecoder()
            dec.dateDecodingStrategy = .iso8601
            return (try? dec.decode([DestinationPreset].self, from: data)) ?? []
        }()

        let cleanName = preset.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPaths = preset.paths
            .map { URL(fileURLWithPath: $0).standardizedFileURL.path }
            .filter { !$0.isEmpty }

        guard !cleanName.isEmpty, !cleanPaths.isEmpty else { return }

        let normalized = DestinationPreset(id: preset.id, name: cleanName, paths: cleanPaths, createdAt: preset.createdAt)
        if let idx = all.firstIndex(where: { $0.id == normalized.id || $0.name == normalized.name }) {
            all[idx] = normalized
        } else {
            all.insert(normalized, at: 0)
        }
        try persist(all, to: url)
    }

    public func delete(id: UUID, baseSupportDir: URL = JournalStore.defaultAppSupportDir()) throws {
        lock.lock()
        defer { lock.unlock() }
        let url = Self.storeURL(baseSupportDir: baseSupportDir)
        var all: [DestinationPreset] = {
            guard let data = try? Data(contentsOf: url) else { return [] }
            let dec = JSONDecoder()
            dec.dateDecodingStrategy = .iso8601
            return (try? dec.decode([DestinationPreset].self, from: data)) ?? []
        }()
        all.removeAll { $0.id == id }
        try persist(all, to: url)
    }

    private func persist(_ items: [DestinationPreset], to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        let data = try enc.encode(items)
        try data.write(to: url, options: .atomic)
    }
}
