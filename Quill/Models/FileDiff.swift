import Foundation

public struct DiffLine: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case context
        case addition
        case deletion
    }

    public let id: Int
    public let kind: Kind
    public let oldNumber: Int?
    public let newNumber: Int?
    public let text: String

    public init(id: Int, kind: Kind, oldNumber: Int?, newNumber: Int?, text: String) {
        self.id = id
        self.kind = kind
        self.oldNumber = oldNumber
        self.newNumber = newNumber
        self.text = text
    }
}

public struct DiffHunk: Identifiable, Hashable, Sendable {
    public let id: Int
    public let header: String
    public let lines: [DiffLine]

    public init(id: Int, header: String, lines: [DiffLine]) {
        self.id = id
        self.header = header
        self.lines = lines
    }
}

public struct FileDiff: Identifiable, Hashable, Sendable {
    public let oldPath: String?
    public let newPath: String?
    public let isBinary: Bool
    public let hunks: [DiffHunk]

    public var id: String { newPath ?? oldPath ?? "" }

    public init(oldPath: String?, newPath: String?, isBinary: Bool = false, hunks: [DiffHunk] = []) {
        self.oldPath = oldPath
        self.newPath = newPath
        self.isBinary = isBinary
        self.hunks = hunks
    }
}
