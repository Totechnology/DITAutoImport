import Foundation

public enum JobStatus: String, Codable, Sendable {
    case pending
    case scanning
    case copying
    case verifying
    case generating
    case committing
    case done
    case failed
    case interrupted
}

public enum FileCopyStatus: String, Codable, Sendable {
    case pending
    case copied
    case verified
}

public struct FileCopyRecord: Codable, Sendable {
    public let relPath: String
    public let folderFinalName: String
    public let destRelPath: String
    public let size: Int64
    public var md5Src: String?
    public var md5Dst: String?
    public var status: FileCopyStatus

    public init(
        relPath: String,
        folderFinalName: String,
        destRelPath: String,
        size: Int64,
        md5Src: String? = nil,
        md5Dst: String? = nil,
        status: FileCopyStatus
    ) {
        self.relPath = relPath
        self.folderFinalName = folderFinalName
        self.destRelPath = destRelPath
        self.size = size
        self.md5Src = md5Src
        self.md5Dst = md5Dst
        self.status = status
    }
}

public struct JobJournal: Codable, Identifiable, Sendable {
    public var id: String { jobId }
    public let jobId: String
    public let createdAt: Date
    public var updatedAt: Date
    public let device: DeviceType
    public var deviceDisplayName: String?
    public var sourceRootPath: String?
    public let volumeUUID: String
    public let volumeName: String
    public let fingerprint: String
    public let note: String
    public let destRoot: String
    public var status: JobStatus
    public var errorMessage: String?
    public var folderPlans: [FolderPlan]
    public var fileRecords: [String: FileCopyRecord] // keyed by source relPath

    public var completedFileCount: Int {
        fileRecords.values.filter { $0.status != .pending }.count
    }

    public var totalFileCount: Int {
        fileRecords.count
    }

    public init(
        jobId: String,
        createdAt: Date,
        updatedAt: Date,
        device: DeviceType,
        deviceDisplayName: String? = nil,
        sourceRootPath: String? = nil,
        volumeUUID: String,
        volumeName: String,
        fingerprint: String,
        note: String,
        destRoot: String,
        status: JobStatus,
        errorMessage: String? = nil,
        folderPlans: [FolderPlan],
        fileRecords: [String: FileCopyRecord]
    ) {
        self.jobId = jobId
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.device = device
        self.deviceDisplayName = deviceDisplayName
        self.sourceRootPath = sourceRootPath
        self.volumeUUID = volumeUUID
        self.volumeName = volumeName
        self.fingerprint = fingerprint
        self.note = note
        self.destRoot = destRoot
        self.status = status
        self.errorMessage = errorMessage
        self.folderPlans = folderPlans
        self.fileRecords = fileRecords
    }
}

public enum JournalStore {
    public static func defaultAppSupportDir() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent(DITConfig.appSupportFolderName, isDirectory: true)
    }

    public static func jobsDir(baseSupportDir: URL = defaultAppSupportDir()) -> URL {
        baseSupportDir.appendingPathComponent("jobs", isDirectory: true)
    }

    public static func journalURL(jobId: String, baseSupportDir: URL = defaultAppSupportDir()) -> URL {
        jobsDir(baseSupportDir: baseSupportDir)
            .appendingPathComponent(jobId, isDirectory: true)
            .appendingPathComponent("journal.json")
    }

    public static func save(_ journal: JobJournal, baseSupportDir: URL = defaultAppSupportDir()) throws {
        var copy = journal
        copy.updatedAt = Date()
        let url = journalURL(jobId: copy.jobId, baseSupportDir: baseSupportDir)
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(copy)
        try data.write(to: url, options: .atomic)
    }

    public static func load(from url: URL) throws -> JobJournal {
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(JobJournal.self, from: data)
    }

    public static func findInterruptedJob(
        volumeUUID: String,
        fingerprint: String,
        baseSupportDir: URL = defaultAppSupportDir()
    ) -> JobJournal? {
        return listInterruptedJobs(baseSupportDir: baseSupportDir)
            .first { $0.volumeUUID == volumeUUID && $0.fingerprint == fingerprint }
    }

    public static func listInterruptedJobs(
        baseSupportDir: URL = defaultAppSupportDir()
    ) -> [JobJournal] {
        let dir = jobsDir(baseSupportDir: baseSupportDir)
        guard let subdirs = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: []) else {
            return []
        }

        var matches: [JobJournal] = []
        for sub in subdirs {
            let jURL = sub.appendingPathComponent("journal.json")
            guard let journal = try? load(from: jURL) else { continue }
            if journal.status == .interrupted {
                matches.append(journal)
            }
        }
        return matches.sorted(by: { $0.updatedAt > $1.updatedAt })
    }
}
