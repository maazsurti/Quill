import Foundation

enum AppLogParser {
    struct Parsed: Sendable {
        let level: LogLine.Level
        let time: String?
        let category: String?
        let message: String?
    }

    nonisolated(unsafe) private static let pattern = #/^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d{3,}) ([A-Za-z]{1,2})\s+.*?\[(\d+):([0-9a-fA-F]+)\] (?:\[([^\]]+)\] )?(.*)$/#

    static func parse(_ text: String) -> Parsed {
        if let parsed = parseLogLine(text) {
            return parsed
        }
        return Parsed(level: plainLevel(text), time: nil, category: nil, message: nil)
    }

    private static func parseLogLine(_ text: String) -> Parsed? {
        guard let match = text.wholeMatch(of: pattern) else { return nil }
        let timestamp = String(match.output.1)
        let clock = timestamp.dropFirst("0000-00-00 ".count)
        let time = String(clock.prefix(12))
        let category = match.output.5.map(String.init) ?? ""
        return Parsed(
            level: level(for: String(match.output.2)),
            time: time,
            category: category.isEmpty ? nil : category,
            message: String(match.output.6)
        )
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
        if text.hasPrefix("warning:") || text.contains(": warning:") {
            return .warning
        }
        return .default
    }
}
