import Foundation

public enum Planner {
    private struct GroupKey: Hashable {
        let shootDate: String
        let category: MediaCategory
    }

    public static func buildPlans(
        scan: ScanResult,
        sanitizedNote: String,
        destRoot: URL,
        reservedNames: inout Set<String>,
        devicePrefixOverride: String? = nil
    ) -> [FolderPlan] {
        var grouped: [GroupKey: [SourceFile]] = [:]
        for file in scan.files {
            let key = GroupKey(shootDate: file.shootDate, category: file.category)
            grouped[key, default: []].append(file)
        }

        let sortedKeys = grouped.keys.sorted { lhs, rhs in
            if lhs.shootDate != rhs.shootDate { return lhs.shootDate < rhs.shootDate }
            return lhs.category.token < rhs.category.token
        }

        let prefix = devicePrefixOverride ?? scan.effectivePrefix
        let fm = FileManager.default
        var plans: [FolderPlan] = []

        for key in sortedKeys {
            guard let files = grouped[key], !files.isEmpty else { continue }
            let baseName = "\(prefix)-\(key.shootDate)-\(key.category.token)-\(sanitizedNote)"
            let finalName = resolveUniqueFolderName(
                baseName: baseName,
                destRoot: destRoot,
                reservedNames: &reservedNames,
                fm: fm
            )
            let plannedFiles = files.sorted(by: { $0.relPath < $1.relPath }).map {
                PlannedFile(source: $0, destRelPath: $0.fileName)
            }
            plans.append(FolderPlan(
                device: scan.device,
                shootDate: key.shootDate,
                category: key.category,
                baseName: baseName,
                finalName: finalName,
                files: plannedFiles
            ))
        }

        return plans
    }

    public static func resolveUniqueFolderName(
        baseName: String,
        destRoot: URL,
        reservedNames: inout Set<String>,
        fm: FileManager = .default
    ) -> String {
        func isTaken(_ candidate: String) -> Bool {
            if reservedNames.contains(candidate) { return true }
            let finalPath = destRoot.appendingPathComponent(candidate, isDirectory: true).path
            let partialPath = destRoot.appendingPathComponent("\(candidate).partial", isDirectory: true).path
            return fm.fileExists(atPath: finalPath) || fm.fileExists(atPath: partialPath)
        }

        var chosen = baseName
        if isTaken(chosen) {
            var index = 2
            while true {
                let candidate = String(format: "%@-%02d", baseName, index)
                if !isTaken(candidate) {
                    chosen = candidate
                    break
                }
                index += 1
            }
        }
        reservedNames.insert(chosen)
        return chosen
    }
}
