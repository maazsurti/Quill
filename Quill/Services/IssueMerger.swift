import Foundation

enum IssueMerger {
    static func merge(live: [Diagnostic], bundle: [Diagnostic]) -> [Diagnostic] {
        guard bundle.isEmpty == false else {
            return live
        }
        var parentIDs: [UUID: UUID] = [:]
        let merged = bundle.map { bundled -> Diagnostic in
            guard let match = live.first(where: { isSame($0, as: bundled) }) else {
                return bundled
            }
            parentIDs[match.id] = bundled.id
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
                parentID: diagnostic.parentID.flatMap { parentIDs[$0] },
                isFixIt: diagnostic.isFixIt,
                createdAt: diagnostic.createdAt
            )
        }
        return merged + notes
    }

    private static func isSame(_ live: Diagnostic, as bundled: Diagnostic) -> Bool {
        guard live.severity == bundled.severity else {
            return false
        }
        if let file = bundled.fileURL, let line = bundled.line {
            return live.fileURL == file && live.line == line
        }
        return live.message.caseInsensitiveCompare(bundled.message) == .orderedSame
    }
}