import Foundation

public struct GitBlameHunk: Identifiable, Equatable, Sendable {
    public let id: String
    public let commitID: String
    public let shortHash: String
    public let author: String
    public let email: String
    public let summary: String
    public let date: Date
    public let startLine: Int
    public let lineCount: Int

    public var isUncommitted: Bool {
        !commitID.isEmpty && commitID.allSatisfy { $0 == "0" }
    }

    public init(
        commitID: String,
        shortHash: String,
        author: String,
        email: String,
        summary: String,
        date: Date,
        startLine: Int,
        lineCount: Int
    ) {
        self.id = "\(commitID)-\(startLine)"
        self.commitID = commitID
        self.shortHash = shortHash
        self.author = author
        self.email = email
        self.summary = summary
        self.date = date
        self.startLine = startLine
        self.lineCount = lineCount
    }

    public func contains(line: Int) -> Bool {
        line >= startLine && line < startLine + lineCount
    }
}
