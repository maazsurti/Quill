import Foundation

public struct LogLine: Identifiable, Sendable {
    public enum Source: Hashable, Sendable {
        case app
        case system
    }

    public enum Level: Hashable, Sendable {
        case `default`
        case info
        case debug
        case warning
        case error
        case fault
    }

    public let id: UUID
    public let text: String
    public let source: Source
    public let level: Level
    public let time: String?
    public let category: String?
    public let message: String?

    public init(id: UUID = UUID(), text: String, source: Source) {
        self.id = id
        self.text = text
        self.source = source
        let parsed = AppLogParser.parse(text)
        level = parsed.level
        time = parsed.time
        category = parsed.category
        message = parsed.message
    }
}
