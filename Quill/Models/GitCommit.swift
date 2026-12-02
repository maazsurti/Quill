import Foundation

public struct GitCommit: Identifiable, Hashable, Sendable {
    public let id: String
    public let shortHash: String
    public let author: String
    public let date: Date
    public let subject: String

    public init(id: String, shortHash: String, author: String, date: Date, subject: String) {
        self.id = id
        self.shortHash = shortHash
        self.author = author
        self.date = date
        self.subject = subject
    }
}
