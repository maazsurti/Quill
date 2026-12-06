import Foundation

public struct GitRef: Identifiable, Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        case head
        case branch
        case remote
        case tag
    }

    public let name: String
    public let kind: Kind

    public var id: String { "\(kind.rawValue):\(name)" }

    public init(name: String, kind: Kind) {
        self.name = name
        self.kind = kind
    }
}

public struct GitCommit: Identifiable, Hashable, Sendable {
    public let id: String
    public let shortHash: String
    public let author: String
    public let date: Date
    public let subject: String
    public let parents: [String]
    public let refs: [GitRef]

    public var isMerge: Bool { parents.count > 1 }

    public init(
        id: String,
        shortHash: String,
        author: String,
        date: Date,
        subject: String,
        parents: [String],
        refs: [GitRef]
    ) {
        self.id = id
        self.shortHash = shortHash
        self.author = author
        self.date = date
        self.subject = subject
        self.parents = parents
        self.refs = refs
    }
}
