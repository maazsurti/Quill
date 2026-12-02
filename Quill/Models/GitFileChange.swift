import Foundation

public struct GitFileChange: Identifiable, Hashable, Sendable {
    public enum Status: Hashable, Sendable {
        case modified
        case added
        case deleted
        case renamed
        case untracked
        case conflicted
    }

    public let path: String
    public let oldPath: String?
    public let status: Status

    public var id: String { path }

    public init(path: String, oldPath: String? = nil, status: Status) {
        self.path = path
        self.oldPath = oldPath
        self.status = status
    }
}
