import Foundation

enum IssueMerger {
    static func merge(live: [Diagnostic], bundle: [Diagnostic]) -> [Diagnostic] {
        guard bundle.isEmpty == false else {
            return live
        }
        var parentIDs: [UUID: UUID] = [:]
        var matchedIDs: Set<UUID> = []
        let merged = bundle.map { bundled -> Diagnostic in
            let matches = live.filter { isSame($0, as: bundled) }
            guard let match = matches.first else {
                return bundled
            }
            for matched in matches {
                parentIDs[matched.id] = bundled.id
                matchedIDs.insert(matched.id)
            }
            return Diagnostic(
                id: bundled.id,
                fileURL: bundled.fileURL,
                line: bundled.line,
                column: bundled.column ?? match.column,
                endLine: bundled.endLine ?? match.endLine,
                endColumn: bundled.endColumn ?? match.endColumn,
                severity: bundled.severity,
                message: bundled.message,
                excerpt: match.excerpt,
                target: bundled.target ?? match.target,
                createdAt: match.createdAt
            )
        }
        let notes = live.compactMap { diagnostic -> Diagnostic? in
            guard diagnostic.severity == .note else { return nil }
            return Diagnostic(
                id: diagnostic.id,
                fileURL: diagnostic.fileURL,
                line: diagnostic.line,
                column: diagnostic.column,
                endLine: diagnostic.endLine,
                endColumn: diagnostic.endColumn,
                severity: diagnostic.severity,
                message: diagnostic.message,
                excerpt: diagnostic.excerpt,
                target: diagnostic.target,
                parentID: diagnostic.parentID.flatMap { parentIDs[$0] ?? $0 },
                isFixIt: diagnostic.isFixIt,
                createdAt: diagnostic.createdAt
            )
        }
        var seenUnmatched: Set<UUID> = []
        let unmatched = live.filter { diagnostic in
            guard diagnostic.severity != .note,
                  !matchedIDs.contains(diagnostic.id),
                  seenUnmatched.insert(diagnostic.id).inserted
            else { return false }
            return true
        }
        return merged + unmatched + notes
    }

    private static func isSame(_ live: Diagnostic, as bundled: Diagnostic) -> Bool {
        guard live.severity == bundled.severity,
              normalizedMessage(live.message) == normalizedMessage(bundled.message) else {
            return false
        }
        if let file = bundled.fileURL, let line = bundled.line,
           let liveFile = live.fileURL, let liveLine = live.line {
            return liveFile.standardizedFileURL == file.standardizedFileURL && liveLine == line
        }
        return true
    }

    static func normalizedMessage(_ message: String) -> String {
        message.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func deduplicated(_ input: [Diagnostic]) -> [Diagnostic] {
        func severityKey(_ severity: Diagnostic.Severity) -> String {
            switch severity {
            case .error: "error"
            case .warning: "warning"
            case .note: "note"
            }
        }
        func fileKey(_ diagnostic: Diagnostic) -> String {
            diagnostic.fileURL?.standardizedFileURL.path ?? ""
        }
        func issueKey(_ diagnostic: Diagnostic) -> String {
            [
                fileKey(diagnostic),
                String(diagnostic.line ?? -1),
                severityKey(diagnostic.severity),
                normalizedMessage(diagnostic.message),
            ].joined(separator: "|")
        }
        var childCounts: [UUID: Int] = [:]
        for diagnostic in input {
            if let parentID = diagnostic.parentID {
                childCounts[parentID, default: 0] += 1
            }
        }
        func richness(_ diagnostic: Diagnostic) -> Int {
            childCounts[diagnostic.id, default: 0] * 100
                + diagnostic.excerpt.count * 10
                + (diagnostic.isFixIt ? 1 : 0)
        }
        var winnerByKey: [String: Diagnostic] = [:]
        var replacement: [UUID: UUID] = [:]
        for diagnostic in input where diagnostic.severity != .note {
            let key = issueKey(diagnostic)
            guard let current = winnerByKey[key] else {
                winnerByKey[key] = diagnostic
                continue
            }
            if richness(diagnostic) > richness(current) {
                winnerByKey[key] = diagnostic
                replacement[current.id] = diagnostic.id
            } else {
                replacement[diagnostic.id] = current.id
            }
        }
        func resolvedParent(_ id: UUID?) -> UUID? {
            guard var current = id else { return nil }
            var seen: Set<UUID> = []
            while let next = replacement[current], seen.insert(current).inserted {
                current = next
            }
            return current
        }
        var result: [Diagnostic] = []
        var emittedIssues: Set<String> = []
        var emittedNotes: Set<String> = []
        for diagnostic in input {
            if diagnostic.severity != .note {
                let key = issueKey(diagnostic)
                guard emittedIssues.insert(key).inserted, let winner = winnerByKey[key] else { continue }
                result.append(winner)
            } else {
                let parentID = resolvedParent(diagnostic.parentID)
                let key: String
                if let parentID {
                    key = "p|\(parentID.uuidString)|\(normalizedMessage(diagnostic.message))"
                } else {
                    key = "o|\(fileKey(diagnostic))|\(diagnostic.line ?? -1)|\(normalizedMessage(diagnostic.message))"
                }
                guard emittedNotes.insert(key).inserted else { continue }
                result.append(Diagnostic(
                    id: diagnostic.id,
                    fileURL: diagnostic.fileURL,
                    line: diagnostic.line,
                    column: diagnostic.column,
                    endLine: diagnostic.endLine,
                    endColumn: diagnostic.endColumn,
                    severity: diagnostic.severity,
                    message: diagnostic.message,
                    excerpt: diagnostic.excerpt,
                    target: diagnostic.target,
                    parentID: parentID,
                    isFixIt: diagnostic.isFixIt,
                    createdAt: diagnostic.createdAt
                ))
            }
        }
        return result
    }
}