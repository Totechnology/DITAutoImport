import Foundation

public final class RunLog {
    public let logURL: URL
    public let rollbackURL: URL
    public let errorReportURL: URL
    private let timestampTag: String
    private let jobPrefix: String
    private let logsDir: URL
    private var lines: [String] = []
    private var copiedDestinations: [String] = []
    private var committedFolders: [String] = []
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

        try? FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)

        let suffix = "\(timestampTag)-\(jobPrefix)"
        self.logURL = Self.uniqueURL(dir: logsDir, prefix: "run-\(suffix)", ext: "log")
        self.rollbackURL = Self.uniqueURL(dir: logsDir, prefix: "rollback-\(suffix)", ext: "sh")
        self.errorReportURL = Self.uniqueURL(dir: logsDir, prefix: "error-report-\(suffix)", ext: "txt")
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
            let ts = ISO8601DateFormatter().string(from: Date())
            let line = "[\(ts)] \(message)"
            lines.append(line)
            flush()
        }
    }

    public func logCopy(srcPath: String, dstPath: String, bytes: Int64, md5: String) {
        queue.sync {
            let ts = ISO8601DateFormatter().string(from: Date())
            let line = "[\(ts)] COPY \(srcPath) → \(dstPath) + \(bytes) bytes (md5=\(md5))"
            lines.append(line)
            copiedDestinations.append(dstPath)
            flush()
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
            时间: \(ISO8601DateFormatter().string(from: Date()))
            摘要: \(title)
            详情:
            \(detail)

            最近日志 (\(logURL.path)):
            \(lines.suffix(50).joined(separator: "\n"))
            """
            try? content.write(to: errorReportURL, atomically: true, encoding: .utf8)
        }
    }

    private func flush() {
        let text = lines.joined(separator: "\n") + "\n"
        try? text.write(to: logURL, atomically: true, encoding: .utf8)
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
