import Foundation
import CryptoKit

public enum Scanner {
    /// Performs a strictly read-only scan of the source volume/directory.
    public static func scan(
        root: URL,
        deviceHint: DeviceType? = nil,
        volumeUUIDOverride: String? = nil,
        usbHintModel: String? = nil,
        aliasStore: DeviceAliasStore = .shared
    ) -> ScanResult {
        let fm = FileManager.default
        let device = deviceHint ?? DeviceIdentifier.identify(root: root)
        let vendor = device.vendor

        let resValues = try? root.resourceValues(forKeys: [
            .volumeUUIDStringKey,
            .volumeNameKey,
            .volumeTotalCapacityKey
        ])
        let volumeUUID = volumeUUIDOverride ?? resValues?.volumeUUIDString ?? root.path
        let volumeName = resValues?.volumeName ?? root.lastPathComponent
        let totalCapacity = Int64(resValues?.volumeTotalCapacity ?? 0)

        var files: [SourceFile] = []
        var skipped: [SkippedEntry] = []
        var warnings: [String] = []
        var batches: [String] = []

        switch device {
        case .a6700:
            scanA6700(root: root, fm: fm, files: &files, skipped: &skipped, warnings: &warnings, batches: &batches)
        case .pocket4:
            scanPocket4(root: root, fm: fm, files: &files, skipped: &skipped, warnings: &warnings, batches: &batches)
        case .sony:
            scanSony(root: root, fm: fm, files: &files, skipped: &skipped, warnings: &warnings, batches: &batches)
        case .dji:
            scanDJIGeneral(root: root, fm: fm, files: &files, skipped: &skipped, warnings: &warnings, batches: &batches)
        case .canon:
            scanCanon(root: root, fm: fm, files: &files, skipped: &skipped, warnings: &warnings, batches: &batches)
        case .fujifilm:
            scanFujifilm(root: root, fm: fm, files: &files, skipped: &skipped, warnings: &warnings, batches: &batches)
        case .panasonic:
            scanPanasonic(root: root, fm: fm, files: &files, skipped: &skipped, warnings: &warnings, batches: &batches)
        case .unknown:
            break
        }

        files.sort { $0.relPath < $1.relPath }
        skipped.sort { $0.relPath < $1.relPath }
        batches.sort()

        let fingerprint = computeFingerprint(files: files)
        let detected = (device == .unknown)
            ? (raw: nil, token: nil)
            : ModelDetector.detectModel(root: root, vendor: vendor, usbHintModel: usbHintModel)

        let tempModelKey = "\(vendor.rawValue):\(detected.token?.isEmpty == false ? detected.token! : device.prefix)"
        let resolvedAlias = (device == .unknown)
            ? nil
            : aliasStore.resolveAlias(volumeUUID: volumeUUID, deviceModelKey: tempModelKey)?.alias

        let colorDetection: (profile: ColorSpaceProfile, reason: String) = (device == .unknown)
            ? (.rec709, "标准 Rec.709")
            : ColorSpaceProfile.detectCardVideoColorSpace(
                root: root,
                vendor: vendor,
                modelToken: detected.token,
                files: files
            )

        return ScanResult(
            device: device,
            vendor: vendor,
            detectedModelRaw: detected.raw,
            detectedModelToken: detected.token,
            customAlias: resolvedAlias,
            detectedVideoColorSpace: colorDetection.profile,
            detectedVideoColorReason: colorDetection.reason,
            rootPath: root.path,
            volumeUUID: volumeUUID,
            volumeName: volumeName,
            totalCapacityBytes: totalCapacity,
            files: files,
            skipped: skipped,
            warnings: warnings,
            batches: batches,
            fingerprint: fingerprint
        )
    }

    // MARK: - Sony (A6700 & Full Series)

    private static func scanA6700(
        root: URL,
        fm: FileManager,
        files: inout [SourceFile],
        skipped: inout [SkippedEntry],
        warnings: inout [String],
        batches: inout [String]
    ) {
        let dcimURL = root.appendingPathComponent("DCIM", isDirectory: true)
        if let dcimItems = try? fm.contentsOfDirectory(at: dcimURL, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey], options: []) {
            for item in dcimItems.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let name = item.lastPathComponent
                if DeviceIdentifier.isHiddenName(name) { continue }
                let vals = try? item.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
                if vals?.isDirectory == true {
                    if DeviceIdentifier.isA6700BatchDir(name) {
                        batches.append(name)
                        scanA6700BatchDir(batchURL: item, batchName: name, fm: fm, files: &files, skipped: &skipped)
                    } else {
                        skipped.append(SkippedEntry(relPath: "DCIM/\(name)", size: 0, reason: "非 A6700 批次目录"))
                    }
                } else {
                    let sz = Int64(vals?.fileSize ?? 0)
                    skipped.append(SkippedEntry(relPath: "DCIM/\(name)", size: sz, reason: "DCIM 根目录散落文件"))
                }
            }
        }
        scanSonyM4RootClips(root: root, fm: fm, files: &files, skipped: &skipped)
    }

    private static func scanSony(
        root: URL,
        fm: FileManager,
        files: inout [SourceFile],
        skipped: inout [SkippedEntry],
        warnings: inout [String],
        batches: inout [String]
    ) {
        let dcimURL = root.appendingPathComponent("DCIM", isDirectory: true)
        if let dcimItems = try? fm.contentsOfDirectory(at: dcimURL, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey], options: []) {
            for item in dcimItems.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let name = item.lastPathComponent
                if DeviceIdentifier.isHiddenName(name) { continue }
                let vals = try? item.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
                if vals?.isDirectory == true {
                    if DeviceIdentifier.isA6700BatchDir(name) {
                        batches.append(name)
                        scanA6700BatchDir(batchURL: item, batchName: name, fm: fm, files: &files, skipped: &skipped)
                    } else if DeviceIdentifier.isSonyMSDCFDir(name) {
                        batches.append(name)
                        scanGenericPhotoVideoDir(
                            dirURL: item,
                            relDir: "DCIM/\(name)",
                            rawExts: ["ARW"],
                            jpgExts: ["JPG", "JPEG", "HIF", "HEIF"],
                            videoExts: ["MP4", "MXF"],
                            sidecarExts: ["XML"],
                            videoCategory: .slog3,
                            fm: fm,
                            files: &files,
                            skipped: &skipped
                        )
                    } else {
                        skipped.append(SkippedEntry(relPath: "DCIM/\(name)", size: 0, reason: "非 Sony 媒体批次目录"))
                    }
                } else {
                    let sz = Int64(vals?.fileSize ?? 0)
                    skipped.append(SkippedEntry(relPath: "DCIM/\(name)", size: sz, reason: "DCIM 根目录散落文件"))
                }
            }
        }
        scanSonyM4RootClips(root: root, fm: fm, files: &files, skipped: &skipped)
    }

    private static func scanSonyM4RootClips(
        root: URL,
        fm: FileManager,
        files: inout [SourceFile],
        skipped: inout [SkippedEntry]
    ) {
        let clipURL = root.appendingPathComponent("PRIVATE/M4ROOT/CLIP", isDirectory: true)
        guard let clipItems = try? fm.contentsOfDirectory(at: clipURL, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey], options: []) else {
            return
        }
        var xmlByBase: [String: URL] = [:]
        var xmlEntries: [(url: URL, name: String, baseKey: String, size: Int64, mtime: Date)] = []

        for item in clipItems {
            let name = item.lastPathComponent
            if DeviceIdentifier.isHiddenName(name) { continue }
            let vals = try? item.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey])
            if vals?.isDirectory == true {
                skipped.append(SkippedEntry(relPath: "PRIVATE/M4ROOT/CLIP/\(name)", size: 0, reason: "CLIP 子目录未递归"))
                continue
            }
            let ext = (name as NSString).pathExtension.uppercased()
            let sz = Int64(vals?.fileSize ?? 0)
            let mtime = vals?.contentModificationDate ?? Date()

            if ext == "XML" {
                let base = (name as NSString).deletingPathExtension
                let key = base.uppercased().hasSuffix("M01") ? String(base.dropLast(3)).uppercased() : base.uppercased()
                xmlByBase[key] = item
                xmlEntries.append((item, name, key, sz, mtime))
            }
        }

        var mp4DatesByBase: [String: String] = [:]
        for item in clipItems.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let name = item.lastPathComponent
            if DeviceIdentifier.isHiddenName(name) { continue }
            let vals = try? item.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey])
            if vals?.isDirectory == true { continue }

            let ext = (name as NSString).pathExtension.uppercased()
            let sz = Int64(vals?.fileSize ?? 0)
            let mtime = vals?.contentModificationDate ?? Date()
            let relPath = "PRIVATE/M4ROOT/CLIP/\(name)"

            if ext == "MP4" || ext == "MXF" {
                let base = (name as NSString).deletingPathExtension.uppercased()
                let xmlURL = xmlByBase[base]
                let shootDate = DateResolver.resolveSonyClipDate(xmlURL: xmlURL, fallbackMtime: mtime)
                mp4DatesByBase[base] = shootDate
                files.append(SourceFile(
                    relPath: relPath,
                    fileName: name,
                    size: sz,
                    mtime: mtime,
                    category: .slog3,
                    shootDate: shootDate
                ))
            } else if ext != "XML" {
                skipped.append(SkippedEntry(relPath: relPath, size: sz, reason: "非媒体白名单扩展名"))
            }
        }

        for xml in xmlEntries.sorted(by: { $0.name < $1.name }) {
            let relPath = "PRIVATE/M4ROOT/CLIP/\(xml.name)"
            if let matchedDate = mp4DatesByBase[xml.baseKey] {
                files.append(SourceFile(
                    relPath: relPath,
                    fileName: xml.name,
                    size: xml.size,
                    mtime: xml.mtime,
                    category: .slog3,
                    shootDate: matchedDate,
                    isSidecar: true
                ))
            } else {
                skipped.append(SkippedEntry(relPath: relPath, size: xml.size, reason: "无对应视频的 XML 侧车文件"))
            }
        }
    }

    private static func scanA6700BatchDir(
        batchURL: URL,
        batchName: String,
        fm: FileManager,
        files: inout [SourceFile],
        skipped: inout [SkippedEntry]
    ) {
        guard let items = try? fm.contentsOfDirectory(at: batchURL, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey], options: []) else {
            return
        }

        struct RawItem {
            let name: String
            let relPath: String
            let size: Int64
            let mtime: Date
            let ext: String
        }

        var mediaItems: [RawItem] = []
        for item in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let name = item.lastPathComponent
            if DeviceIdentifier.isHiddenName(name) { continue }
            let vals = try? item.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey])
            let relPath = "DCIM/\(batchName)/\(name)"
            if vals?.isDirectory == true {
                skipped.append(SkippedEntry(relPath: relPath, size: 0, reason: "批次目录内深层子目录（未递归）"))
                continue
            }
            let sz = Int64(vals?.fileSize ?? 0)
            let mtime = vals?.contentModificationDate ?? Date()
            let ext = (name as NSString).pathExtension.uppercased()
            if ext == "ARW" || ext == "JPG" || ext == "JPEG" || ext == "MP4" {
                mediaItems.append(RawItem(name: name, relPath: relPath, size: sz, mtime: mtime, ext: ext))
            } else {
                skipped.append(SkippedEntry(relPath: relPath, size: sz, reason: "非白名单扩展名"))
            }
        }

        let earliestMtime = mediaItems.map(\.mtime).min()
        let shootDate = DateResolver.resolveA6700BatchDate(batchName: batchName, referenceMtime: earliestMtime)

        for item in mediaItems {
            let cat: MediaCategory
            switch item.ext {
            case "ARW": cat = .raw
            case "JPG", "JPEG": cat = .jpg
            case "MP4": cat = .slog3
            default: continue
            }
            files.append(SourceFile(
                relPath: item.relPath,
                fileName: item.name,
                size: item.size,
                mtime: item.mtime,
                category: cat,
                shootDate: shootDate
            ))
        }
    }

    // MARK: - DJI (Pocket 4 & Full Series)

    private static func scanPocket4(
        root: URL,
        fm: FileManager,
        files: inout [SourceFile],
        skipped: inout [SkippedEntry],
        warnings: inout [String],
        batches: inout [String]
    ) {
        scanDJIDirectories(root: root, includeMediaDirs: false, includePhotos: false, fm: fm, files: &files, skipped: &skipped, warnings: &warnings, batches: &batches)
    }

    private static func scanDJIGeneral(
        root: URL,
        fm: FileManager,
        files: inout [SourceFile],
        skipped: inout [SkippedEntry],
        warnings: inout [String],
        batches: inout [String]
    ) {
        scanDJIDirectories(root: root, includeMediaDirs: true, includePhotos: true, fm: fm, files: &files, skipped: &skipped, warnings: &warnings, batches: &batches)
    }

    private static func scanDJIDirectories(
        root: URL,
        includeMediaDirs: Bool,
        includePhotos: Bool,
        fm: FileManager,
        files: inout [SourceFile],
        skipped: inout [SkippedEntry],
        warnings: inout [String],
        batches: inout [String]
    ) {
        let searchParents: [(url: URL, prefix: String)] = [
            (root, ""),
            (root.appendingPathComponent("DCIM", isDirectory: true), "DCIM/")
        ]

        var seenDirs = Set<String>()
        for parent in searchParents {
            guard let items = try? fm.contentsOfDirectory(at: parent.url, includingPropertiesForKeys: [.isDirectoryKey], options: []) else {
                continue
            }
            for item in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let name = item.lastPathComponent
                if DeviceIdentifier.isHiddenName(name) { continue }
                let vals = try? item.resourceValues(forKeys: [.isDirectoryKey])
                guard vals?.isDirectory == true else { continue }
                let matched = DeviceIdentifier.isDJIDir(name) || (includeMediaDirs && DeviceIdentifier.isDJIMediaDir(name))
                guard matched else { continue }
                let relDir = "\(parent.prefix)\(name)"
                if seenDirs.contains(relDir) { continue }
                seenDirs.insert(relDir)
                batches.append(name)
                scanDJIDir(dirURL: item, relDir: relDir, includePhotos: includePhotos, fm: fm, files: &files, skipped: &skipped, warnings: &warnings)
            }
        }
    }

    private static func scanDJIDir(
        dirURL: URL,
        relDir: String,
        includePhotos: Bool,
        fm: FileManager,
        files: inout [SourceFile],
        skipped: inout [SkippedEntry],
        warnings: inout [String]
    ) {
        guard let items = try? fm.contentsOfDirectory(at: dirURL, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey], options: []) else {
            return
        }

        struct DJIEntry {
            let url: URL
            let name: String
            let relPath: String
            let size: Int64
            let mtime: Date
            let ext: String
            let baseUpper: String
        }

        var videos: [DJIEntry] = []
        var sidecars: [DJIEntry] = []
        var photos: [DJIEntry] = []

        for item in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let name = item.lastPathComponent
            if DeviceIdentifier.isHiddenName(name) { continue }
            let vals = try? item.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey])
            let relPath = "\(relDir)/\(name)"
            if vals?.isDirectory == true {
                skipped.append(SkippedEntry(relPath: relPath, size: 0, reason: "DJI 目录内子目录（未递归）"))
                continue
            }
            let sz = Int64(vals?.fileSize ?? 0)
            let mtime = vals?.contentModificationDate ?? Date()
            let ext = (name as NSString).pathExtension.uppercased()
            let baseUpper = ((name as NSString).deletingPathExtension).uppercased()
            let entry = DJIEntry(url: item, name: name, relPath: relPath, size: sz, mtime: mtime, ext: ext, baseUpper: baseUpper)

            if ext == "MP4" || (includePhotos && ext == "MOV") {
                videos.append(entry)
            } else if ext == "LRF" || (includePhotos && ext == "SRT") {
                sidecars.append(entry)
            } else if includePhotos && (ext == "DNG" || ext == "JPG" || ext == "JPEG") {
                photos.append(entry)
            } else {
                skipped.append(SkippedEntry(relPath: relPath, size: sz, reason: "非白名单扩展名"))
            }
        }

        var videoClassification: [String: (cat: MediaCategory, date: String)] = [:]

        for entry in videos {
            let shootDate = DateResolver.resolvePocket4Date(fileName: entry.name, fallbackMtime: entry.mtime)
            let cat: MediaCategory
            if entry.ext == "MP4" {
                do {
                    let probe = try MP4Probe.probe(url: entry.url)
                    let diff = abs(probe.durationSeconds - DITConfig.liveTargetDurationSeconds)
                    if probe.soundTracks == 1 && diff <= DITConfig.liveDurationToleranceSeconds {
                        cat = .livephoto
                    } else {
                        cat = .dlog
                    }
                } catch {
                    cat = .dlog
                    warnings.append("\(entry.relPath): MP4 解析失败(\(error.localizedDescription))，已按 dlog 处理")
                }
            } else {
                cat = .dlog
            }

            videoClassification[entry.baseUpper] = (cat, shootDate)
            files.append(SourceFile(
                relPath: entry.relPath,
                fileName: entry.name,
                size: entry.size,
                mtime: entry.mtime,
                category: cat,
                shootDate: shootDate,
                isLivePrimaryMP4: (cat == .livephoto),
                isSidecar: false
            ))
        }

        for entry in sidecars {
            if let matched = videoClassification[entry.baseUpper] {
                files.append(SourceFile(
                    relPath: entry.relPath,
                    fileName: entry.name,
                    size: entry.size,
                    mtime: entry.mtime,
                    category: matched.cat,
                    shootDate: matched.date,
                    isLivePrimaryMP4: false,
                    isSidecar: true
                ))
            } else {
                let fallbackDate = DateResolver.resolvePocket4Date(fileName: entry.name, fallbackMtime: entry.mtime)
                files.append(SourceFile(
                    relPath: entry.relPath,
                    fileName: entry.name,
                    size: entry.size,
                    mtime: entry.mtime,
                    category: .dlog,
                    shootDate: fallbackDate,
                    isLivePrimaryMP4: false,
                    isSidecar: true
                ))
            }
        }

        for entry in photos {
            let cat: MediaCategory = (entry.ext == "DNG") ? .raw : .jpg
            let shootDate = DateResolver.extractDJIFilenameDate(entry.name)
                ?? DateResolver.resolveMediaDate(url: entry.url, fallbackMtime: entry.mtime)
            files.append(SourceFile(
                relPath: entry.relPath,
                fileName: entry.name,
                size: entry.size,
                mtime: entry.mtime,
                category: cat,
                shootDate: shootDate
            ))
        }
    }

    // MARK: - Canon / Fujifilm / Panasonic

    private static func scanCanon(
        root: URL,
        fm: FileManager,
        files: inout [SourceFile],
        skipped: inout [SkippedEntry],
        warnings: inout [String],
        batches: inout [String]
    ) {
        let dcimURL = root.appendingPathComponent("DCIM", isDirectory: true)
        if let dcimItems = try? fm.contentsOfDirectory(at: dcimURL, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey], options: []) {
            for item in dcimItems.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let name = item.lastPathComponent
                if DeviceIdentifier.isHiddenName(name) { continue }
                let vals = try? item.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
                if vals?.isDirectory == true, DeviceIdentifier.isCanonDir(name) {
                    batches.append(name)
                    scanGenericPhotoVideoDir(
                        dirURL: item,
                        relDir: "DCIM/\(name)",
                        rawExts: ["CR3", "CR2", "CRM"],
                        jpgExts: ["JPG", "JPEG", "HIF", "HEIF"],
                        videoExts: ["MP4", "MOV", "MXF"],
                        sidecarExts: ["THM", "XML", "CPF", "CIF"],
                        videoCategory: .clog,
                        fm: fm,
                        files: &files,
                        skipped: &skipped
                    )
                }
            }
        }

        let contentsURL = root.appendingPathComponent("CONTENTS", isDirectory: true)
        if let clipDirs = try? fm.contentsOfDirectory(at: contentsURL, includingPropertiesForKeys: [.isDirectoryKey], options: []) {
            for item in clipDirs.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let name = item.lastPathComponent
                if DeviceIdentifier.isHiddenName(name) { continue }
                let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                if isDir && DeviceIdentifier.isCanonClipsDir(name) {
                    batches.append(name)
                    scanGenericPhotoVideoDir(
                        dirURL: item,
                        relDir: "CONTENTS/\(name)",
                        rawExts: ["CRM"],
                        jpgExts: ["JPG"],
                        videoExts: ["MXF", "MP4"],
                        sidecarExts: ["XML", "CPF", "CIF", "THM"],
                        videoCategory: .clog,
                        fm: fm,
                        files: &files,
                        skipped: &skipped
                    )
                }
            }
        }
    }

    private static func scanFujifilm(
        root: URL,
        fm: FileManager,
        files: inout [SourceFile],
        skipped: inout [SkippedEntry],
        warnings: inout [String],
        batches: inout [String]
    ) {
        let dcimURL = root.appendingPathComponent("DCIM", isDirectory: true)
        guard let dcimItems = try? fm.contentsOfDirectory(at: dcimURL, includingPropertiesForKeys: [.isDirectoryKey], options: []) else {
            return
        }
        for item in dcimItems.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let name = item.lastPathComponent
            if DeviceIdentifier.isHiddenName(name) { continue }
            let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            if isDir && DeviceIdentifier.isFujiDir(name) {
                batches.append(name)
                scanGenericPhotoVideoDir(
                    dirURL: item,
                    relDir: "DCIM/\(name)",
                    rawExts: ["RAF"],
                    jpgExts: ["JPG", "JPEG", "HIF", "HEIF"],
                    videoExts: ["MOV", "MP4"],
                    sidecarExts: ["XML"],
                    videoCategory: .flog,
                    fm: fm,
                    files: &files,
                    skipped: &skipped
                )
            }
        }
    }

    private static func scanPanasonic(
        root: URL,
        fm: FileManager,
        files: inout [SourceFile],
        skipped: inout [SkippedEntry],
        warnings: inout [String],
        batches: inout [String]
    ) {
        let dcimURL = root.appendingPathComponent("DCIM", isDirectory: true)
        if let dcimItems = try? fm.contentsOfDirectory(at: dcimURL, includingPropertiesForKeys: [.isDirectoryKey], options: []) {
            for item in dcimItems.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let name = item.lastPathComponent
                if DeviceIdentifier.isHiddenName(name) { continue }
                let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                if isDir && DeviceIdentifier.isPanaDir(name) {
                    batches.append(name)
                    scanGenericPhotoVideoDir(
                        dirURL: item,
                        relDir: "DCIM/\(name)",
                        rawExts: ["RW2"],
                        jpgExts: ["JPG", "JPEG"],
                        videoExts: ["MOV", "MP4"],
                        sidecarExts: ["XML", "MDT"],
                        videoCategory: .vlog,
                        fm: fm,
                        files: &files,
                        skipped: &skipped
                    )
                }
            }
        }
    }

    private static func scanGenericPhotoVideoDir(
        dirURL: URL,
        relDir: String,
        rawExts: Set<String>,
        jpgExts: Set<String>,
        videoExts: Set<String>,
        sidecarExts: Set<String>,
        videoCategory: MediaCategory,
        fm: FileManager,
        files: inout [SourceFile],
        skipped: inout [SkippedEntry]
    ) {
        guard let items = try? fm.contentsOfDirectory(at: dirURL, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey], options: []) else {
            return
        }

        struct Entry {
            let url: URL
            let name: String
            let relPath: String
            let size: Int64
            let mtime: Date
            let ext: String
            let baseUpper: String
        }

        var primaries: [Entry] = []
        var sidecars: [Entry] = []

        for item in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let name = item.lastPathComponent
            if DeviceIdentifier.isHiddenName(name) { continue }
            let vals = try? item.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey])
            let relPath = "\(relDir)/\(name)"
            if vals?.isDirectory == true {
                skipped.append(SkippedEntry(relPath: relPath, size: 0, reason: "批次目录内深层子目录（未递归）"))
                continue
            }
            let sz = Int64(vals?.fileSize ?? 0)
            let mtime = vals?.contentModificationDate ?? Date()
            let ext = (name as NSString).pathExtension.uppercased()
            let baseUpper = ((name as NSString).deletingPathExtension).uppercased()
            let e = Entry(url: item, name: name, relPath: relPath, size: sz, mtime: mtime, ext: ext, baseUpper: baseUpper)

            if rawExts.contains(ext) || jpgExts.contains(ext) || videoExts.contains(ext) {
                primaries.append(e)
            } else if sidecarExts.contains(ext) {
                sidecars.append(e)
            } else {
                skipped.append(SkippedEntry(relPath: relPath, size: sz, reason: "非白名单扩展名"))
            }
        }

        var primaryClassification: [String: (cat: MediaCategory, date: String)] = [:]
        for e in primaries {
            let cat: MediaCategory
            if rawExts.contains(e.ext) {
                cat = .raw
            } else if jpgExts.contains(e.ext) {
                cat = .jpg
            } else {
                cat = videoCategory
            }
            let shootDate = DateResolver.resolveMediaDate(url: e.url, fallbackMtime: e.mtime)
            primaryClassification[e.baseUpper] = (cat, shootDate)
            files.append(SourceFile(
                relPath: e.relPath,
                fileName: e.name,
                size: e.size,
                mtime: e.mtime,
                category: cat,
                shootDate: shootDate
            ))
        }

        for s in sidecars {
            let baseKey = s.baseUpper.hasSuffix("M01") ? String(s.baseUpper.dropLast(3)) : s.baseUpper
            if let matched = primaryClassification[s.baseUpper] ?? primaryClassification[baseKey] {
                files.append(SourceFile(
                    relPath: s.relPath,
                    fileName: s.name,
                    size: s.size,
                    mtime: s.mtime,
                    category: matched.cat,
                    shootDate: matched.date,
                    isSidecar: true
                ))
            } else {
                skipped.append(SkippedEntry(relPath: s.relPath, size: s.size, reason: "无对应主文件的侧车文件"))
            }
        }
    }

    public static func computeFingerprint(files: [SourceFile]) -> String {
        var hasher = SHA256()
        for f in files.sorted(by: { $0.relPath < $1.relPath }) {
            let line = "\(f.relPath)|\(f.size)\n"
            hasher.update(data: Data(line.utf8))
        }
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
