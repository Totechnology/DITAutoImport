import Foundation

public enum AliasScope: String, Codable, Sendable {
    case cardOnly   // Bound to specific volumeUUID
    case deviceModel // Bound to vendor + detected model key
}

public struct DeviceAliasConfig: Codable, Sendable {
    public var byVolumeUUID: [String: String]
    public var byDeviceModelKey: [String: String]

    public init(byVolumeUUID: [String: String] = [:], byDeviceModelKey: [String: String] = [:]) {
        self.byVolumeUUID = byVolumeUUID
        self.byDeviceModelKey = byDeviceModelKey
    }
}

public final class DeviceAliasStore {
    public static let shared = DeviceAliasStore()

    private let fileURL: URL
    private let lock = NSLock()
    private var config: DeviceAliasConfig

    public init(baseSupportDir: URL = JournalStore.defaultAppSupportDir()) {
        self.fileURL = baseSupportDir.appendingPathComponent("device_aliases.json")
        self.config = DeviceAliasConfig()
        load()
    }

    public func resolveAlias(volumeUUID: String, deviceModelKey: String) -> (alias: String, scope: AliasScope)? {
        lock.lock()
        defer { lock.unlock() }
        if let cardAlias = config.byVolumeUUID[volumeUUID], !cardAlias.isEmpty {
            return (cardAlias, .cardOnly)
        }
        if let modelAlias = config.byDeviceModelKey[deviceModelKey], !modelAlias.isEmpty {
            return (modelAlias, .deviceModel)
        }
        return nil
    }

    public func setAlias(
        _ rawName: String,
        scope: AliasScope,
        volumeUUID: String,
        deviceModelKey: String
    ) {
        let sanitized = NoteSanitizer.sanitize(rawName)
        lock.lock()
        defer { lock.unlock() }
        switch scope {
        case .cardOnly:
            if sanitized.isEmpty {
                config.byVolumeUUID.removeValue(forKey: volumeUUID)
            } else {
                config.byVolumeUUID[volumeUUID] = sanitized
            }
        case .deviceModel:
            if sanitized.isEmpty {
                config.byDeviceModelKey.removeValue(forKey: deviceModelKey)
            } else {
                config.byDeviceModelKey[deviceModelKey] = sanitized
            }
        }
        save()
    }

    public func clearAlias(volumeUUID: String, deviceModelKey: String) {
        lock.lock()
        defer { lock.unlock() }
        config.byVolumeUUID.removeValue(forKey: volumeUUID)
        config.byDeviceModelKey.removeValue(forKey: deviceModelKey)
        save()
    }

    public func snapshot() -> DeviceAliasConfig {
        lock.lock()
        defer { lock.unlock() }
        return config
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        if let decoded = try? JSONDecoder().decode(DeviceAliasConfig.self, from: data) {
            self.config = decoded
        }
    }

    private func save() {
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(config) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
