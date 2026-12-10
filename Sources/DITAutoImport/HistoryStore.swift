import Foundation
import DITCore

struct TaskHistoryEntry: Codable, Identifiable, Equatable {
    let id: UUID
    let jobId: String?
    let timestamp: Date
    let deviceName: String
    let note: String
    let resultText: String
    let status: JobStatus

    init(
        id: UUID = UUID(),
        jobId: String? = nil,
        timestamp: Date,
        deviceName: String,
        note: String,
        resultText: String,
        status: JobStatus
    ) {
        self.id = id
        self.jobId = jobId
        self.timestamp = timestamp
        self.deviceName = deviceName
        self.note = note
        self.resultText = resultText
        self.status = status
    }
}

final class HistoryStore {
    static let shared = HistoryStore()
    private let legacyFileURL: URL
    private let lock = NSLock()
    private var entries: [TaskHistoryEntry] = []

    private init() {
        self.legacyFileURL = JournalStore.defaultAppSupportDir().appendingPathComponent("history.json")
        // Completed history is intentionally session-only so finished tasks disappear after quitting the app,
        // while interrupted/resumable jobs remain persisted via JournalStore.
        try? FileManager.default.removeItem(at: legacyFileURL)
    }

    func append(_ entry: TaskHistoryEntry) {
        lock.lock()
        defer { lock.unlock() }
        entries.insert(entry, at: 0)
        if entries.count > 10 {
            entries = Array(entries.prefix(10))
        }
    }

    func remove(id: UUID) {
        lock.lock()
        defer { lock.unlock() }
        entries.removeAll { $0.id == id }
    }

    func clearAll() {
        lock.lock()
        defer { lock.unlock() }
        entries.removeAll()
    }

    func recent() -> [TaskHistoryEntry] {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }
}

enum DestinationBookmarkStore {
    private static let lastPathKey = "DITAutoImport.lastDestPath"
    private static let bookmarkKey = "DITAutoImport.lastDestBookmark"

    static var defaultDesktopURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
    }

    static func lastSelectedURL() -> URL? {
        if let data = UserDefaults.standard.data(forKey: bookmarkKey) {
            var stale = false
            if let url = try? URL(
                resolvingBookmarkData: data,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            ) {
                if stale {
                    saveSelection(url)
                }
                return url
            }
        }
        if let path = UserDefaults.standard.string(forKey: lastPathKey), !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return nil
    }

    static func saveSelection(_ url: URL) {
        UserDefaults.standard.set(url.path, forKey: lastPathKey)
        if let data = try? url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) {
            UserDefaults.standard.set(data, forKey: bookmarkKey)
        }
    }
}
