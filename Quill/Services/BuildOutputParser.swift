import Foundation

public final class BuildOutputParser {
    public private(set) var issues: [Diagnostic] = []

    private var seenKeys: Set<String> = []
    private var currentIssueIndex: Int?
    private var contextLineCount = 0
    private var isSwallowingContext = false
    private var currentTarget: String?

    public init() {}

    public func consume(_ line: String) {
        if line.isEmpty {
            endContext()
            return
        }

        if parseDiagnostic(line) {
            return
        }

        if let target = Self.taskTarget(line) {
            endContext()
            currentTarget = target
            return
        }

        guard currentIssueIndex != nil || isSwallowingContext,
              contextLineCount < Constants.maximumExcerptLines else {
            return
        }
        contextLineCount += 1
        if isSwallowingContext == false, let index = currentIssueIndex {
            issues[index].excerpt.append(line)
        }
    }

    public static func severity(of line: String) -> Diagnostic.Severity? {
        match(in: line)?.severity
    }

    private func parseDiagnostic(_ line: String) -> Bool {
        guard let matched = Self.match(in: line) else {
            return false
        }
        let file = matched.file
        let resolvedURL = file.map(Self.fileURL)
        let message: String
        var target = currentTarget
        if let suffix = matched.message.firstMatch(of: Constants.targetSuffix) {
            target = String(suffix.1)
            message = String(matched.message[..<suffix.range.lowerBound])
        } else {
            message = matched.message
        }
        let trimmedMessage = message.trimmingCharacters(in: .whitespaces)

        let issue = Diagnostic(
            fileURL: resolvedURL,
            line: matched.line,
            column: matched.column,
            severity: matched.severity,
            message: trimmedMessage,
            target: target
        )
        contextLineCount = 0
        guard seenKeys.insert(Self.dedupeKey(issue)).inserted else {
            currentIssueIndex = nil
            isSwallowingContext = true
            return true
        }
        isSwallowingContext = false
        issues.append(issue)
        currentIssueIndex = issues.count - 1
        return true
    }

    private static func match(
        in rawLine: String
    ) -> (severity: Diagnostic.Severity, message: String, file: String?, line: Int?, column: Int?)? {
        let line = rawLine.trimmingCharacters(in: .whitespaces)
        guard line.contains("error") || line.contains("warning") || line.contains("note:")
            || line.hasPrefix(Constants.linkerPrefix) || line.hasPrefix(Constants.undefinedSymbols) else {
            return nil
        }

        if let match = line.wholeMatch(of: Constants.locatedDiagnostic) {
            let file = String(match.1)
            if file.hasPrefix("/") || file.hasPrefix("~") || file.contains(".") {
                let kind = String(match.4)
                guard kind != "note", kind != "remark" else {
                    return nil
                }
                return (
                    kind == "warning" ? .warning : .error,
                    String(match.5),
                    file,
                    Int(match.2),
                    match.3.flatMap { Int($0) }
                )
            }
        }

        if let match = line.wholeMatch(of: Constants.fileDiagnostic) {
            return (
                match.2 == "warning" ? .warning : .error,
                String(match.3),
                String(match.1),
                nil,
                nil
            )
        }

        if let match = line.wholeMatch(of: Constants.toolDiagnostic) {
            let kind = String(match.2)
            guard kind != "note" else {
                return nil
            }
            var message = String(match.3)
            if let tool = match.1.map(String.init), Constants.silentTools.contains(tool) == false {
                message = "\(tool): \(message)"
            }
            return (kind == "warning" ? .warning : .error, message, nil, nil, nil)
        }

        let isLinkerError = line.hasPrefix(Constants.linkerPrefix)
            && line.hasPrefix(Constants.linkerWarningPrefix) == false
        if isLinkerError || line.hasPrefix(Constants.undefinedSymbols) {
            return (.error, line, nil, nil, nil)
        }
        return nil
    }

    private static func taskTarget(_ line: String) -> String? {
        guard line.first != " ", line.first != "\t" else {
            return nil
        }
        return line.firstMatch(of: Constants.taskLine).map { String($0.2) }
    }

    private static func dedupeKey(_ issue: Diagnostic) -> String {
        [
            issue.severity == .error ? "error" : "warning",
            issue.fileURL?.path ?? "",
            "\(issue.line ?? 0)",
            "\(issue.column ?? 0)",
            issue.message.lowercased(),
        ].joined(separator: "|")
    }

    private static func fileURL(from path: String) -> URL {
        path.hasPrefix("/")
            ? URL(fileURLWithPath: path)
            : URL(fileURLWithPath: path, relativeTo: URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
                .standardizedFileURL
    }

    private func endContext() {
        currentIssueIndex = nil
        isSwallowingContext = false
        contextLineCount = 0
    }
}

private enum Constants {
    static let maximumExcerptLines = 20
    static let linkerPrefix = "ld: "
    static let linkerWarningPrefix = "ld: warning"
    static let undefinedSymbols = "Undefined symbols"
    static let silentTools: Set<String> = ["xcodebuild", "error", "warning"]
    nonisolated(unsafe) static let locatedDiagnostic = #/(.+?):(\d+):(?:(\d+):)? (fatal error|error|warning|note|remark): (.*)/#
    nonisolated(unsafe) static let fileDiagnostic = #/(/[^:]+): (?:fatal )?(error|warning): (.*)/#
    nonisolated(unsafe) static let toolDiagnostic = #/(?:([A-Za-z][\w.\-]*): )?(fatal error|error|warning|note): (.*)/#
    nonisolated(unsafe) static let targetSuffix = #/ \(in target '(.*)' from project '.*'\)$/#
    nonisolated(unsafe) static let taskLine = #/(\S.*?) \(in target '(.*)' from project '(.*)'\)/#
}