import Foundation
import XcodeProj
import PathKit

enum SchemeIconService {
    static func kinds(for container: XcodeContainer, schemeNames: [String]) -> [String: SchemeKind] {
        let wanted = Set(schemeNames)
        guard !wanted.isEmpty else { return [:] }
        var result: [String: SchemeKind] = [:]
        for projectURL in ProjectSigningInfo.projects(in: container) {
            guard let project = try? XcodeProj(path: Path(projectURL.path)) else { continue }
            let schemes = (project.sharedData?.schemes ?? []) + project.userData.flatMap { $0.schemes }
            for scheme in schemes where wanted.contains(scheme.name) {
                guard let reference = primaryReference(in: scheme) else { continue }
                let projectSDK = sdkRoot(in: project.pbxproj.rootObject?.buildConfigurationList)
                if let target = project.pbxproj.nativeTargets.first(where: { $0.uuid == reference.blueprintIdentifier })
                    ?? project.pbxproj.nativeTargets.first(where: { $0.name == reference.blueprintName }) {
                    result[scheme.name] = SchemeKind.kind(
                        productType: target.productType?.rawValue ?? "",
                        targetName: target.name,
                        sdkRoot: sdkRoot(in: target.buildConfigurationList) ?? projectSDK,
                        isPackageProduct: !(target.packageProductDependencies?.isEmpty ?? true)
                    )
                } else if project.pbxproj.aggregateTargets.contains(where: {
                    $0.uuid == reference.blueprintIdentifier || $0.name == reference.blueprintName
                }) {
                    result[scheme.name] = .aggregate
                }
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
