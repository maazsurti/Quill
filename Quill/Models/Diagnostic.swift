import Foundation

public struct Diagnostic: Identifiable, Hashable, Sendable {
    public enum Severity: Hashable, Sendable {
        case error
        case warning
        case note
    }

    public let id: UUID
    public let fileURL: URL?
    public let line: Int?
    public let column: Int?
    public let endLine: Int?
    public let endColumn: Int?
    public let severity: Severity
    public let message: String
    public var excerpt: [String]
    public let target: String?
    public let parentID: UUID?
    public let isFixIt: Bool
    public let createdAt: Date

    public var isReportable: Bool {
        severity != .note || fileURL != nil || parentID != nil
    }

    public init(
        id: UUID = UUID(),
        fileURL: URL? = nil,
        line: Int? = nil,
        column: Int? = nil,
        endLine: Int? = nil,
        endColumn: Int? = nil,
        severity: Severity,
        message: String,
        excerpt: [String] = [],
        target: String? = nil,
        parentID: UUID? = nil,
        isFixIt: Bool = false,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.fileURL = fileURL
        self.line = line
        self.column = column
        self.endLine = endLine
        self.endColumn = endColumn
        self.severity = severity
        self.message = message
        self.excerpt = excerpt
        self.target = target
        self.parentID = parentID
        self.isFixIt = isFixIt
        self.createdAt = createdAt
    }
}