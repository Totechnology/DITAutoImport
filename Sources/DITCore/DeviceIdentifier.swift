import Foundation

public enum DeviceIdentifier {
    private static let a6700BatchRegex = try! NSRegularExpression(pattern: #"^1\d{7}$"#)
    private static let sonyMSDCFRegex = try! NSRegularExpression(pattern: #"^\d{3}MSDCF$"#, options: .caseInsensitive)

    private static let djiDirRegex = try! NSRegularExpression(pattern: #"^DJI_\d{3}$"#, options: .caseInsensitive)
    private static let djiMediaDirRegex = try! NSRegularExpression(pattern: #"^\d{3}MEDIA$"#, options: .caseInsensitive)
    private static let djiPocketVideoRegex = try! NSRegularExpression(pattern: #"^DJI_\d{14}_\d{4}_D\.MP4$"#, options: .caseInsensitive)
    private static let djiFilePrefixRegex = try! NSRegularExpression(pattern: #"^DJI_.*\.(MP4|MOV|DNG|JPG|JPEG)$"#, options: .caseInsensitive)

    private static let canonDirRegex = try! NSRegularExpression(pattern: #"^\d{3}(CANON|EOS.*)$"#, options: .caseInsensitive)
    private static let canonClipsRegex = try! NSRegularExpression(pattern: #"^CLIPS\d{3}$"#, options: .caseInsensitive)
    private static let fujiDirRegex = try! NSRegularExpression(pattern: #"^\d{3}_FUJI$"#, options: .caseInsensitive)
    private static let panaDirRegex = try! NSRegularExpression(pattern: #"^\d{3}_PANA$"#, options: .caseInsensitive)

    public static func isHiddenName(_ name: String) -> Bool {
        name == ".DS_Store" || name.hasPrefix("._") || name.hasPrefix(".")
    }

    public static func isA6700BatchDir(_ name: String) -> Bool {
        matches(a6700BatchRegex, name)
    }

    public static func isSonyMSDCFDir(_ name: String) -> Bool {
        matches(sonyMSDCFRegex, name)
    }

    public static func isDJIDir(_ name: String) -> Bool {
        matches(djiDirRegex, name)
    }

    public static func isDJIMediaDir(_ name: String) -> Bool {
        matches(djiMediaDirRegex, name)
    }

    public static func isDJIVideoFile(_ name: String) -> Bool {
        matches(djiPocketVideoRegex, name)
    }

    public static func isDJIFile(_ name: String) -> Bool {
        matches(djiFilePrefixRegex, name)
    }

    public static func isCanonDir(_ name: String) -> Bool {
        matches(canonDirRegex, name)
    }

    public static func isCanonClipsDir(_ name: String) -> Bool {
        matches(canonClipsRegex, name)
    }

    public static func isFujiDir(_ name: String) -> Bool {
        matches(fujiDirRegex, name)
    }

    public static func isPanaDir(_ name: String) -> Bool {
        matches(panaDirRegex, name)
    }

    private static func matches(_ regex: NSRegularExpression, _ value: String) -> Bool {
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        return regex.firstMatch(in: value, range: range) != nil
    }

    /// Identifies camera vendor/device solely by directory listings without modifying source contents.
    public static func identify(root: URL) -> DeviceType {
        let fm = FileManager.default
        let dcimURL = root.appendingPathComponent("DCIM", isDirectory: true)
        let dcimSubdirs = listSubdirectories(in: dcimURL, fm: fm)

        // 1. Sony A6700 exact match: DCIM/<1XXXXXXX> containing .ARW / .JPG / .MP4
        for dir in dcimSubdirs where isA6700BatchDir(dir.lastPathComponent) {
            if dirContainsExtensions(dir, exts: ["ARW", "JPG", "JPEG", "MP4"], fm: fm) {
                return .a6700
            }
        }

        // 2. DJI Pocket 4 exact match: root/DJI_### or DCIM/DJI_### containing DJI_YYYYMMDDHHMMSS_NNNN_D.MP4
        let djiSearchBases = [root, dcimURL]
        for base in djiSearchBases {
            for dir in listSubdirectories(in: base, fm: fm) where isDJIDir(dir.lastPathComponent) {
                if let subItems = try? fm.contentsOfDirectory(atPath: dir.path) {
                    if subItems.contains(where: { !isHiddenName($0) && isDJIVideoFile($0) }) {
                        return .pocket4
                    }
                }
            }
        }

        // 3. DJI Full Series: DJI_###, 1XXMEDIA, PANORAMA, HYPERLAPSE with DJI_* or drone media
        for base in djiSearchBases {
            for dir in listSubdirectories(in: base, fm: fm) {
                let name = dir.lastPathComponent
                if isDJIDir(name) || isDJIMediaDir(name) {
                    if let subItems = try? fm.contentsOfDirectory(atPath: dir.path) {
                        if subItems.contains(where: { !isHiddenName($0) && (isDJIFile($0) || hasExt($0, in: ["MP4", "MOV", "DNG", "JPG", "JPEG"])) }) {
                            return .dji
                        }
                    }
                }
            }
        }
        if fm.fileExists(atPath: dcimURL.appendingPathComponent("PANORAMA").path) ||
           fm.fileExists(atPath: dcimURL.appendingPathComponent("HYPERLAPSE").path) {
            if let rootItems = try? fm.contentsOfDirectory(atPath: dcimURL.path),
               rootItems.contains(where: { isDJIDir($0) || isDJIMediaDir($0) }) {
                return .dji
            }
        }

        // 4. Sony general (alpha/FX/ZV series): DCIM/1XXMSDCF or PRIVATE/M4ROOT/CLIP or PRIVATE/SONY
        for dir in dcimSubdirs where isSonyMSDCFDir(dir.lastPathComponent) {
            if dirContainsExtensions(dir, exts: ["ARW", "JPG", "JPEG", "HIF", "HEIF", "MP4", "MXF"], fm: fm) {
                return .sony
            }
        }
        let sonyClipURL = root.appendingPathComponent("PRIVATE/M4ROOT/CLIP", isDirectory: true)
        if dirContainsExtensions(sonyClipURL, exts: ["MP4", "MXF"], fm: fm) ||
           fm.fileExists(atPath: root.appendingPathComponent("PRIVATE/SONY").path) {
            if !dcimSubdirs.isEmpty || dirContainsExtensions(sonyClipURL, exts: ["MP4", "MXF"], fm: fm) {
                return .sony
            }
        }

        // 5. Canon: DCIM/1XXCANON, DCIM/1XXEOS*, or CONTENTS/CLIPS###
        for dir in dcimSubdirs where isCanonDir(dir.lastPathComponent) {
            if dirContainsExtensions(dir, exts: ["CR3", "CR2", "CRM", "JPG", "JPEG", "HIF", "MP4", "MOV", "MXF"], fm: fm) {
                return .canon
            }
        }
        let canonContents = root.appendingPathComponent("CONTENTS", isDirectory: true)
        for dir in listSubdirectories(in: canonContents, fm: fm) where isCanonClipsDir(dir.lastPathComponent) {
            if dirContainsExtensions(dir, exts: ["MXF", "MP4", "CRM"], fm: fm) {
                return .canon
            }
        }

        // 6. Fujifilm: DCIM/1XX_FUJI
        for dir in dcimSubdirs where isFujiDir(dir.lastPathComponent) {
            if dirContainsExtensions(dir, exts: ["RAF", "JPG", "JPEG", "HIF", "MOV", "MP4"], fm: fm) {
                return .fujifilm
            }
        }

        // 7. Panasonic: DCIM/1XX_PANA or PRIVATE/PANA_GRP / PRIVATE/AVCHD
        for dir in dcimSubdirs where isPanaDir(dir.lastPathComponent) {
            if dirContainsExtensions(dir, exts: ["RW2", "JPG", "JPEG", "MOV", "MP4"], fm: fm) {
                return .panasonic
            }
        }
        if fm.fileExists(atPath: root.appendingPathComponent("PRIVATE/PANA_GRP").path) {
            return .panasonic
        }

        return .unknown
    }

    private static func listSubdirectories(in parent: URL, fm: FileManager) -> [URL] {
        guard let items = try? fm.contentsOfDirectory(at: parent, includingPropertiesForKeys: [.isDirectoryKey], options: []) else {
            return []
        }
        return items.filter { url in
            let name = url.lastPathComponent
            if isHiddenName(name) { return false }
            return (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private static func dirContainsExtensions(_ dir: URL, exts: Set<String>, fm: FileManager) -> Bool {
        guard let items = try? fm.contentsOfDirectory(atPath: dir.path) else { return false }
        return items.contains { !isHiddenName($0) && hasExt($0, in: exts) }
    }

    private static func hasExt(_ name: String, in exts: Set<String>) -> Bool {
        let ext = (name as NSString).pathExtension.uppercased()
        return exts.contains(ext)
    }
}
