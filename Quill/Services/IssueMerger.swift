import Foundation

enum IssueMerger {
    static func merge(live: [Diagnostic], bundle: [Diagnostic]) -> [Diagnostic] {
        guard bundle.isEmpty == false else {
            return live
        }
        return bundle.map { bundled in
            guard let match = live.first(where: { isSame($0, as: bundled) }) else {
                return bundled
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
                target: bundled.target ?? match.target
            )
        }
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