import Foundation

public enum DiagnosticParser {
    public static func parse(_ line: String) -> Diagnostic? {
        let text = line.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }

        if let located = parseLocated(text) { return located }
        return parseBare(text)
    }

    private static func severity(_ token: Substring) -> Diagnostic.Severity? {
        switch token.trimmingCharacters(in: .whitespaces).lowercased() {
        case "error", "fatal error": .error
        case "warning": .warning
        case "note": .note
        default: nil
        }
    }

    private static func parseLocated(_ text: String) -> Diagnostic? {
        let parts = text.split(separator: ":", maxSplits: 5, omittingEmptySubsequences: false)
        guard parts.count >= 3 else { return nil }

        let path = String(parts[0]).trimmingCharacters(in: .whitespaces)
        guard !path.isEmpty else { return nil }

        if parts.count >= 4,
           let lineNumber = Int(parts[1].trimmingCharacters(in: .whitespaces)),
           let columnNumber = Int(parts[2].trimmingCharacters(in: .whitespaces)),
           let found = severity(parts[3]) {
            let message = parts.count >= 5
                ? parts[4...].joined(separator: ":").trimmingCharacters(in: .whitespaces)
                : ""
            return Diagnostic(
                fileURL: fileURL(from: path),
                line: lineNumber,
                column: columnNumber,
                severity: found,
                message: message
            )
        }

        if let found = severity(parts[1]) {
            let message = parts.count >= 3
                ? parts[2...].joined(separator: ":").trimmingCharacters(in: .whitespaces)
                : ""
            return Diagnostic(
                fileURL: fileURL(from: path),
                line: nil,
                column: nil,
                severity: found,
                message: message
            )
        }

        return nil
    }

    private static func parseBare(_ text: String) -> Diagnostic? {
        let parts = text.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, let found = severity(parts[0]) else { return nil }
        let message = parts[1].trimmingCharacters(in: .whitespaces)
        guard !message.isEmpty else { return nil }
        return Diagnostic(fileURL: nil, line: nil, column: nil, severity: found, message: message)
    }

    private static func fileURL(from path: String) -> URL {
        path.hasPrefix("/")
            ? URL(fileURLWithPath: path)
            : URL(fileURLWithPath: path, relativeTo: URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
                .standardizedFileURL
    }
}
