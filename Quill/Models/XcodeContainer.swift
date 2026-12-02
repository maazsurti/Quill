import Foundation

public struct XcodeContainer: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case project
        case workspace
    }

    public let kind: Kind
    public let url: URL

    public init(kind: Kind, url: URL) {
        self.kind = kind
        self.url = url
    }

    public var name: String {
        url.deletingPathExtension().lastPathComponent
    }

    public var xcodebuildArguments: [String] {
        switch kind {
        case .project:
            ["-project", url.path]
        case .workspace:
            ["-workspace", url.path]
        }
    }
}
