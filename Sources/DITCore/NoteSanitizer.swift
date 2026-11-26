import Foundation

public enum NoteSanitizer {
    /// Strips `/ : * ? " < > |`, trims leading/trailing spaces and dots, and truncates to 20 characters.
    public static func sanitize(_ raw: String) -> String {
        let filtered = raw.filter { !DITConfig.noteForbiddenChars.contains($0) && !$0.isNewline }
        let trimSet = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "."))
        let trimmed = filtered.trimmingCharacters(in: trimSet)
        if trimmed.count > DITConfig.noteMaxLength {
            return String(trimmed.prefix(DITConfig.noteMaxLength))
        }
        return trimmed
    }

    public static func isValid(_ raw: String) -> Bool {
        !sanitize(raw).isEmpty
    }
}
