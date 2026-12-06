import Foundation
import XcodeProj
import PathKit

enum BinaryFrameworkLoader {
    struct Result: Sendable {
        let dependencies: [PackageDependency]
        let paths: Set<URL>
    }

    static func load(container: XcodeContainer) -> Result {
        var frameworks: [URL: String] = [:]
        for projectURL in ProjectSigningInfo.projects(in: container) {
            guard let project = try? XcodeProj(path: Path(projectURL.path)) else { continue }
            let root = projectURL.deletingLastPathComponent()
            for reference in references(in: project) {
                guard isBinaryFramework(reference), !isSystemFramework(reference) else { continue }
                guard let path = fullPath(of: reference, root: root) else { continue }
                let url = path.resolvingSymlinksInPath().standardizedFileURL
                var isDirectory: ObjCBool = false
                guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
                    continue
                }
                frameworks[url] = url.lastPathComponent
            }
        }
        let paths = Set(frameworks.keys)
        let dependencies = frameworks
            .map { url, name in
                PackageDependency(
                    identity: "binary:" + url.path,
                    name: name,
                    version: "local",
                    checkoutURL: url,
                    isLocal: true
                )
            }
            .sorted { lhs, rhs in
                let order = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
                if order != .orderedSame { return order == .orderedAscending }
                return lhs.identity < rhs.identity
            }
        return Result(dependencies: dependencies, paths: paths)
    }

    private static func references(in project: XcodeProj) -> [PBXFileReference] {
        var references = project.pbxproj.fileReferences.filter(isBinaryFramework)
        var seen = Set(references.map(ObjectIdentifier.init))
        for target in project.pbxproj.nativeTargets {
            for phase in target.buildPhases {
                guard phase is PBXFrameworksBuildPhase || phase is PBXCopyFilesBuildPhase else { continue }
                for buildFile in phase.files ?? [] {
                    guard let reference = buildFile.file as? PBXFileReference,
                          isBinaryFramework(reference),
                          seen.insert(ObjectIdentifier(reference)).inserted
                    else { continue }
                    references.append(reference)
                }
            }
        }
        return references
    }

    private static func isBinaryFramework(_ reference: PBXFileReference) -> Bool {
        let types = [reference.lastKnownFileType, reference.explicitFileType].compactMap { $0 }
        if types.contains("wrapper.xcframework") || types.contains("wrapper.framework") { return true }
        guard let path = reference.path else { return false }
        let fileExtension = (path as NSString).pathExtension.lowercased()
        return fileExtension == "xcframework" || fileExtension == "framework"
    }

    private static func isSystemFramework(_ reference: PBXFileReference) -> Bool {
        switch reference.sourceTree {
        case .sdkRoot?, .developerDir?: return true
        default: break
        }
        guard let path = reference.path else { return false }
        return path.hasPrefix("/System/Library/") || path.hasPrefix("/Library/Developer/")
    }

    private static func fullPath(of reference: PBXFileReference, root: URL) -> URL? {
        guard let path = (try? reference.fullPath(sourceRoot: Path(root.path))) ?? nil else { return nil }
        let url = URL(fileURLWithPath: path.string).standardizedFileURL
        if isInsideDeveloperDirectory(url) { return nil }
        return url
    }

    private static func isInsideDeveloperDirectory(_ url: URL) -> Bool {
        var prefixes = ["/Applications/Xcode", "/Library/Developer"]
        if let developerDirectory = XcodeLocation.developerDirectory?.path {
            prefixes.append(developerDirectory)
        }
        let resolved = url.resolvingSymlinksInPath().path
        return prefixes.contains { resolved == $0 || resolved.hasPrefix($0 + "/") }
    }
}
