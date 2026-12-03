import Foundation

public enum NewProjectError: Error, LocalizedError, Sendable {
    case invalidName(String)
    case invalidOrganization(String)
    case destinationExists(URL)
    case locationUnavailable(URL)
    case repositoryFailed(String)

    public var errorDescription: String? {
        switch self {
        case let .invalidName(name):
            "\"\(name)\" is not a usable name. Use letters, numbers and underscores, and start with a letter."
        case let .invalidOrganization(value):
            "\"\(value)\" is not a usable organization identifier. Use letters, numbers, dots, dashes and underscores."
        case let .destinationExists(url):
            "A folder named \(url.lastPathComponent) is already there. Choose another name or location."
        case let .locationUnavailable(url):
            "\(url.path) is not a folder you can write to. Choose another location."
        case let .repositoryFailed(detail):
            "The project was created, but the Git repository could not be. \(detail)"
        }
    }
}

public struct NewProjectResult: Sendable {
    public let projectURL: URL
    public let repositoryURL: URL?

    public init(projectURL: URL, repositoryURL: URL?) {
        self.projectURL = projectURL
        self.repositoryURL = repositoryURL
    }
}

public struct NewProjectService: Sendable {
    public init() {}

    public static func isValidName(_ name: String) -> Bool {
        guard let first = name.first, first.isASCII, first.isLetter else { return false }
        return name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }
    }

    public static func isValidOrganization(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, let first = trimmed.first, first.isASCII, first.isLetter else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        return trimmed.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    public func create(_ configuration: NewProjectConfiguration) throws -> NewProjectResult {
        guard Self.isValidName(configuration.name) else {
            throw NewProjectError.invalidName(configuration.name)
        }
        guard Self.isValidOrganization(configuration.organizationIdentifier) else {
            throw NewProjectError.invalidOrganization(configuration.organizationIdentifier)
        }

        let manager = FileManager.default
        let location = configuration.location.standardizedFileURL
        var isDirectory: ObjCBool = false
        guard manager.fileExists(atPath: location.path, isDirectory: &isDirectory), isDirectory.boolValue,
              manager.isWritableFile(atPath: location.path)
        else {
            throw NewProjectError.locationUnavailable(location)
        }

        let root = location.appendingPathComponent(configuration.name, isDirectory: true)
        guard !manager.fileExists(atPath: root.path) else {
            throw NewProjectError.destinationExists(root)
        }

        try manager.createDirectory(at: root, withIntermediateDirectories: true)

        if configuration.template == .package {
            try NewProjectPackage().write(configuration, at: root)
        } else {
            try NewProjectSources(configuration: configuration).write(at: root)
            try NewProjectProjectFile(configuration: configuration).write(at: root)
        }

        var repository: URL?
        if configuration.createGitRepository {
            repository = try NewProjectRepository().initialize(at: root)
        }

        let projectURL = configuration.template == .package
            ? root
            : root.appendingPathComponent("\(configuration.name).xcodeproj", isDirectory: true)
        return NewProjectResult(projectURL: projectURL, repositoryURL: repository)
    }
}
