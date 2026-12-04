import Foundation

public struct Destination: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case simulator
        case device
        case macOS
    }

    public enum Platform: String, Hashable, Sendable, CaseIterable {
        case macOS
        case iOS
        case watchOS
        case tvOS
        case visionOS

        public init?(name: String) {
            switch name {
            case "macOS": self = .macOS
            case "iOS": self = .iOS
            case "watchOS": self = .watchOS
            case "tvOS": self = .tvOS
            case "visionOS", "xrOS": self = .visionOS
            default: return nil
            }
        }
    }

    public let id: String
    public let name: String
    public let kind: Kind
    public let platform: Platform
    public let osVersion: String
    public let isBooted: Bool

    public init(
        id: String,
        name: String,
        kind: Kind,
        platform: Platform = .iOS,
        osVersion: String,
        isBooted: Bool
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.platform = platform
        self.osVersion = osVersion
        self.isBooted = isBooted
    }
}
