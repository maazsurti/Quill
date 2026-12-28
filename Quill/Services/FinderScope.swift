import Foundation
import PathKit
import XcodeProj

struct FinderScope: Sendable {
    let files: Set<String>
    let folders: [String]
    let excluded: Set<String>

    func contains(_ file: FinderFile) -> Bool {
        let path = file.path
        if !excluded.isEmpty, excluded.contains(path) { return false }
        let lowerPath = path.lowercased()
        if lowerPath.hasSuffix(".xcconfig") || lowerPath.hasSuffix(".env") || lowerPath.contains("/.env") { return true }
        for folder in folders where path.hasPrefix(folder) {
            return true
        }
        return files.contains(path)
    }

    static func resolve(container: XcodeContainer?, scheme: String?) -> FinderScope? {
        guard let container, let scheme, !scheme.isEmpty else { return nil }
        let names = targetNames(container: container, scheme: scheme)
        guard !names.isEmpty else { return nil }

        var files: Set<String> = []
        var folders: [String] = []
        var excluded: Set<String> = []

        for projectURL in ProjectSigningInfo.projects(in: container) {
            guard let project = try? XcodeProj(path: Path(projectURL.path)) else { continue }
            let sourceRoot = Path(projectURL.deletingLastPathComponent().path)
            for target in project.pbxproj.nativeTargets where names.contains(target.name) {
                for phase in target.buildPhases {
                    for buildFile in phase.files ?? [] {
                        guard let element = buildFile.file,
                              let path = try? element.fullPath(sourceRoot: sourceRoot)
                        else { continue }
                        let url = URL(fileURLWithPath: path.string).standardizedFileURL
                        var isDirectory: ObjCBool = false
                        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
                           isDirectory.boolValue {
                            folders.append(url.path + "/")
                        } else {
                            files.insert(url.path)
                        }
                    }
                }
                for group in target.fileSystemSynchronizedGroups ?? [] {
                    guard let path = try? group.fullPath(sourceRoot: sourceRoot) else { continue }
                    let folder = URL(fileURLWithPath: path.string).standardizedFileURL
                    folders.append(folder.path + "/")
                    for exception in group.exceptions ?? [] {
                        guard let set = exception as? PBXFileSystemSynchronizedBuildFileExceptionSet else { continue }
                        for relative in set.membershipExceptions ?? [] {
                            excluded.insert(folder.appendingPathComponent(relative).standardizedFileURL.path)
                        }
                    }
                }
            }
        }

        guard !files.isEmpty || !folders.isEmpty else { return nil }
        return FinderScope(files: files, folders: folders, excluded: excluded)
    }

    private static func targetNames(container: XcodeContainer, scheme: String) -> Set<String> {
        guard let info = SchemeFileService.schemeFiles(for: container, names: [scheme], kinds: [:]).first,
              let parsed = try? XCScheme(path: Path(info.url.path))
        else { return [scheme] }

        var names: Set<String> = []
        if let runnable = parsed.launchAction?.runnable?.buildableReference?.blueprintName {
            names.insert(runnable)
        }
        let entries = parsed.buildAction?.buildActionEntries ?? []
        for entry in entries where entry.buildFor.contains(.running) {
            names.insert(entry.buildableReference.blueprintName)
        }
        if names.isEmpty {
            for entry in entries {
                names.insert(entry.buildableReference.blueprintName)
            }
        }
        return names
    }
}
