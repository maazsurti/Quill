import Foundation

public enum ProjectLocatorError: Error, LocalizedError, Sendable {
    case noContainer(URL)

    public var errorDescription: String? {
        switch self {
        case let .noContainer(url):
            "No Xcode project, workspace or Swift package found in \(url.path). Add a .xcodeproj, .xcworkspace or Package.swift to that folder."
        }
    }
}

public enum ProjectLocator {
    public static func locate(_ url: URL) throws -> XcodeContainer {
        let candidate = url.standardizedFileURL
        let ext = candidate.pathExtension.lowercased()

        if ext == "swift", candidate.lastPathComponent == "Package.swift" {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDirectory),
                  !isDirectory.boolValue
            else {
                throw ProjectLocatorError.noContainer(candidate)
            }
            return XcodeContainer(kind: .swiftPackage, url: candidate.deletingLastPathComponent())
        }
        if ext == "xcodeproj" {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDirectory),
                  isDirectory.boolValue
            else {
                throw ProjectLocatorError.noContainer(candidate)
            }
            return XcodeContainer(kind: .project, url: candidate)
        }
        if ext == "xcworkspace" {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDirectory),
                  isDirectory.boolValue
            else {
                throw ProjectLocatorError.noContainer(candidate)
            }
            return XcodeContainer(kind: .workspace, url: candidate)
        }

        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDirectory),
              isDirectory.boolValue
        else {
            throw ProjectLocatorError.noContainer(candidate)
        }

        let entries = (try? FileManager.default.contentsOfDirectory(
            at: candidate,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        let workspaces = entries.filter { $0.pathExtension.lowercased() == "xcworkspace" }
        if let workspace = preferredWorkspace(in: workspaces) {
            return XcodeContainer(kind: .workspace, url: workspace)
        }

        let projects = entries.filter { $0.pathExtension.lowercased() == "xcodeproj" }
        if let project = projects.sorted(by: hasPreferredName).first {
            return XcodeContainer(kind: .project, url: project)
        }

        if FileManager.default.fileExists(atPath: candidate.appendingPathComponent("Package.swift").path) {
            return XcodeContainer(kind: .swiftPackage, url: candidate)
        }

        throw ProjectLocatorError.noContainer(candidate)
    }

    private static func preferredWorkspace(in workspaces: [URL]) -> URL? {
        let topLevel = workspaces.filter {
            !$0.path.contains(".xcodeproj/") && !$0.path.contains(".xcworkspace/")
        }
        return topLevel.sorted(by: hasPreferredName).first
    }

    private static func hasPreferredName(_ lhs: URL, _ rhs: URL) -> Bool {
        let lhsName = lhs.deletingPathExtension().lastPathComponent
        let rhsName = rhs.deletingPathExtension().lastPathComponent
        let order = lhsName.localizedStandardCompare(rhsName)
        if order != .orderedSame {
            return order == .orderedAscending
        }
        return lhs.lastPathComponent < rhs.lastPathComponent
    }
}
