import Foundation
import PathKit
import XcodeProj

struct ProjectEditorData: Sendable {
    struct Target: Identifiable, Hashable, Sendable {
        enum Kind: Sendable {
            case application
            case appClip
            case appExtension
            case unitTests
            case uiTests
            case framework
            case library
            case xpcService
            case commandLineTool
            case other

            init(productType: String) {
                switch productType {
                case "com.apple.product-type.application":
                    self = .application
                case "com.apple.product-type.application.on-demand-install-capable":
                    self = .appClip
                case "com.apple.product-type.app-extension",
                     "com.apple.product-type.app-extension.messages",
                     "com.apple.product-type.app-extension.intents-service",
                     "com.apple.product-type.extensionkit-extension",
                     "com.apple.product-type.watchkit-extension",
                     "com.apple.product-type.watchkit2-extension",
                     "com.apple.product-type.system-extension",
                     "com.apple.product-type.tv-app-extension":
                    self = .appExtension
                case "com.apple.product-type.bundle.unit-test":
                    self = .unitTests
                case "com.apple.product-type.bundle.ui-testing":
                    self = .uiTests
                case "com.apple.product-type.framework",
                     "com.apple.product-type.framework.static":
                    self = .framework
                case "com.apple.product-type.library.dynamic",
                     "com.apple.product-type.library.static":
                    self = .library
                case "com.apple.product-type.xpc-service":
                    self = .xpcService
                case "com.apple.product-type.tool",
                     "com.apple.product-type.command-line-tool":
                    self = .commandLineTool
                default:
                    self = .other
                }
            }

            var systemImage: String {
                switch self {
                case .application: "app"
                case .appClip: "appclip"
                case .appExtension: "puzzlepiece.extension"
                case .unitTests: "testtube.2"
                case .uiTests: "checklist"
                case .framework: "shippingbox"
                case .library: "books.vertical"
                case .xpcService: "gearshape.2"
                case .commandLineTool: "terminal"
                case .other: "shippingbox"
                }
            }
        }

        struct Deployment: Identifiable, Hashable, Sendable {
            let name: String
            let version: String

            var id: String { name }
        }

        struct Destination: Identifiable, Hashable, Sendable {
            let name: String
            let sdk: String

            var id: String { name + " " + sdk }
        }

        let name: String
        let productType: String
        let settings: [String: String]

        var id: String { name }

        var kind: Kind { Kind(productType: productType) }

        func setting(_ key: String) -> String? {
            guard let value = settings[key], !value.isEmpty, !value.contains("$(") else { return nil }
            return value
        }

        var displayName: String {
            setting("INFOPLIST_KEY_CFBundleDisplayName") ?? setting("PRODUCT_NAME") ?? name
        }

        var bundleIdentifier: String? { setting("PRODUCT_BUNDLE_IDENTIFIER") }
        var version: String? { setting("MARKETING_VERSION") }
        var build: String? { setting("CURRENT_PROJECT_VERSION") }
        var appCategory: String? { setting("INFOPLIST_KEY_LSApplicationCategoryType") }

        var destinations: [Destination] {
            let tokens = Set(
                (settings["SUPPORTED_PLATFORMS"] ?? "")
                    .split(separator: " ")
                    .map { $0.lowercased() }
            )
            let sdkroot = (settings["SDKROOT"] ?? "").lowercased()
            let all = sdkroot.isEmpty ? tokens : tokens.union([sdkroot])
            var rows: [Destination] = []
            func add(_ name: String, _ sdk: String) {
                guard !rows.contains(where: { $0.name == name }) else { return }
                rows.append(Destination(name: name, sdk: sdk))
            }
            let iPhoneOS = all.contains { $0.hasPrefix("iphone") }
            if iPhoneOS {
                let families = (setting("TARGETED_DEVICE_FAMILY") ?? "1,2")
                    .split(separator: ",")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                if families.contains("1") { add("iPhone", "iphoneos") }
                if families.contains("2") { add("iPad", "iphoneos") }
                if setting("SUPPORTS_MACCATALYST") == "YES" { add("Mac Catalyst", "macosx") }
            }
            if all.contains(where: { $0.hasPrefix("macosx") }) { add("Mac", "macosx") }
            if all.contains(where: { $0.hasPrefix("appletv") }) { add("Apple TV", "appletvos") }
            if all.contains(where: { $0.hasPrefix("watch") }) { add("Apple Watch", "watchos") }
            if all.contains(where: { $0.hasPrefix("xros") || $0.hasPrefix("xr") }) { add("Apple Vision", "xros") }
            return rows
        }

        var minimumDeployments: [Deployment] {
            let keys = [
                ("iOS", "IPHONEOS_DEPLOYMENT_TARGET"),
                ("macOS", "MACOSX_DEPLOYMENT_TARGET"),
                ("tvOS", "TVOS_DEPLOYMENT_TARGET"),
                ("watchOS", "WATCHOS_DEPLOYMENT_TARGET"),
                ("visionOS", "XROS_DEPLOYMENT_TARGET"),
            ]
            return keys.compactMap { name, key in
                guard let version = setting(key) else { return nil }
                return Deployment(name: name, version: version)
            }
        }
    }

    static let empty = ProjectEditorData(
        name: "",
        projectSettings: [:],
        targets: [],
        configuration: "Debug",
        developmentRegion: nil,
        localizations: []
    )

    let name: String
    let projectSettings: [String: String]
    let targets: [Target]
    let configuration: String
    let developmentRegion: String?
    let localizations: [String]

    var bundleIdentifier: String? {
        guard let value = projectSettings["PRODUCT_BUNDLE_IDENTIFIER"],
              !value.isEmpty,
              !value.contains("$(")
        else { return nil }
        return value
    }
}

enum ProjectEditorDataLoader {
    static func load(container: XcodeContainer?) -> ProjectEditorData {
        guard let container else { return .empty }
        let projects: [URL]
        switch container.kind {
        case .project:
            projects = [container.url]
        case .workspace:
            projects = ProjectSigningInfo.projects(in: container)
        case .swiftPackage:
            return ProjectEditorData(
                name: container.name,
                projectSettings: [:],
                targets: [],
                configuration: "Debug",
                developmentRegion: nil,
                localizations: []
            )
        }

        var projectSettings: [String: String] = [:]
        var targets: [ProjectEditorData.Target] = []
        var name = container.name
        var configuration = "Debug"
        var developmentRegion: String?
        var localizations: [String] = []

        for (index, url) in projects.enumerated() {
            guard let project = try? XcodeProj(path: Path(url.path)) else { continue }
            let root = project.pbxproj.rootObject
            let configurations = root?.buildConfigurationList?.buildConfigurations ?? []
            let projectConfiguration = configurations.first { $0.name == configuration }
                ?? configurations.first { $0.name == "Debug" }
                ?? configurations.first
            let projectValues = settings(of: projectConfiguration)

            if index == 0 {
                name = root?.name ?? container.name
                configuration = projectConfiguration?.name ?? "Debug"
                projectSettings = projectValues
                developmentRegion = root?.developmentRegion
                localizations = root?.knownRegions ?? []
            }

            for target in project.pbxproj.nativeTargets {
                let targetConfigurations = target.buildConfigurationList?.buildConfigurations ?? []
                let targetConfiguration = targetConfigurations.first { $0.name == configuration }
                    ?? targetConfigurations.first
                let merged = projectValues.merging(settings(of: targetConfiguration)) { projectValue, targetValue in
                    targetValue == "$(inherited)" ? projectValue : targetValue
                }
                targets.append(ProjectEditorData.Target(
                    name: target.name,
                    productType: target.productType?.rawValue ?? "",
                    settings: merged
                ))
            }
        }

        return ProjectEditorData(
            name: name,
            projectSettings: projectSettings,
            targets: targets,
            configuration: configuration,
            developmentRegion: developmentRegion,
            localizations: localizations
        )
    }

    private static func settings(of configuration: XCBuildConfiguration?) -> [String: String] {
        (configuration?.buildSettings ?? [:]).compactMapValues(\.stringValue)
    }
}
