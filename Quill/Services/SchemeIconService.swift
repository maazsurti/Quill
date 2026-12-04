import Foundation
import XcodeProj
import PathKit

enum SchemeIconService {
    static func kinds(for container: XcodeContainer, schemeNames: [String]) async -> [String: SchemeKind] {
        let names = schemeNames
        return await Task.detached(priority: .utility) {
            resolve(container: container, names: names)
        }.value
    }

    private static func resolve(container: XcodeContainer, names: [String]) -> [String: SchemeKind] {
        let wanted = Set(names)
        guard !wanted.isEmpty else { return [:] }
        let projects = ProjectSigningInfo.projects(in: container).compactMap {
            try? XcodeProj(path: Path($0.path))
        }
        var parsed: [String: (scheme: XCScheme, project: XcodeProj?)] = [:]
        for project in projects {
            let schemes = (project.sharedData?.schemes ?? []) + project.userData.flatMap { $0.schemes }
            for scheme in schemes where wanted.contains(scheme.name) {
                parsed[scheme.name] = (scheme, project)
            }
        }
        if container.kind == .workspace {
            let root = Path(container.url.path)
            var workspaceSchemes: [XCScheme] = []
            if let shared = try? XCSharedData(path: root + "xcshareddata") {
                workspaceSchemes += shared.schemes
            }
            for userDataPath in (root + "xcuserdata").glob("*.xcuserdatad") {
                if let userData = try? XCUserData(path: userDataPath) {
                    workspaceSchemes += userData.schemes
                }
            }
            for scheme in workspaceSchemes where wanted.contains(scheme.name) {
                parsed[scheme.name] = (scheme, nil)
            }
        }
        var result: [String: SchemeKind] = [:]
        let packages = packageNames(in: container, projects: projects)
        for name in wanted {
            if packages.contains(name) {
                result[name] = .package
            } else if let entry = parsed[name],
               let reference = primaryReference(in: entry.scheme),
               let project = entry.project ?? project(for: reference, in: projects),
               let kind = kind(for: reference, in: project) {
                result[name] = kind
            } else if let kind = kind(forTargetNamed: name, in: projects) {
                result[name] = kind
            } else {
                result[name] = .package
            }
        }
        return result
    }

    private static func packageNames(in container: XcodeContainer, projects: [XcodeProj]) -> Set<String> {
        var roots: [URL] = []
        if container.kind == .swiftPackage {
            roots.append(container.url)
        }
        for project in projects {
            guard let projectPath = project.path?.string else { continue }
            let base = URL(fileURLWithPath: projectPath).deletingLastPathComponent()
            for package in project.pbxproj.rootObject?.localPackages ?? [] {
                roots.append(URL(fileURLWithPath: package.relativePath, relativeTo: base).standardizedFileURL)
            }
        }
        var names: Set<String> = []
        let manager = FileManager.default
        for root in roots {
            let manifest = root.appendingPathComponent("Package.swift")
            if let text = try? String(contentsOf: manifest, encoding: .utf8) {
                let pattern = "\\.(?:library|executable|plugin|target|testTarget|executableTarget|pluginTarget)\\([^)]*?name:\\s*\"([^\"]+)\""
                if let regex = try? NSRegularExpression(pattern: pattern) {
                    let range = NSRange(text.startIndex..., in: text)
                    for match in regex.matches(in: text, range: range) {
                        if let group = Range(match.range(at: 1), in: text) {
                            names.insert(String(text[group]))
                        }
                    }
                }
            }
            let schemes = root.appendingPathComponent(".swiftpm/xcode/xcshareddata/xcschemes")
            if let files = try? manager.contentsOfDirectory(at: schemes, includingPropertiesForKeys: nil) {
                for file in files where file.pathExtension == "xcscheme" {
                    names.insert(file.deletingPathExtension().lastPathComponent)
                }
            }
        }
        return names
    }

    private static func primaryReference(in scheme: XCScheme) -> XCScheme.BuildableReference? {
        if let runnable = scheme.launchAction?.runnable?.buildableReference {
            return runnable
        }
        if let running = scheme.buildAction?.buildActionEntries.first(where: { $0.buildFor.contains(.running) }) {
            return running.buildableReference
        }
        if let first = scheme.buildAction?.buildActionEntries.first {
            return first.buildableReference
        }
        return scheme.testAction?.testables.first?.buildableReference
    }

    private static func project(
        for reference: XCScheme.BuildableReference,
        in projects: [XcodeProj]
    ) -> XcodeProj? {
        let name = URL(fileURLWithPath: reference.referencedContainer).lastPathComponent
        return projects.first { $0.path?.lastComponent == name } ?? projects.first
    }

    private static func kind(for reference: XCScheme.BuildableReference, in project: XcodeProj) -> SchemeKind? {
        let targets = project.pbxproj.nativeTargets
        if let target = targets.first(where: { $0.uuid == reference.blueprintIdentifier })
            ?? targets.first(where: { $0.name == reference.blueprintName }) {
            return kind(for: target, in: project)
        }
        if project.pbxproj.aggregateTargets.contains(where: {
            $0.uuid == reference.blueprintIdentifier || $0.name == reference.blueprintName
        }) {
            return .aggregate
        }
        return nil
    }

    private static func kind(forTargetNamed name: String, in projects: [XcodeProj]) -> SchemeKind? {
        for project in projects {
            if let target = project.pbxproj.nativeTargets.first(where: { $0.name == name }) {
                return kind(for: target, in: project)
            }
            if project.pbxproj.aggregateTargets.contains(where: { $0.name == name }) {
                return .aggregate
            }
        }
        return nil
    }

    private static func kind(for target: PBXNativeTarget, in project: XcodeProj) -> SchemeKind {
        SchemeKind.kind(
            productType: target.productType?.rawValue ?? "",
            targetName: target.name,
            sdkRoot: sdkRoot(in: target.buildConfigurationList)
                ?? sdkRoot(in: project.pbxproj.rootObject?.buildConfigurationList)
        )
    }

    private static func sdkRoot(in list: XCConfigurationList?) -> String? {
        guard let list else { return nil }
        for configuration in list.buildConfigurations {
            for key in ["SDKROOT", "PLATFORM_NAME"] {
                if let value = configuration.buildSettings[key]?.stringValue, !value.isEmpty {
                    return value
                }
            }
        }
        return nil
    }
}
