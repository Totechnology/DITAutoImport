import Foundation

public struct OffloadFileSummary: Codable, Hashable, Sendable {
    public let fileName: String
    public let relPath: String
    public let size: Int64
    public let hash: String
    public let verified: Bool
    public let retries: Int

    public init(
        fileName: String,
        relPath: String,
        size: Int64,
        hash: String,
        verified: Bool,
        retries: Int = 0
    ) {
        self.fileName = fileName
        self.relPath = relPath
        self.size = size
        self.hash = hash
        self.verified = verified
        self.retries = retries
    }
}

public struct OffloadReportRecord: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public let jobId: String
    public let createdAt: Date
    public let completedAt: Date
    public let durationSeconds: Double
    public let deviceName: String
    public let volumeName: String
    public let note: String
    public let status: JobStatus
    public let destinationPaths: [String]
    public let committedFolders: [String]
    public let totalFiles: Int
    public let verifiedFiles: Int
    public let totalBytes: Int64
    public let averageSpeedMBps: Double
    public let hashAlgorithm: HashAlgorithm
    public let retryCount: Int
    public let liveGeneratedCount: Int
    public let rec709ExportedCount: Int
    public let fileSummaries: [OffloadFileSummary]

    public init(
        id: UUID = UUID(),
        jobId: String,
        createdAt: Date,
        completedAt: Date = Date(),
        durationSeconds: Double,
        deviceName: String,
        volumeName: String,
        note: String,
        status: JobStatus,
        destinationPaths: [String],
        committedFolders: [String],
        totalFiles: Int,
        verifiedFiles: Int,
        totalBytes: Int64,
        averageSpeedMBps: Double,
        hashAlgorithm: HashAlgorithm = .md5,
        retryCount: Int = 0,
        liveGeneratedCount: Int = 0,
        rec709ExportedCount: Int = 0,
        fileSummaries: [OffloadFileSummary] = []
    ) {
        self.id = id
        self.jobId = jobId
        self.createdAt = createdAt
        self.completedAt = completedAt
        self.durationSeconds = durationSeconds
        self.deviceName = deviceName
        self.volumeName = volumeName
        self.note = note
        self.status = status
        self.destinationPaths = destinationPaths
        self.committedFolders = committedFolders
        self.totalFiles = totalFiles
        self.verifiedFiles = verifiedFiles
        self.totalBytes = totalBytes
        self.averageSpeedMBps = averageSpeedMBps
        self.hashAlgorithm = hashAlgorithm
        self.retryCount = retryCount
        self.liveGeneratedCount = liveGeneratedCount
        self.rec709ExportedCount = rec709ExportedCount
        self.fileSummaries = Array(fileSummaries.prefix(200))
    }

    public var isMultiDestination: Bool {
        destinationPaths.count >= 2
    }

    public var verificationPassed: Bool {
        status == .done && verifiedFiles == totalFiles
    }
}

public final class OffloadReportStore: @unchecked Sendable {
    public static let shared = OffloadReportStore()
    private let lock = NSLock()
    private let maxRecords = 500

    public init() {}

    public static func storeURL(baseSupportDir: URL = JournalStore.defaultAppSupportDir()) -> URL {
        baseSupportDir.appendingPathComponent("offload_reports.json")
    }

    public func append(_ record: OffloadReportRecord, baseSupportDir: URL = JournalStore.defaultAppSupportDir()) {
        lock.lock()
        defer { lock.unlock() }
        let url = Self.storeURL(baseSupportDir: baseSupportDir)
        var list = loadUnlocked(from: url)
        list.insert(record, at: 0)
        if list.count > maxRecords {
            list = Array(list.prefix(maxRecords))
        }
        try? saveUnlocked(list, to: url)
    }

    public func allRecords(baseSupportDir: URL = JournalStore.defaultAppSupportDir()) -> [OffloadReportRecord] {
        lock.lock()
        defer { lock.unlock() }
        return loadUnlocked(from: Self.storeURL(baseSupportDir: baseSupportDir))
    }

    public func filtered(
        from startDate: Date?,
        to endDate: Date?,
        query: String = "",
        baseSupportDir: URL = JournalStore.defaultAppSupportDir()
    ) -> [OffloadReportRecord] {
        let all = allRecords(baseSupportDir: baseSupportDir)
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return all.filter { rec in
            if let s = startDate, rec.completedAt < s { return false }
            if let e = endDate, rec.completedAt > e { return false }
            if !q.isEmpty {
                let hay = "\(rec.deviceName) \(rec.volumeName) \(rec.note) \(rec.jobId) \(rec.destinationPaths.joined(separator: " "))".lowercased()
                if !hay.contains(q) { return false }
            }
            return true
        }
    }

    public func recordsInWeek(
        containing date: Date = Date(),
        baseSupportDir: URL = JournalStore.defaultAppSupportDir()
    ) -> (start: Date, end: Date, records: [OffloadReportRecord]) {
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = 2 // Monday
        let startOfDay = cal.startOfDay(for: date)
        let weekday = cal.component(.weekday, from: startOfDay)
        let daysFromMonday = (weekday + 5) % 7
        let weekStart = cal.date(byAdding: .day, value: -daysFromMonday, to: startOfDay) ?? startOfDay
        let weekEnd = cal.date(byAdding: .second, value: 7 * 86400 - 1, to: weekStart) ?? date
        let matched = filtered(from: weekStart, to: weekEnd, query: "", baseSupportDir: baseSupportDir)
        return (weekStart, weekEnd, matched)
    }

    private func loadUnlocked(from url: URL) -> [OffloadReportRecord] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode([OffloadReportRecord].self, from: data)) ?? []
    }

    private func saveUnlocked(_ records: [OffloadReportRecord], to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted]
        enc.dateEncodingStrategy = .iso8601
        let data = try enc.encode(records)
        try data.write(to: url, options: .atomic)
    }
}
