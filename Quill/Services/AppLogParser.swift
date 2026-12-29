import Foundation

enum AppLogParser {
    struct Parsed: Sendable {
        let level: LogLine.Level
        let time: String?
        let category: String?
        let tags: [String]
        let location: String?
        let message: String?
        let isNoise: Bool
    }

    nonisolated(unsafe) private static let osLogPattern = #/^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d{3,}) ([A-Za-z]{1,2})\s+.*?\[(\d+):([0-9a-fA-F]+)\] (?:\[([^\]]+)\] )?(.*)$/#
    nonisolated(unsafe) private static let objcNoisePattern = #/^objc\[(\d+)\]:\s*(.*)$/#
    nonisolated(unsafe) private static let leadingTagsPattern = #/^((?:\[[^\[\]]{1,40}\]){1,3})\s+(.+)$/#
    nonisolated(unsafe) private static let singleTagPattern = #/\[([^\[\]]+)\]/#
    nonisolated(unsafe) private static let trailingLocationPattern = #/^(.*?)\s+\(([^()\s]+\.(?:swift|m|mm|h|c|cpp|metal):\d+(?::\d+)?)\)$/#
    nonisolated(unsafe) private static let errorDomainPattern = #/k[A-Z][A-Za-z]*ErrorDomain\s+error\s+-?\d+/#

    static func parse(_ text: String) -> Parsed {
        if let parsed = parseOSLogLine(text) {
            return parsed
        }
        if let parsed = parseObjcNoiseLine(text) {
            return parsed
        }
        if let parsed = parseTaggedLine(text) {
            return parsed
        }
        let split = splitTrailingLocation(text)
        return Parsed(
            level: plainLevel(split.body),
            time: nil,
            category: nil,
            tags: [],
            location: split.location,
            message: split.location == nil ? nil : split.body,
            isNoise: false
        )
    }

    private static func parseOSLogLine(_ text: String) -> Parsed? {
        guard let match = text.wholeMatch(of: osLogPattern) else { return nil }
        let timestamp = String(match.output.1)
        let clock = timestamp.dropFirst("0000-00-00 ".count)
        let time = String(clock.prefix(12))
        let category = match.output.5.map(String.init) ?? ""
        let rawMessage = String(match.output.6)
        let split = splitTrailingLocation(rawMessage)
        let tags = category.isEmpty ? [] : [category]
        return Parsed(
            level: level(for: String(match.output.2)),
            time: time,
            category: category.isEmpty ? nil : category,
            tags: tags,
            location: split.location,
            message: split.body,
            isNoise: false
        )
    }

    private static func parseObjcNoiseLine(_ text: String) -> Parsed? {
        guard let match = text.wholeMatch(of: objcNoisePattern) else { return nil }
        let body = String(match.output.2)
        return Parsed(
            level: .default,
            time: nil,
            category: "objc",
            tags: ["objc"],
            location: nil,
            message: body,
            isNoise: true
        )
    }

    private static func parseTaggedLine(_ text: String) -> Parsed? {
        guard let match = text.wholeMatch(of: leadingTagsPattern) else { return nil }
        let tagBlock = String(match.output.1)
        let rawBody = String(match.output.2)
        let tags = tagBlock.matches(of: singleTagPattern).map { String($0.output.1) }
        guard !tags.isEmpty else { return nil }
        let split = splitTrailingLocation(rawBody)
        let detectedLevel = tagLevel(tags) ?? plainLevel(split.body)
        return Parsed(
            level: detectedLevel,
            time: nil,
            category: tags.first,
            tags: tags,
            location: split.location,
            message: split.body,
            isNoise: false
        )
    }

    private static func splitTrailingLocation(_ text: String) -> (body: String, location: String?) {
        guard let match = text.wholeMatch(of: trailingLocationPattern) else {
            return (text, nil)
        }
        let body = String(match.output.1)
        guard !body.isEmpty else {
            return (text, nil)
        }
        return (body, String(match.output.2))
    }

    private static func tagLevel(_ tags: [String]) -> LogLine.Level? {
        for tag in tags {
            switch tag.trimmingCharacters(in: .whitespaces).lowercased() {
            case "fault", "fatal", "critical":
                return .fault
            case "error", "err":
                return .error
            case "warn", "warning":
                return .warning
            case "debug", "dbg", "trace", "verbose":
                return .debug
            default:
                continue
            }
        }
        return nil
    }

    private static func level(for token: String) -> LogLine.Level {
        switch token {
        case "Db": .debug
        case "I": .info
        case "E": .error
        case "F": .fault
        default: .default
        }
    }

    private static func plainLevel(_ text: String) -> LogLine.Level {
        if text.hasPrefix("Fatal error:") || text.contains(": Fatal error:") {
            return .fault
        }
        if text.hasPrefix("Thread "), text.localizedCaseInsensitiveContains("crashed") {
            return .fault
        }
        if text.hasPrefix("error:") || text.contains(": error:") {
            return .error
        }
        if text.localizedCaseInsensitiveContains(" failed:") || text.contains(errorDomainPattern) {
            return .error
        }
        if text.hasPrefix("warning:") || text.contains(": warning:") {
            return .warning
        }
        return .default
    }
}
