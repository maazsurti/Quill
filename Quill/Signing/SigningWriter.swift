import Foundation
import PathKit
import XcodeProj

enum SigningWriterError: Error, LocalizedError {
    case targetMissing(String)
    case configurationMissing(String)
    case unexpectedChange(String)

    var errorDescription: String? {
        switch self {
        case let .targetMissing(name):
            "The project no longer contains the target \(name)."
        case let .configurationMissing(name):
            "The project no longer contains the configuration \(name)."
        case let .unexpectedChange(line):
            "The project file changed outside the signing settings. Nothing was saved. Example: \(line)"
        }
    }
}

enum SigningWriter {
    static let identitySDKKey = "CODE_SIGN_IDENTITY[sdk=iphoneos*]"
    static let managedKeys = [
        "CODE_SIGN_STYLE",
        "DEVELOPMENT_TEAM",
        "PRODUCT_BUNDLE_IDENTIFIER",
        "PROVISIONING_PROFILE_SPECIFIER",
        "CODE_SIGN_IDENTITY",
        identitySDKKey,
    ]

    static func write(
        changes: SigningChanges,
        target: SigningTarget,
        configurations: [String]
    ) throws {
        let projectURL = target.projectURL
        let original = try projectFile(at: projectURL)
        let proj = try XcodeProj(path: Path(projectURL.path))
        guard let pbxTarget = proj.pbxproj.nativeTargets.first(where: { $0.name == target.name }) else {
            throw SigningWriterError.targetMissing(target.name)
        }
        let identityKey = usesSDKIdentity(original.text, projectURL: projectURL) ? identitySDKKey : "CODE_SIGN_IDENTITY"

        for name in configurations {
            guard let config = pbxTarget.buildConfigurationList?.buildConfigurations.first(where: { $0.name == name }) else {
                throw SigningWriterError.configurationMissing(name)
            }
            if let automatic = changes.automatic {
                config.buildSettings["CODE_SIGN_STYLE"] = .string(automatic ? "Automatic" : "Manual")
            }
            if let teamID = changes.teamID {
                if teamID.isEmpty {
                    config.buildSettings.removeValue(forKey: "DEVELOPMENT_TEAM")
                } else {
                    config.buildSettings["DEVELOPMENT_TEAM"] = .string(teamID)
                }
            }
            if let bundleID = changes.bundleID {
                config.buildSettings["PRODUCT_BUNDLE_IDENTIFIER"] = .string(bundleID)
            }
            if let profile = changes.profileUUID {
                if profile.isEmpty {
                    config.buildSettings.removeValue(forKey: "PROVISIONING_PROFILE_SPECIFIER")
                } else {
                    config.buildSettings["PROVISIONING_PROFILE_SPECIFIER"] = .string(profile)
                }
            }
            if let identity = changes.identityName {
                if identity.isEmpty {
                    config.buildSettings.removeValue(forKey: identityKey)
                } else {
                    config.buildSettings[identityKey] = .string(identity)
                }
            }
        }

        let temporary = FileManager.default.temporaryDirectory
            .appendingPathComponent("QuillSigning-\(UUID().uuidString).xcodeproj", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)

        switch original {
        case .text(_, let url) where url.lastPathComponent == "project.xcproj":
            try proj.write(
                path: Path(temporary.path),
                override: true,
                format: .xcproj
            )
        default:
            try proj.writePBXProj(path: Path(temporary.path), override: true, outputSettings: PBXOutputSettings())
        }

        let rendered = try projectFile(at: temporary)
        for line in rendered.differences(from: original.text) {
            guard isManaged(line) else {
                throw SigningWriterError.unexpectedChange(line.trimmingCharacters(in: .whitespaces))
            }
        }
        try replace(rendered.fileURL, with: original.fileURL)
    }

    private enum ProjectFile {
        case text(String, URL)

        var text: String {
            switch self {
            case let .text(text, _): text
            }
        }

        var fileURL: URL {
            switch self {
            case let .text(_, url): url
            }
        }

        func differences(from original: String) -> [String] {
            let before = original.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            let after = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            var changed: [String] = []
            for change in after.difference(from: before) {
                switch change {
                case let .insert(_, element, _), let .remove(_, element, _):
                    changed.append(element)
                }
            }
            return changed
        }
    }

    private static func projectFile(at projectURL: URL) throws -> ProjectFile {
        let json = projectURL.appendingPathComponent("project.xcproj")
        let plist = projectURL.appendingPathComponent("project.pbxproj")
        if FileManager.default.fileExists(atPath: json.path) {
            return .text(try String(contentsOf: json, encoding: .utf8), json)
        }
        return .text(try String(contentsOf: plist, encoding: .utf8), plist)
    }

    private static func isManaged(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        for key in managedKeys {
            if trimmed.hasPrefix("\(key) = ") || trimmed.hasPrefix("\"\(key)\"") {
                return true
            }
        }
        return false
    }

    private static func usesSDKIdentity(_ text: String, projectURL: URL) -> Bool {
        text.contains(identitySDKKey)
    }

    private static func replace(_ rendered: URL, with destination: URL) throws {
        let attributes = try FileManager.default.attributesOfItem(atPath: destination.path)
        _ = try FileManager.default.replaceItemAt(destination, withItemAt: rendered)
        try? FileManager.default.setAttributes(attributes, ofItemAtPath: destination.path)
    }
}
