import Foundation

public final class RunLog {
    public let logURL: URL
    public let rollbackURL: URL
    public let errorReportURL: URL
    private let timestampTag: String
    private let jobPrefix: String
    private let logsDir: URL
    private var recentLines: [String] = []
    private let maxRecentLines = 80
    private var copiedDestinations: [String] = []
    private var committedFolders: [String] = []
    private var fileHandle: FileHandle?
    private let isoFormatter: ISO8601DateFormatter = {
        let fmt = ISO8601DateFormatter()
        return fmt
    }()
    private let queue = DispatchQueue(label: "io.github.ditautoimport.RunLog")

    public static func defaultLogsDir() -> URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent("Library/Logs/\(DITConfig.logFolderName)", isDirectory: true)
    }

    public init(jobId: String, logsDir: URL = RunLog.defaultLogsDir()) {
        self.logsDir = logsDir
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current
        f.dateFormat = "yyyyMMdd-HHmmss"
        self.timestampTag = f.string(from: Date())
        self.jobPrefix = String(jobId.prefix(8))

        let fm = FileManager.default
        try? fm.createDirectory(at: logsDir, withIntermediateDirectories: true)

        let suffix = "\(timestampTag)-\(jobPrefix)"
        self.logURL = Self.uniqueURL(dir: logsDir, prefix: "run-\(suffix)", ext: "log")
        self.rollbackURL = Self.uniqueURL(dir: logsDir, prefix: "rollback-\(suffix)", ext: "sh")
        self.errorReportURL = Self.uniqueURL(dir: logsDir, prefix: "error-report-\(suffix)", ext: "txt")

        _ = fm.createFile(atPath: self.logURL.path, contents: nil)
        self.fileHandle = try? FileHandle(forWritingTo: self.logURL)
    }

    deinit {
        try? fileHandle?.close()
    }

    public func close() {
        queue.sync {
            try? fileHandle?.close()
            fileHandle = nil
        }
    }

    private static func uniqueURL(dir: URL, prefix: String, ext: String) -> URL {
        var candidate = dir.appendingPathComponent("\(prefix).\(ext)")
        var idx = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(prefix)-\(idx).\(ext)")
            idx += 1
        }
        return candidate
    }

    public func logEvent(_ message: String) {
        queue.sync {
            let ts = isoFormatter.string(from: Date())
            appendLineUnlocked("[\(ts)] \(message)")
        }
    }

    public func logCopy(srcPath: String, dstPath: String, bytes: Int64, md5: String) {
        queue.sync {
            let ts = isoFormatter.string(from: Date())
            copiedDestinations.append(dstPath)
            appendLineUnlocked("[\(ts)] COPY \(srcPath) → \(dstPath) + \(bytes) bytes (md5=\(md5))")
        }
    }

    /// Batch version for multi-destination copies to avoid multiple queue hops per file.
    public func logMultiCopy(srcPath: String, dstPaths: [String], bytes: Int64, hash: String) {
        queue.sync {
            let ts = isoFormatter.string(from: Date())
            var chunk = ""
            for dstPath in dstPaths {
                copiedDestinations.append(dstPath)
                let line = "[\(ts)] COPY \(srcPath) → \(dstPath) + \(bytes) bytes (md5=\(hash))"
                recordRecentUnlocked(line)
                chunk += line + "\n"
            }
            writeRawUnlocked(chunk)
        }
    }

    public func recordCommittedFolder(_ path: String) {
        queue.sync {
            committedFolders.append(path)
        }
    }

    public func writeRollbackScript() {
        queue.sync {
            var script = """
            #!/bin/bash
            # DITAutoImport 回滚脚本（默认仅演练，加 --apply 才将目标端产出移入废纸篓；绝不触碰源卡）
            set -euo pipefail
            APPLY=0
            if [[ "${1:-}" == "--apply" ]]; then
              APPLY=1
            fi

            move_to_trash() {
              local target="$1"
              if [[ ! -e "$target" ]]; then
                echo "[跳过] 不存在: $target"
                return
              fi
              if [[ "$APPLY" -eq 0 ]]; then
                echo "[DRY-RUN] 将移入废纸篓: $target"
              else
                osascript -e "tell application \\"Finder\\" to delete POSIX file \\"$target\\"" >/dev/null
                echo "[已移入废纸篓] $target"
              fi
            }

            """

            let targets = committedFolders.isEmpty ? copiedDestinations : committedFolders
            for path in targets {
                let escaped = path.replacingOccurrences(of: "\"", with: "\\\"")
                script += "move_to_trash \"\(escaped)\"\n"
            }

            if targets.isEmpty {
                script += "echo \"无可回滚的目标目录或文件\"\n"
            }

            try? script.write(to: rollbackURL, atomically: true, encoding: .utf8)
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: rollbackURL.path)
        }
    }

    public func writeErrorReport(title: String, detail: String) {
        queue.sync {
            let content = """
            DITAutoImport 错误报告
            时间: \(isoFormatter.string(from: Date()))
            摘要: \(title)
            详情:
            \(detail)

            最近日志 (\(logURL.path)):
            \(recentLines.suffix(50).joined(separator: "\n"))
            """
            try? content.write(to: errorReportURL, atomically: true, encoding: .utf8)
        }
    }

    private func recordRecentUnlocked(_ line: String) {
        recentLines.append(line)
        if recentLines.count > maxRecentLines * 2 {
            recentLines.removeFirst(recentLines.count - maxRecentLines)
        }
    }

    private func appendLineUnlocked(_ line: String) {
        recordRecentUnlocked(line)
        writeRawUnlocked(line + "\n")
    }

    private func writeRawUnlocked(_ text: String) {
        let data = Data(text.utf8)
        if fileHandle == nil {
            if !FileManager.default.fileExists(atPath: logURL.path) {
                _ = FileManager.default.createFile(atPath: logURL.path, contents: nil)
            }
            fileHandle = try? FileHandle(forWritingTo: logURL)
            _ = try? fileHandle?.seekToEnd()
        }
        try? fileHandle?.write(contentsOf: data)
    }

    /// Appends additional committed folders (such as `-709-` restoration outputs) to an existing log and rollback script.
    public static func appendExtraFoldersToLogAndRollback(
        logURL: URL,
        rollbackURL: URL,
        extraFolders: [URL]
    ) {
        guard !extraFolders.isEmpty else { return }
        let ts = ISO8601DateFormatter().string(from: Date())
        var logExtra = ""
        for folder in extraFolders {
            logExtra += "[\(ts)] REC709_COMMIT \(folder.path)\n"
        }
        if let fh = try? FileHandle(forWritingTo: logURL) {
            _ = try? fh.seekToEnd()
            try? fh.write(contentsOf: Data(logExtra.utf8))
            try? fh.close()
        }

        guard var script = try? String(contentsOf: rollbackURL, encoding: .utf8) else { return }
        script = script.replacingOccurrences(of: "echo \"无可回滚的目标目录或文件\"\n", with: "")
        for folder in extraFolders {
            let escaped = folder.path.replacingOccurrences(of: "\"", with: "\\\"")
            let line = "move_to_trash \"\(escaped)\"\n"
            if !script.contains(line) {
                script += line
            }
        }
        try? script.write(to: rollbackURL, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: rollbackURL.path)
    }
}
