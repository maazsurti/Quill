import Foundation

struct PackageDependency: Identifiable, Hashable, Sendable {
    let identity: String
    let name: String
    let version: String
    let checkoutURL: URL?
    let isLocal: Bool

    var id: String { identity }
}
