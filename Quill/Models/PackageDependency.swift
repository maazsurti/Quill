import Foundation

struct PackageDependency: Identifiable, Hashable, Sendable {
    let identity: String
    let name: String
    let version: String
    let checkoutURL: URL?
    let isLocal: Bool
    let isLoading: Bool
    let failure: String?

    init(
        identity: String,
        name: String,
        version: String,
        checkoutURL: URL?,
        isLocal: Bool,
        isLoading: Bool = false,
        failure: String? = nil
    ) {
        self.identity = identity
        self.name = name
        self.version = version
        self.checkoutURL = checkoutURL
        self.isLocal = isLocal
        self.isLoading = isLoading
        self.failure = failure
    }

    var id: String { identity }
}

struct PackageTarget: Identifiable, Hashable, Sendable {
    let name: String
    let projectURL: URL

    var id: String { projectURL.path + "|" + name }

    static func productName(for location: String) -> String? {
        guard let url = URL(string: location) else { return nil }
        var name = url.deletingPathExtension().lastPathComponent
        if name.isEmpty { name = url.lastPathComponent }
        return name.isEmpty ? nil : name
    }
}

enum PackageRule: String, CaseIterable, Identifiable, Sendable {
    case upToNextMajor
    case upToNextMinor
    case exact
    case branch
    case commit

    var id: String { rawValue }

    var title: String {
        switch self {
        case .upToNextMajor: "Up to Next Major Version"
        case .upToNextMinor: "Up to Next Minor Version"
        case .exact: "Exact Version"
        case .branch: "Branch"
        case .commit: "Commit"
        }
    }

    var valueTitle: String {
        switch self {
        case .upToNextMajor, .upToNextMinor, .exact: "Version"
        case .branch: "Branch"
        case .commit: "Commit"
        }
    }

    var flag: String {
        switch self {
        case .upToNextMajor: "--from"
        case .upToNextMinor: "--up-to-next-minor"
        case .exact: "--exact"
        case .branch: "--branch"
        case .commit: "--revision"
        }
    }
}

struct AddPackageSheet: Identifiable, Hashable, Sendable {
    let id = UUID()
    let targets: [PackageTarget]
}
