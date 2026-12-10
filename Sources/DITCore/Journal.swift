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

/// Lightweight O(1) incremental WAL line (~110 bytes) appended per completed file instead of rewriting megabytes of JSON.
public struct JournalRecordDelta: Codable, Sendable {
    public let relPath: String
    public let md5Src: String?
    public let md5Dst: String?
    public let status: FileCopyStatus

    public init(relPath: String, md5Src: String?, md5Dst: String?, status: FileCopyStatus) {
        self.relPath = relPath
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
    public var extraDestRoots: [String]?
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
        extraDestRoots: [String]? = nil,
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
        self.extraDestRoots = extraDestRoots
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

    public static func deltasURL(jobId: String, baseSupportDir: URL = defaultAppSupportDir()) -> URL {
        jobsDir(baseSupportDir: baseSupportDir)
            .appendingPathComponent(jobId, isDirectory: true)
            .appendingPathComponent("journal.deltas.jsonl")
    }

    public static func save(_ journal: JobJournal, baseSupportDir: URL = defaultAppSupportDir()) throws {
        var copy = journal
        copy.updatedAt = Date()
        let url = journalURL(jobId: copy.jobId, baseSupportDir: baseSupportDir)
        let deltaURL = deltasURL(jobId: copy.jobId, baseSupportDir: baseSupportDir)
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        // Compact JSON encoding (3-4x faster than prettyPrinted + sortedKeys for thousands of records)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(copy)
        try data.write(to: url, options: .atomic)
        // Snapshot now supersedes any prior WAL delta lines
        try? FileManager.default.removeItem(at: deltaURL)
    }

    public static func load(from url: URL) throws -> JobJournal {
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var journal = try decoder.decode(JobJournal.self, from: data)

        // Replay any uncheckpointed incremental WAL delta lines from sibling journal.deltas.jsonl
        let siblingDeltaURL = url.deletingLastPathComponent().appendingPathComponent("journal.deltas.jsonl")
        if FileManager.default.fileExists(atPath: siblingDeltaURL.path),
           let deltaText = try? String(contentsOf: siblingDeltaURL, encoding: .utf8) {
            let lineDecoder = JSONDecoder()
            var replayedAny = false
            for rawLine in deltaText.split(whereSeparator: \.isNewline) {
                if let lineData = rawLine.data(using: .utf8),
                   let delta = try? lineDecoder.decode(JournalRecordDelta.self, from: lineData),
                   var existing = journal.fileRecords[delta.relPath] {
                    existing.md5Src = delta.md5Src
                    existing.md5Dst = delta.md5Dst
                    existing.status = delta.status
                    journal.fileRecords[delta.relPath] = existing
                    replayedAny = true
                }
            }
            if replayedAny {
                journal.updatedAt = Date()
            }
        }
        return journal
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
        let fm = FileManager.default
        guard let subdirs = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: []) else {
            return []
        }

        var results: [JobJournal] = []
        for sub in subdirs {
            let jURL = sub.appendingPathComponent("journal.json")
            guard fm.fileExists(atPath: jURL.path),
                  let j = try? load(from: jURL) else { continue }
            if j.status == .interrupted || j.status == .copying || j.status == .verifying {
                results.append(j)
            }
        }
        return results.sorted { $0.updatedAt > $1.updatedAt }
    }

    /// Permanently deletes a job journal (and optionally any uncommitted `.partial` staging directories on destination drives)
    /// so that re-inserting the card will never trigger auto-resume for this job. Never touches the source card.
    public static func deleteInterruptedJob(
        jobId: String,
        removeStagingFolders: Bool = true,
        baseSupportDir: URL = defaultAppSupportDir()
    ) {
        let fm = FileManager.default
        let jURL = journalURL(jobId: jobId, baseSupportDir: baseSupportDir)
        if removeStagingFolders, fm.fileExists(atPath: jURL.path), let journal = try? load(from: jURL) {
            var roots = [journal.destRoot]
            if let extras = journal.extraDestRoots {
                roots.append(contentsOf: extras)
            }
            for rootPath in Set(roots) where !rootPath.isEmpty {
                let rootURL = URL(fileURLWithPath: rootPath, isDirectory: true)
                for plan in journal.folderPlans where plan.partialName.hasSuffix(".partial") {
                    let partialURL = rootURL.appendingPathComponent(plan.partialName, isDirectory: true)
                    if fm.fileExists(atPath: partialURL.path) {
                        try? fm.removeItem(at: partialURL)
                    }
                }
            }
        }
        let jobDir = jobsDir(baseSupportDir: baseSupportDir).appendingPathComponent(jobId, isDirectory: true)
        if fm.fileExists(atPath: jobDir.path) {
            try? fm.removeItem(at: jobDir)
        }
    }

    public static func deleteAllInterruptedJobs(
        removeStagingFolders: Bool = true,
        baseSupportDir: URL = defaultAppSupportDir()
    ) {
        for job in listInterruptedJobs(baseSupportDir: baseSupportDir) {
            deleteInterruptedJob(
                jobId: job.jobId,
                removeStagingFolders: removeStagingFolders,
                baseSupportDir: baseSupportDir
            )
        }
    }
}

/// High-throughput append-only WAL writer used during large file copy loops.
public final class IncrementalJournalWriter {
    private let jobId: String
    private let baseSupportDir: URL
    private let deltaURL: URL
    private var fileHandle: FileHandle?
    private let encoder = JSONEncoder()
    private var pendingDeltas = 0
    private var lastCheckpoint = Date()
    private let checkpointIntervalCount: Int
    private let checkpointIntervalSeconds: TimeInterval

    public init(
        jobId: String,
        baseSupportDir: URL,
        checkpointIntervalCount: Int = 120,
        checkpointIntervalSeconds: TimeInterval = 2.0
    ) {
        self.jobId = jobId
        self.baseSupportDir = baseSupportDir
        self.deltaURL = JournalStore.deltasURL(jobId: jobId, baseSupportDir: baseSupportDir)
        self.checkpointIntervalCount = checkpointIntervalCount
        self.checkpointIntervalSeconds = checkpointIntervalSeconds
    }

    deinit {
        try? fileHandle?.close()
    }

    public func appendDelta(_ delta: JournalRecordDelta, currentJournal: JobJournal) {
        if let lineData = try? encoder.encode(delta) {
            ensureHandle()
            var buf = lineData
            buf.append(0x0A) // '\n'
            try? fileHandle?.write(contentsOf: buf)
            pendingDeltas += 1
        }

        let now = Date()
        if pendingDeltas >= checkpointIntervalCount || now.timeIntervalSince(lastCheckpoint) >= checkpointIntervalSeconds {
            flushSnapshot(currentJournal)
        }
    }

    public func flushSnapshot(_ currentJournal: JobJournal) {
        closeHandle()
        try? JournalStore.save(currentJournal, baseSupportDir: baseSupportDir)
        pendingDeltas = 0
        lastCheckpoint = Date()
    }

    public func closeHandle() {
        try? fileHandle?.close()
        fileHandle = nil
    }

    private func ensureHandle() {
        guard fileHandle == nil else { return }
        let fm = FileManager.default
        let dir = deltaURL.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        if !fm.fileExists(atPath: deltaURL.path) {
            _ = fm.createFile(atPath: deltaURL.path, contents: nil)
        }
        fileHandle = try? FileHandle(forWritingTo: deltaURL)
        _ = try? fileHandle?.seekToEnd()
    }
}
