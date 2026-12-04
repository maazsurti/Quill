import Foundation

public struct XcodeContainer: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case project
        case workspace
        case swiftPackage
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

    public var rootURL: URL {
        switch kind {
        case .swiftPackage: url
        case .project, .workspace: url.deletingLastPathComponent()
        }
    }

    public var workingDirectory: URL? {
        switch kind {
        case .swiftPackage: url
        case .project, .workspace: nil
        }
    }

    public var xcodebuildArguments: [String] {
        switch kind {
        case .project:
            ["-project", url.path]
        case .workspace:
            ["-workspace", url.path]
        case .swiftPackage:
            []
        }
    }
}
