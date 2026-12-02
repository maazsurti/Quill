import Foundation

public struct Destination: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case simulator
        case device
    }

    public let id: String
    public let name: String
    public let kind: Kind
    public let osVersion: String
    public let isBooted: Bool

    public init(id: String, name: String, kind: Kind, osVersion: String, isBooted: Bool) {
        self.id = id
        self.name = name
        self.kind = kind
        self.osVersion = osVersion
        self.isBooted = isBooted
    }
}
