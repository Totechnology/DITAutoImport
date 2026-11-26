import Foundation
import ImageIO
import AVFoundation

public enum ModelDetector {
    private static let sonyXMLModelRegex = try! NSRegularExpression(pattern: #"modelName="([^"]+)""#)

    private static let djiKnownMarkers: [(pattern: String, token: String)] = [
        ("OsmoPocket4", "Pocket4"),
        ("Osmo Pocket 4", "Pocket4"),
        ("OsmoPocket3", "Pocket3"),
        ("Osmo Pocket 3", "Pocket3"),
        ("OsmoAction5", "Action5Pro"),
        ("Osmo Action 5", "Action5Pro"),
        ("OsmoAction4", "Action4"),
        ("Osmo Action 4", "Action4"),
        ("Mavic 3 Pro", "Mavic3Pro"),
        ("Mavic 3", "Mavic3"),
        ("Mini 4 Pro", "Mini4Pro"),
        ("Mini 3 Pro", "Mini3Pro"),
        ("Air 3", "Air3"),
        ("Avata 2", "Avata2"),
        ("Inspire 3", "Inspire3")
    ]

    /// Read-only model detection via USB hardware handshake hint, Sony XML, EXIF/ImageIO, or MP4 metadata.
    public static func detectModel(
        root: URL,
        vendor: CameraVendor,
        usbHintModel: String? = nil
    ) -> (raw: String?, token: String?) {
        if let usbRaw = usbHintModel?.trimmingCharacters(in: .whitespacesAndNewlines),
           !usbRaw.isEmpty,
           let token = normalizeModelToken(vendor: vendor, raw: usbRaw) {
            return (usbRaw, token)
        }

        let fm = FileManager.default
        var rawFound: String?

        switch vendor {
        case .sony:
            rawFound = readSonyXMLModel(root: root, fm: fm)
                ?? readImageEXIFModel(in: root.appendingPathComponent("DCIM"), exts: ["JPG", "JPEG", "ARW", "HIF"], fm: fm)
                ?? readVideoMetadataModel(in: root.appendingPathComponent("DCIM"), fm: fm)

        case .canon:
            rawFound = readImageEXIFModel(in: root.appendingPathComponent("DCIM"), exts: ["JPG", "JPEG", "CR3", "CR2", "HIF"], fm: fm)
                ?? readVideoMetadataModel(in: root.appendingPathComponent("DCIM"), fm: fm)
                ?? readVideoMetadataModel(in: root.appendingPathComponent("CONTENTS"), fm: fm)

        case .fujifilm:
            rawFound = readImageEXIFModel(in: root.appendingPathComponent("DCIM"), exts: ["JPG", "JPEG", "RAF", "HIF"], fm: fm)
                ?? readVideoMetadataModel(in: root.appendingPathComponent("DCIM"), fm: fm)

        case .panasonic:
            rawFound = readImageEXIFModel(in: root.appendingPathComponent("DCIM"), exts: ["JPG", "JPEG", "RW2"], fm: fm)
                ?? readVideoMetadataModel(in: root.appendingPathComponent("DCIM"), fm: fm)

        case .dji:
            rawFound = readImageEXIFModel(in: root.appendingPathComponent("DCIM"), exts: ["DNG", "JPG", "JPEG"], fm: fm)
                ?? readImageEXIFModel(in: root, exts: ["DNG", "JPG", "JPEG"], fm: fm)
                ?? readDJIVideoModel(root: root, fm: fm)

        case .unknown:
            rawFound = nil
        }

        guard let raw = rawFound?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return (nil, nil)
        }
        return (raw, normalizeModelToken(vendor: vendor, raw: raw))
    }

    public static func normalizeModelToken(vendor: CameraVendor, raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let upper = trimmed.uppercased()

        let exactTable: [(contains: String, token: String)] = [
            // Sony
            ("ILCE-6700", "A6700"),
            ("ILCE-7M4", "A7M4"),
            ("ILCE-7RM5", "A7R5"),
            ("ILCE-7SM3", "A7S3"),
            ("ILCE-7CM2", "A7C2"),
            ("ILCE-7CR", "A7CR"),
            ("ILCE-9M3", "A9M3"),
            ("ILCE-1", "A1"),
            ("ILME-FX30", "FX30"),
            ("ILME-FX3", "FX3"),
            ("ILME-FX6", "FX6"),
            ("ZV-E10M2", "ZVE10II"),
            ("ZV-E1", "ZVE1"),
            // Canon
            ("EOS R5 MARK II", "EOSR5II"),
            ("EOS R5 C", "EOSR5C"),
            ("EOS R5", "EOSR5"),
            ("EOS R6M2", "EOSR6II"),
            ("EOS R6 MARK II", "EOSR6II"),
            ("EOS R6", "EOSR6"),
            ("EOS R7", "EOSR7"),
            ("EOS R8", "EOSR8"),
            ("EOS R3", "EOSR3"),
            ("EOS C70", "C70"),
            ("EOS C80", "C80"),
            // Fujifilm
            ("GFX100 II", "GFX100II"),
            ("GFX100S II", "GFX100SII"),
            ("X-H2S", "XH2S"),
            ("X-H2", "XH2"),
            ("X-T5", "XT5"),
            ("X-T4", "XT4"),
            ("X-S20", "XS20"),
            ("X100VI", "X100VI"),
            ("X-M5", "XM5"),
            // Panasonic
            ("DC-GH7", "GH7"),
            ("DC-GH6", "GH6"),
            ("DC-GH5M2", "GH5II"),
            ("DC-S5M2X", "S5IIX"),
            ("DC-S5M2", "S5II"),
            ("DC-S9", "S9"),
            ("DC-G9M2", "G9II"),
            // DJI
            ("OSMOPOCKET4", "Pocket4"),
            ("OSMO POCKET 4", "Pocket4"),
            ("OSMOPOCKET3", "Pocket3"),
            ("OSMO POCKET 3", "Pocket3"),
            ("OSMOACTION5", "Action5Pro"),
            ("OSMO ACTION 5", "Action5Pro"),
            ("OSMOACTION4", "Action4"),
            ("OSMO ACTION 4", "Action4"),
            ("MAVIC 3 PRO", "Mavic3Pro"),
            ("MAVIC 3", "Mavic3"),
            ("MINI 4 PRO", "Mini4Pro"),
            ("MINI 3 PRO", "Mini3Pro"),
            ("AIR 3", "Air3"),
            ("AVATA 2", "Avata2"),
            ("INSPIRE 3", "Inspire3")
        ]

        for entry in exactTable where upper.contains(entry.contains) {
            return entry.token
        }

        // Generic fallback: strip common brand prefix + spaces + dashes
        var stripped = trimmed
        for brand in ["SONY ", "CANON ", "FUJIFILM ", "PANASONIC ", "DJI ", "LUMIX "] {
            if stripped.uppercased().hasPrefix(brand) {
                stripped = String(stripped.dropFirst(brand.count))
            }
        }
        let compact = stripped.replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "-", with: "")
        let sanitized = NoteSanitizer.sanitize(compact)
        return sanitized.isEmpty ? nil : sanitized
    }

    private static func readSonyXMLModel(root: URL, fm: FileManager) -> String? {
        let clipDir = root.appendingPathComponent("PRIVATE/M4ROOT/CLIP", isDirectory: true)
        guard let items = try? fm.contentsOfDirectory(at: clipDir, includingPropertiesForKeys: nil, options: []) else {
            return nil
        }
        for url in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let name = url.lastPathComponent
            if DeviceIdentifier.isHiddenName(name) { continue }
            guard (name as NSString).pathExtension.uppercased() == "XML" else { continue }
            if let data = try? Data(contentsOf: url),
               let text = String(data: data, encoding: .utf8) {
                let range = NSRange(text.startIndex..<text.endIndex, in: text)
                if let m = sonyXMLModelRegex.firstMatch(in: text, range: range),
                   m.numberOfRanges >= 2,
                   let r = Range(m.range(at: 1), in: text) {
                    let val = String(text[r]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !val.isEmpty { return val }
                }
            }
        }
        return nil
    }

    private static func readImageEXIFModel(in baseDir: URL, exts: Set<String>, fm: FileManager) -> String? {
        guard let files = sampleFiles(in: baseDir, exts: exts, limit: 4, fm: fm) else { return nil }
        for url in files {
            if let src = CGImageSourceCreateWithURL(url as CFURL, nil),
               let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
               let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any],
               let model = tiff[kCGImagePropertyTIFFModel] as? String,
               !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return model
            }
        }
        return nil
    }

    private static func readVideoMetadataModel(in baseDir: URL, fm: FileManager) -> String? {
        guard let files = sampleFiles(in: baseDir, exts: ["MP4", "MOV"], limit: 3, fm: fm) else { return nil }
        for url in files {
            let asset = AVURLAsset(url: url)
            let sem = DispatchSemaphore(value: 0)
            var found: String?
            asset.loadValuesAsynchronously(forKeys: ["metadata", "commonMetadata"]) {
                let all = asset.commonMetadata + asset.metadata
                for item in all {
                    if item.commonKey == .commonKeyModel || item.identifier == .quickTimeMetadataModel {
                        if let s = item.stringValue, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            found = s
                            break
                        }
                    }
                }
                sem.signal()
            }
            _ = sem.wait(timeout: .now() + 2.0)
            if let f = found { return f }
        }
        return nil
    }

    private static func readDJIVideoModel(root: URL, fm: FileManager) -> String? {
        if let metaModel = readVideoMetadataModel(in: root.appendingPathComponent("DCIM"), fm: fm)
            ?? readVideoMetadataModel(in: root, fm: fm) {
            return metaModel
        }
        // Fallback: inspect up to 256 KB of first MP4/MOV header/tail for DJI model strings
        let candidates = (sampleFiles(in: root.appendingPathComponent("DCIM"), exts: ["MP4", "MOV"], limit: 2, fm: fm) ?? [])
            + (sampleFiles(in: root, exts: ["MP4", "MOV"], limit: 2, fm: fm) ?? [])
        for url in candidates {
            guard let fh = try? FileHandle(forReadingFrom: url) else { continue }
            defer { try? fh.close() }
            let head = (try? fh.read(upToCount: 262_144)) ?? Data()
            if let found = scanDataForDJIMarker(head) { return found }
            if let fileSize = try? fh.seekToEnd(), fileSize > 262_144 {
                try? fh.seek(toOffset: fileSize - 262_144)
                let tail = (try? fh.read(upToCount: 262_144)) ?? Data()
                if let found = scanDataForDJIMarker(tail) { return found }
            }
        }
        return nil
    }

    private static func scanDataForDJIMarker(_ data: Data) -> String? {
        guard !data.isEmpty else { return nil }
        for marker in djiKnownMarkers {
            if let needle = marker.pattern.data(using: .utf8), data.range(of: needle) != nil {
                return marker.pattern
            }
        }
        return nil
    }

    private static func sampleFiles(in dir: URL, exts: Set<String>, limit: Int, fm: FileManager) -> [URL]? {
        guard fm.fileExists(atPath: dir.path),
              let subdirs = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: []) else {
            return nil
        }
        var results: [URL] = []
        // Depth 1 subdirectories first (e.g. DCIM/100CANON, DCIM/DJI_001)
        for item in subdirs.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let name = item.lastPathComponent
            if DeviceIdentifier.isHiddenName(name) { continue }
            let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            if isDir {
                if let children = try? fm.contentsOfDirectory(at: item, includingPropertiesForKeys: [.isDirectoryKey], options: []) {
                    for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                        let cn = child.lastPathComponent
                        if DeviceIdentifier.isHiddenName(cn) { continue }
                        let cDir = (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                        if !cDir && exts.contains((cn as NSString).pathExtension.uppercased()) {
                            results.append(child)
                            if results.count >= limit { return results }
                        }
                    }
                }
            } else if exts.contains((name as NSString).pathExtension.uppercased()) {
                results.append(item)
                if results.count >= limit { return results }
            }
        }
        return results.isEmpty ? nil : results
    }
}
