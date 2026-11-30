import Foundation

public enum CameraVendor: String, Codable, CaseIterable, Sendable {
    case sony
    case dji
    case canon
    case fujifilm
    case panasonic
    case unknown

    public var displayName: String {
        switch self {
        case .sony: return "Sony"
        case .dji: return "DJI"
        case .canon: return "Canon"
        case .fujifilm: return "Fujifilm"
        case .panasonic: return "Panasonic"
        case .unknown: return "Unknown"
        }
    }

    public var usbVendorID: Int? {
        switch self {
        case .sony: return DITConfig.sonyUSBVendorID
        case .dji: return DITConfig.djiUSBVendorID
        case .canon: return DITConfig.canonUSBVendorID
        case .fujifilm: return DITConfig.fujifilmUSBVendorID
        case .panasonic: return DITConfig.panasonicUSBVendorID
        case .unknown: return nil
        }
    }

    public static func fromUSBVendorID(_ vid: Int) -> CameraVendor? {
        switch vid {
        case DITConfig.djiUSBVendorID: return .dji
        case DITConfig.sonyUSBVendorID: return .sony
        case DITConfig.canonUSBVendorID: return .canon
        case DITConfig.fujifilmUSBVendorID: return .fujifilm
        case DITConfig.panasonicUSBVendorID: return .panasonic
        default: return nil
        }
    }
}

public enum DeviceType: String, Codable, Sendable {
    case a6700
    case pocket4
    case sony
    case dji
    case canon
    case fujifilm
    case panasonic
    case unknown

    public var vendor: CameraVendor {
        switch self {
        case .a6700, .sony: return .sony
        case .pocket4, .dji: return .dji
        case .canon: return .canon
        case .fujifilm: return .fujifilm
        case .panasonic: return .panasonic
        case .unknown: return .unknown
        }
    }

    public var prefix: String {
        switch self {
        case .a6700: return DITConfig.a6700Prefix
        case .pocket4: return DITConfig.pocket4Prefix
        case .sony: return "Sony"
        case .dji: return "DJI"
        case .canon: return "Canon"
        case .fujifilm: return "Fuji"
        case .panasonic: return "Lumix"
        case .unknown: return "Unknown"
        }
    }

    public var displayName: String {
        switch self {
        case .a6700: return "A6700 SD"
        case .pocket4: return "Pocket 4"
        case .sony: return "Sony 相机"
        case .dji: return "DJI 设备"
        case .canon: return "Canon 相机"
        case .fujifilm: return "Fujifilm 相机"
        case .panasonic: return "Panasonic 相机"
        case .unknown: return "未识别设备"
        }
    }
}

public enum MediaCategory: String, Codable, CaseIterable, Sendable {
    case jpg
    case raw
    case slog3
    case dlog
    case livephoto
    case clog
    case flog
    case vlog

    public var token: String {
        switch self {
        case .jpg: return DITConfig.tokenJPG
        case .raw: return DITConfig.tokenRAW
        case .slog3: return DITConfig.tokenSLog3
        case .dlog: return DITConfig.tokenDLog
        case .livephoto: return DITConfig.tokenLivePhoto
        case .clog: return DITConfig.tokenCLog
        case .flog: return DITConfig.tokenFLog
        case .vlog: return DITConfig.tokenVLog
        }
    }
}

public struct SourceFile: Codable, Hashable, Sendable {
    public let relPath: String
    public let fileName: String
    public let size: Int64
    public let mtime: Date
    public let category: MediaCategory
    public let shootDate: String // yyyyMMdd
    public let isLivePrimaryMP4: Bool
    public let isSidecar: Bool

    public var isVideoAsset: Bool {
        guard !isSidecar else { return false }
        let ext = (fileName as NSString).pathExtension.uppercased()
        return ext == "MP4" || ext == "MOV" || ext == "MXF" || ext == "MTS" || ext == "M4V"
    }

    public var isJPGPhotoAsset: Bool {
        !isSidecar && category == .jpg
    }

    public var isRAWPhotoAsset: Bool {
        !isSidecar && category == .raw
    }

    public init(
        relPath: String,
        fileName: String,
        size: Int64,
        mtime: Date,
        category: MediaCategory,
        shootDate: String,
        isLivePrimaryMP4: Bool = false,
        isSidecar: Bool = false
    ) {
        self.relPath = relPath
        self.fileName = fileName
        self.size = size
        self.mtime = mtime
        self.category = category
        self.shootDate = shootDate
        self.isLivePrimaryMP4 = isLivePrimaryMP4
        self.isSidecar = isSidecar
    }
}

public struct SkippedEntry: Codable, Hashable, Sendable {
    public let relPath: String
    public let size: Int64
    public let reason: String

    public init(relPath: String, size: Int64, reason: String) {
        self.relPath = relPath
        self.size = size
        self.reason = reason
    }
}

public struct ScanResult: Codable, Sendable {
    public let device: DeviceType
    public let vendor: CameraVendor
    public let detectedModelRaw: String?
    public let detectedModelToken: String?
    public var customAlias: String?
    public let detectedVideoColorSpace: ColorSpaceProfile
    public let detectedVideoColorReason: String
    public let rootPath: String
    public let volumeUUID: String
    public let volumeName: String
    public let totalCapacityBytes: Int64
    public let files: [SourceFile]
    public let skipped: [SkippedEntry]
    public let warnings: [String]
    public let batches: [String]
    public let fingerprint: String

    public init(
        device: DeviceType,
        vendor: CameraVendor? = nil,
        detectedModelRaw: String? = nil,
        detectedModelToken: String? = nil,
        customAlias: String? = nil,
        detectedVideoColorSpace: ColorSpaceProfile? = nil,
        detectedVideoColorReason: String? = nil,
        rootPath: String,
        volumeUUID: String,
        volumeName: String,
        totalCapacityBytes: Int64,
        files: [SourceFile],
        skipped: [SkippedEntry],
        warnings: [String],
        batches: [String],
        fingerprint: String
    ) {
        let resolvedVendor = vendor ?? device.vendor
        let fallbackColor = ColorSpaceProfile.recommendedInput(for: resolvedVendor, modelToken: detectedModelToken)
        self.device = device
        self.vendor = resolvedVendor
        self.detectedModelRaw = detectedModelRaw
        self.detectedModelToken = detectedModelToken
        self.customAlias = customAlias
        self.detectedVideoColorSpace = detectedVideoColorSpace ?? fallbackColor
        self.detectedVideoColorReason = detectedVideoColorReason ?? (fallbackColor == .rec709 ? "标准 Rec.709" : "设备识别：\(fallbackColor.shortBadge)")
        self.rootPath = rootPath
        self.volumeUUID = volumeUUID
        self.volumeName = volumeName
        self.totalCapacityBytes = totalCapacityBytes
        self.files = files
        self.skipped = skipped
        self.warnings = warnings
        self.batches = batches
        self.fingerprint = fingerprint
    }

    public var deviceModelKey: String {
        let modelPart = (detectedModelToken?.isEmpty == false ? detectedModelToken! : device.prefix)
        return "\(vendor.rawValue):\(modelPart)"
    }

    public var effectivePrefix: String {
        if let alias = customAlias {
            let clean = NoteSanitizer.sanitize(alias)
            if !clean.isEmpty { return clean }
        }
        if let token = detectedModelToken, !token.isEmpty {
            return token
        }
        return device.prefix
    }

    public var effectiveDisplayName: String {
        if let alias = customAlias {
            let clean = NoteSanitizer.sanitize(alias)
            if !clean.isEmpty { return clean }
        }
        if let token = detectedModelToken, !token.isEmpty {
            return "\(vendor.displayName) \(token)"
        }
        return device.displayName
    }

    public var totalSourceBytes: Int64 {
        files.reduce(0) { $0 + $1.size }
    }

    public var livePrimaryMP4Bytes: Int64 {
        files.filter { $0.category == .livephoto && $0.isLivePrimaryMP4 }.reduce(0) { $0 + $1.size }
    }

    public var livePrimaryCount: Int {
        files.filter { $0.category == .livephoto && $0.isLivePrimaryMP4 }.count
    }

    public var videoFilesCount: Int {
        files.filter { $0.isVideoAsset }.count
    }

    public var nonLiveVideoFilesCount: Int {
        files.filter { $0.isVideoAsset && $0.category != .livephoto }.count
    }

    public var jpgPhotoFilesCount: Int {
        files.filter { $0.isJPGPhotoAsset }.count
    }

    public var rawPhotoFilesCount: Int {
        files.filter { $0.isRAWPhotoAsset }.count
    }

    public var totalPhotoFilesCount: Int {
        jpgPhotoFilesCount + rawPhotoFilesCount
    }

    public var summaryText: String {
        let capGB = Double(totalCapacityBytes) / 1_000_000_000.0
        let capStr = capGB >= 1 ? String(format: "%.0f GB", capGB) : String(format: "%.1f MB", Double(totalCapacityBytes) / 1_000_000.0)
        let label = effectiveDisplayName
        switch device {
        case .a6700:
            return "\(volumeName) (\(label)) · \(capStr) · \(batches.count) 个批次 · \(files.count) 个文件"
        case .pocket4, .dji:
            let mp4Count = files.filter {
                let ext = ($0.fileName as NSString).pathExtension.uppercased()
                return ext == "MP4" || ext == "MOV"
            }.count
            let liveCount = livePrimaryCount
            if liveCount > 0 {
                return "\(volumeName) (\(label)) · \(capStr) · \(mp4Count) 个视频（实况 \(liveCount) 条）"
            }
            return "\(volumeName) (\(label)) · \(capStr) · \(batches.count) 个目录 · \(files.count) 个文件"
        case .sony, .canon, .fujifilm, .panasonic:
            return "\(volumeName) (\(label)) · \(capStr) · \(batches.count) 个批次 · \(files.count) 个文件"
        case .unknown:
            return "\(volumeName) · \(capStr) · 未识别设备"
        }
    }
}

public struct FolderPlan: Codable, Sendable {
    public let device: DeviceType
    public let shootDate: String
    public let category: MediaCategory
    public let baseName: String
    public var finalName: String
    public let files: [PlannedFile]

    public var partialName: String { "\(finalName).partial" }
}

public enum VideoImportExportMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case originalOnly = "original_only"
    case rec709Only = "rec709_only"
    case both = "both"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .originalOnly: return "仅导出原片（默认）"
        case .rec709Only: return "仅导出还原 Rec.709"
        case .both: return "原片与 Rec.709 两者都出"
        }
    }
}

public struct PlannedFile: Codable, Sendable {
    public let source: SourceFile
    public let destRelPath: String // Relative to folder root (currently fileName)
}
