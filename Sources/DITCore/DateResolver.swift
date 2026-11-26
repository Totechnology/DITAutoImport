import Foundation
import ImageIO
import AVFoundation

public enum DateResolver {
    private static let djiDateRegex = try! NSRegularExpression(pattern: #"^DJI_(\d{8})\d{6}_"#, options: .caseInsensitive)
    private static let xmlCreationDateRegex = try! NSRegularExpression(pattern: #"CreationDate\s+value="(\d{4})-(\d{2})-(\d{2})"#)

    /// Resolves A6700 8-digit batch folder name `1XXYMMDD`:
    /// Index 0..2: group `1XX`; index 3: year last digit `Y`; index 4..7: `MMDD`.
    public static func resolveA6700BatchDate(batchName: String, referenceMtime: Date?, now: Date = Date()) -> String {
        let fallbackDate = referenceMtime ?? now
        guard batchName.count == 8, batchName.allSatisfy({ $0.isNumber }) else {
            return formatYYYYMMDD(fallbackDate)
        }

        let chars = Array(batchName)
        guard let yDigit = Int(String(chars[3])) else {
            return formatYYYYMMDD(fallbackDate)
        }
        let mmdd = String(chars[4...7])
        let monthStr = String(chars[4...5])
        let dayStr = String(chars[6...7])
        guard let month = Int(monthStr), let day = Int(dayStr), (1...12).contains(month), (1...31).contains(day) else {
            return formatYYYYMMDD(fallbackDate)
        }

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone.current

        let nowYear = cal.component(.year, from: now)
        let refYear: Int
        if let mtime = referenceMtime {
            let mYear = cal.component(.year, from: mtime)
            refYear = mYear >= 2000 ? mYear : nowYear
        } else {
            refYear = nowYear
        }

        let baseDecade = (refYear / 10) * 10
        let candidates = [baseDecade - 10 + yDigit, baseDecade + yDigit, baseDecade + 10 + yDigit]
        let bestYear = candidates.min { lhs, rhs in
            let dl = abs(lhs - refYear)
            let dr = abs(rhs - refYear)
            if dl != dr { return dl < dr }
            return lhs < rhs
        } ?? refYear

        return String(format: "%04d%@", bestYear, mmdd)
    }

    /// Extracts YYYYMMDD only if the DJI filename contains an embedded 14-digit timestamp.
    public static func extractDJIFilenameDate(_ fileName: String) -> String? {
        let range = NSRange(fileName.startIndex..<fileName.endIndex, in: fileName)
        if let match = djiDateRegex.firstMatch(in: fileName, range: range),
           match.numberOfRanges >= 2,
           let r = Range(match.range(at: 1), in: fileName) {
            return String(fileName[r])
        }
        return nil
    }

    /// Resolves Pocket 4 / DJI date from filename `DJI_YYYYMMDDHHMMSS_NNNN_D.MP4` / `.LRF`.
    public static func resolvePocket4Date(fileName: String, fallbackMtime: Date?) -> String {
        if let extracted = extractDJIFilenameDate(fileName) {
            return extracted
        }
        return formatYYYYMMDD(fallbackMtime ?? Date())
    }

    /// Resolves Sony CLIP MP4 date from sidecar XML (`CreationDate value="YYYY-MM-DD..."`) or mtime.
    public static func resolveSonyClipDate(xmlURL: URL?, fallbackMtime: Date) -> String {
        if let xmlURL = xmlURL,
           let data = try? Data(contentsOf: xmlURL),
           let text = String(data: data, encoding: .utf8) {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            if let m = xmlCreationDateRegex.firstMatch(in: text, range: range),
               m.numberOfRanges >= 4,
               let rY = Range(m.range(at: 1), in: text),
               let rM = Range(m.range(at: 2), in: text),
               let rD = Range(m.range(at: 3), in: text) {
                return "\(text[rY])\(text[rM])\(text[rD])"
            }
        }
        return formatYYYYMMDD(fallbackMtime)
    }

    /// Resolves shooting date (yyyyMMdd) from EXIF DateTimeOriginal (for photos/RAW) or AVAsset creationDate (for videos), falling back to mtime.
    public static func resolveMediaDate(url: URL, fallbackMtime: Date) -> String {
        let ext = url.pathExtension.uppercased()
        if ["JPG", "JPEG", "HIF", "HEIF", "ARW", "CR3", "CR2", "RAF", "RW2", "DNG"].contains(ext) {
            if let src = CGImageSourceCreateWithURL(url as CFURL, nil),
               let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
               let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any],
               let dtOrig = exif[kCGImagePropertyExifDateTimeOriginal] as? String {
                if let parsed = parseExifDatePrefix(dtOrig) {
                    return parsed
                }
            }
        } else if ["MP4", "MOV"].contains(ext) {
            let asset = AVURLAsset(url: url)
            let sem = DispatchSemaphore(value: 0)
            var dateFound: Date?
            asset.loadValuesAsynchronously(forKeys: ["creationDate"]) {
                dateFound = asset.creationDate?.dateValue
                sem.signal()
            }
            _ = sem.wait(timeout: .now() + 1.5)
            if let d = dateFound {
                return formatYYYYMMDD(d)
            }
        }
        return formatYYYYMMDD(fallbackMtime)
    }

    private static func parseExifDatePrefix(_ exifStr: String) -> String? {
        // Expected "yyyy:MM:dd HH:mm:ss"
        let trimmed = exifStr.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 10 else { return nil }
        let datePart = String(trimmed.prefix(10)).replacingOccurrences(of: ":", with: "").replacingOccurrences(of: "-", with: "")
        guard datePart.count == 8, datePart.allSatisfy({ $0.isNumber }) else { return nil }
        return datePart
    }

    public static func formatYYYYMMDD(_ date: Date) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current
        f.dateFormat = "yyyyMMdd"
        return f.string(from: date)
    }
}
