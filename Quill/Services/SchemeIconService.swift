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
        for name in wanted {
            if let entry = parsed[name],
               let reference = primaryReference(in: entry.scheme),
               let project = entry.project ?? project(for: reference, in: projects),
               let kind = kind(for: reference, in: project) {
                result[name] = kind
            } else if let kind = kind(forTargetNamed: name, in: projects) {
                result[name] = kind
            }
        }
        return result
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
