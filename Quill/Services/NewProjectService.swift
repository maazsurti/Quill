import Foundation

public enum NewProjectError: Error, LocalizedError, Sendable {
    case invalidName(String)
    case destinationExists(URL)
    case templateMissing(URL)

    public var errorDescription: String? {
        switch self {
        case let .invalidName(name):
            "\"\(name)\" is not a valid project name. Use letters, digits and underscores, and start with a letter."
        case let .destinationExists(url):
            "A folder already exists at \(url.path). Choose another name or location."
        case let .templateMissing(url):
            "The app template is missing from the bundle at \(url.path)."
        }
    }
}

public struct NewProjectService: Sendable {
    public let templateDirectory: URL

    public init(templateDirectory: URL? = nil) {
        if let templateDirectory {
            self.templateDirectory = templateDirectory
        } else {
            self.templateDirectory = Bundle.main.bundleURL
                .appendingPathComponent("Contents/Resources/Templates/SwiftUIApp", isDirectory: true)
        }
    }

    public static func isValidName(_ name: String) -> Bool {
        guard let first = name.first, first.isASCII, first.isLetter else { return false }
        return name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }
    }

    public func create(
        name: String,
        organizationIdentifier: String,
        in folder: URL
    ) throws -> URL {
        guard Self.isValidName(name) else {
            throw NewProjectError.invalidName(name)
        }
        let organization = organizationIdentifier.trimmingCharacters(in: .whitespaces)
        guard Self.isValidOrganization(organization) else {
            throw NewProjectError.invalidName(organization)
        }

        let template = templateDirectory
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: template.path, isDirectory: &isDirectory),
              isDirectory.boolValue
        else {
            throw NewProjectError.templateMissing(template)
        }

        let projectRoot = folder.standardizedFileURL.appendingPathComponent(name, isDirectory: true)
        guard !FileManager.default.fileExists(atPath: projectRoot.path) else {
            throw NewProjectError.destinationExists(projectRoot)
        }

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try copyReplacing(
            from: template,
            to: projectRoot,
            name: name,
            organization: organization
        )

        return projectRoot.appendingPathComponent("\(name).xcodeproj", isDirectory: true)
    }

    private static func isValidOrganization(_ value: String) -> Bool {
        guard !value.isEmpty else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        return value.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    private func copyReplacing(
        from source: URL,
        to destination: URL,
        name: String,
        organization: String
    ) throws {
        let manager = FileManager.default
        let entries = try manager.contentsOfDirectory(
            at: source,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: []
        )

        try manager.createDirectory(at: destination, withIntermediateDirectories: true)

        for entry in entries {
            let target = destination.appendingPathComponent(replacing(entry.lastPathComponent, name: name))
            let isDirectory = (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false

            if isDirectory {
                try copyReplacing(from: entry, to: target, name: name, organization: organization)
                continue
            }

            let data = try Data(contentsOf: entry)
            if let text = String(data: data, encoding: .utf8) {
                let replaced = replacing(text, name: name, organization: organization)
                try Data(replaced.utf8).write(to: target)
            } else {
                try data.write(to: target)
            }
        }
    }

    private func replacing(_ text: String, name: String) -> String {
        text.replacingOccurrences(of: "__NAME__", with: name)
    }

    private func replacing(_ text: String, name: String, organization: String) -> String {
        text
            .replacingOccurrences(of: "__NAME__", with: name)
            .replacingOccurrences(of: "__ORG__", with: organization)
    }
}
