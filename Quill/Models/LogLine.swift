import Foundation

public struct LogLine: Identifiable, Sendable {
    public enum Source: Hashable, Sendable {
        case build
        case app
        case system
    }

    public let id: UUID
    public let text: String
    public let source: Source

    public init(id: UUID = UUID(), text: String, source: Source) {
        self.id = id
        self.text = text
        self.source = source
    }
}
