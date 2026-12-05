import Foundation

public final class BuildOutputParser {
    public struct Step: Sendable, Equatable {
        public let target: String
        public let phase: String?
        public let isTask: Bool

        public init(target: String, phase: String?, isTask: Bool) {
            self.target = target
            self.phase = phase
            self.isTask = isTask
        }
    }

    public private(set) var issues: [Diagnostic] = []
    public private(set) var completedTaskCount = 0
    public private(set) var currentPhase: String?

    private var seenKeys: Set<String> = []
    private var currentIssueIndex: Int?
    private var lastIssueIndex: Int?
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

        if let step = Self.step(in: line) {
            endContext()
            currentTarget = step.target
            if step.isTask {
                completedTaskCount += 1
            }
            if let phase = step.phase {
                currentPhase = phase
            }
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
        let lowercasedMessage = trimmedMessage.lowercased()
        let fixItVerbs = ["add ", "insert ", "remove ", "replace ", "change ", "import ", "make ", "declare "]
        let isFixIt = line.localizedCaseInsensitiveContains("fix-it")
            || line.localizedCaseInsensitiveContains("fix it")
            || fixItVerbs.contains { lowercasedMessage.hasPrefix($0) }
        contextLineCount = 0

        if matched.severity == .note {
            guard let parentIndex = lastIssueIndex else {
                return true
            }
            let parent = issues[parentIndex]
            let note = Diagnostic(
                fileURL: resolvedURL ?? parent.fileURL,
                line: matched.line ?? parent.line,
                column: matched.column ?? parent.column,
                severity: .note,
                message: trimmedMessage,
                target: target ?? parent.target,
                parentID: parent.id,
                isFixIt: isFixIt
            )
            issues.append(note)
            return true
        }

        let issue = Diagnostic(
            fileURL: resolvedURL,
            line: matched.line,
            column: matched.column,
            severity: matched.severity,
            message: trimmedMessage,
            target: target,
            isFixIt: isFixIt
        )
        let key = Self.dedupeKey(issue)
        guard seenKeys.insert(key).inserted else {
            currentIssueIndex = issues.firstIndex(where: { Self.dedupeKey($0) == key })
            lastIssueIndex = currentIssueIndex
            isSwallowingContext = true
            return true
        }
        isSwallowingContext = false
        issues.append(issue)
        currentIssueIndex = issues.count - 1
        lastIssueIndex = currentIssueIndex
        return true
    }

    private static func match(
        in rawLine: String
    ) -> (severity: Diagnostic.Severity, message: String, file: String?, line: Int?, column: Int?)? {
        let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
        let line: String
        if trimmed.contains("note:"), let decorated = trimmed.firstMatch(of: Constants.decoratedDiagnostic) {
            line = String(decorated.1)
        } else {
            line = trimmed
        }
        guard line.contains("error") || line.contains("warning") || line.contains("note:")
            || line.hasPrefix(Constants.linkerPrefix) || line.hasPrefix(Constants.undefinedSymbols) else {
            return nil
        }

        if let match = line.wholeMatch(of: Constants.locatedDiagnostic) {
            let file = String(match.1)
            if isSourcePath(file) {
                let kind = String(match.4)
                let severity: Diagnostic.Severity = kind == "warning" ? .warning
                    : kind == "note" || kind == "remark" ? .note
                    : .error
                return (
                    severity,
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

        if let match = line.wholeMatch(of: Constants.symbolicNote) {
            return (.note, String(match.2), nil, nil, nil)
        }

        if let match = line.wholeMatch(of: Constants.toolDiagnostic) {
            let kind = String(match.2)
            var message = String(match.3)
            if let tool = match.1.map(String.init), Constants.silentTools.contains(tool) == false {
                message = "\(tool): \(message)"
            }
            let severity: Diagnostic.Severity = kind == "warning" ? .warning
                : kind == "note" ? .note
                : .error
            return (severity, message, nil, nil, nil)
        }

        let isLinkerError = line.hasPrefix(Constants.linkerPrefix)
            && line.hasPrefix(Constants.linkerWarningPrefix) == false
        if isLinkerError || line.hasPrefix(Constants.undefinedSymbols) {
            return (.error, line, nil, nil, nil)
        }
        return nil
    }

    public static func step(in line: String) -> Step? {
        guard line.first != " ", line.first != "\t" else {
            return nil
        }
        guard let match = line.firstMatch(of: Constants.taskLine) else {
            return nil
        }
        let description = String(match.1)
        let target = String(match.2)
        let phase = phase(for: description, target: target)
        return Step(target: target, phase: phase, isTask: phase != nil)
    }

    private static func phase(for description: String, target: String) -> String? {
        let parts = description.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard let verb = parts.first else {
            return nil
        }
        let file = parts.last.map { ($0 as NSString).lastPathComponent }
        switch verb {
        case "SwiftCompile", "CompileSwift", "CompileSwiftSources", "CompileC", "CompileMetalFile":
            guard let file else { return nil }
            return "Compiling \(file)"
        case "SwiftDriver", "SwiftDriverJobDiscovery", "SwiftDriverCompilation":
            return "Compiling"
        case "Ld":
            return "Linking \(target)"
        case "CodeSign":
            return "Signing \(target)"
        case "CpResource", "CopyPNGFile", "CopyStringsFile", "CopyPlistFile", "CopyHeader", "CopyPlist":
            guard let file else { return nil }
            return "Copying \(file)"
        case "CopySwiftLibs":
            return "Copying Swift libraries"
        case "ProcessInfoPlistFile":
            return "Processing Info.plist"
        case "CompileAssetCatalog", "CompileAssetCatalogVariant":
            return "Compiling asset catalog"
        case "CompileXIB":
            guard let file else { return nil }
            return "Compiling \(file)"
        case "CompileStoryboard":
            guard let file else { return nil }
            return "Compiling \(file)"
        case "ProcessProductPackaging", "ProcessProductPackagingDER":
            return "Processing entitlements"
        case "GenerateDSYMFile":
            return "Generating symbols"
        case "Touch", "MkDir", "CreateBuildDirectory", "RegisterExecutionPolicyException",
             "RegisterWithLaunchServices", "ExtractAppIntentsMetadata", "GenerateAssetSymbols",
             "WriteAuxiliaryFile", "PhaseScriptExecution":
            return nil
        default:
            return nil
        }
    }

    private static func isSourcePath(_ path: String) -> Bool {
        if path.hasPrefix("/") || path.hasPrefix("~") || path.contains("/") { return true }
        return ["swift", "m", "mm", "h", "c", "cpp", "hpp"]
            .contains((path as NSString).pathExtension.lowercased())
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
    nonisolated(unsafe) static let decoratedDiagnostic = #/^\|\s*[|`\x27]?- (.*)$/#
    nonisolated(unsafe) static let symbolicNote = #/(.+?):\d+(?::\d+)?: note: (.*)/#
    nonisolated(unsafe) static let targetSuffix = #/ \(in target '(.*)' from project '.*'\)$/#
    nonisolated(unsafe) static let taskLine = #/(\S.*?) \(in target '(.*)' from project '(.*)'\)/#
}