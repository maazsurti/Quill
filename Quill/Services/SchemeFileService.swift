import AppKit
import Foundation
import XcodeProj
import PathKit

enum SchemeArchitecture: String, CaseIterable, Identifiable, Sendable {
    case target = "Use Target Settings"
    case match = "Match Run Destination"
    case universal = "Universal"

    var id: String { rawValue }
}

struct SchemeTarget: Identifiable, Sendable {
    let id: String
    let name: String
    let productName: String
    let kind: SchemeKind
    let referencedContainer: String
    let productType: String
}

struct SchemeFileInfo: Identifiable, Hashable, Sendable {
    let name: String
    let url: URL
    let isShared: Bool
    let isPackage: Bool
    let containerName: String
    let containerURL: URL

    var id: String { name }
    var isReadOnly: Bool { isPackage }
}

struct SchemeArgument: Identifiable, Hashable, Sendable {
    let id: UUID
    var name: String
    var isEnabled: Bool

    init(id: UUID = UUID(), name: String, isEnabled: Bool) {
        self.id = id
        self.name = name
        self.isEnabled = isEnabled
    }
}

struct SchemeEnvironmentVariable: Identifiable, Hashable, Sendable {
    let id: UUID
    var key: String
    var value: String
    var isEnabled: Bool

    init(id: UUID = UUID(), key: String, value: String, isEnabled: Bool) {
        self.id = id
        self.key = key
        self.value = value
        self.isEnabled = isEnabled
    }
}

struct SchemeBuildTarget: Identifiable, Sendable {
    let id: String
    let name: String
    let kind: SchemeKind
    var analyze: Bool
    var test: Bool
    var run: Bool
    var profile: Bool
    var archive: Bool
}

struct SchemeDraft: Sendable {
    var name: String
    var isPackage: Bool
    var isShared: Bool
    var configurations: [String]
    var architecture: SchemeArchitecture
    var findImplicitDependencies: Bool
    var manualBuildOrder: Bool
    var targets: [SchemeBuildTarget]
    var availableTargets: [SchemeTarget]
    var runConfiguration: String
    var testConfiguration: String
    var profileConfiguration: String
    var analyzeConfiguration: String
    var archiveConfiguration: String
    var executableName: String
    var debugExecutable: Bool
    var arguments: [SchemeArgument]
    var environmentVariables: [SchemeEnvironmentVariable]
    var workingDirectory: String
    var useCustomWorkingDirectory: Bool
    var testItems: [String]
    var revealArchiveInOrganizer: Bool

    static var placeholder: SchemeDraft {
        SchemeDraft(
            name: "",
            isPackage: true,
            isShared: true,
            configurations: ["Debug", "Release"],
            architecture: .target,
            findImplicitDependencies: true,
            manualBuildOrder: false,
            targets: [],
            availableTargets: [],
            runConfiguration: "Debug",
            testConfiguration: "Debug",
            profileConfiguration: "Release",
            analyzeConfiguration: "Debug",
            archiveConfiguration: "Release",
            executableName: "",
            debugExecutable: true,
            arguments: [],
            environmentVariables: [],
            workingDirectory: "",
            useCustomWorkingDirectory: false,
            testItems: [],
            revealArchiveInOrganizer: true
        )
    }
}

enum SchemeFileServiceError: Error, LocalizedError, Sendable {
    case unreadableScheme(String)
    case missingTarget

    var errorDescription: String? {
        switch self {
        case let .unreadableScheme(name):
            "Could not read the scheme \(name)."
        case .missingTarget:
            "No target was selected."
        }
    }
}

enum SchemeFileService {
    private static var currentUser: String {
        FileManager.default.homeDirectoryForCurrentUser.lastPathComponent
    }

    static func schemeFiles(
        for container: XcodeContainer,
        names: [String],
        kinds: [String: SchemeKind]
    ) -> [SchemeFileInfo] {
        var found: [String: SchemeFileInfo] = [:]
        func add(_ entries: [SchemeFileInfo]) {
            for entry in entries where found[entry.name] == nil {
                found[entry.name] = entry
            }
        }

        if container.kind == .swiftPackage {
            add(entries(at: container.url, containerName: container.name, containerURL: container.url, isPackage: true))
        } else {
            if container.kind == .workspace {
                add(entries(at: container.url, containerName: container.name, containerURL: container.url, isPackage: false))
            }
            for project in ProjectSigningInfo.projects(in: container) {
                add(entries(at: project, containerName: project.deletingPathExtension().lastPathComponent, containerURL: project, isPackage: false))
                for package in localPackages(in: project) {
                    add(entries(at: package, containerName: package.lastPathComponent, containerURL: package, isPackage: true))
                }
            }
        }

        return names.compactMap { found[$0] }
    }

    static func diskSchemeFiles(for container: XcodeContainer) -> [SchemeFileInfo] {
        var found: [String: SchemeFileInfo] = [:]
        func add(_ entries: [SchemeFileInfo]) {
            for entry in entries where found[entry.name] == nil {
                found[entry.name] = entry
            }
        }

        if container.kind == .swiftPackage {
            add(entries(at: container.url, containerName: container.name, containerURL: container.url, isPackage: true))
        } else {
            if container.kind == .workspace {
                add(entries(at: container.url, containerName: container.name, containerURL: container.url, isPackage: false))
            }
            for project in ProjectSigningInfo.projects(in: container) {
                add(entries(
                    at: project,
                    containerName: project.deletingPathExtension().lastPathComponent,
                    containerURL: project,
                    isPackage: false
                ))
            }
        }

        return found.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func entries(
        at root: URL,
        containerName: String,
        containerURL: URL,
        isPackage: Bool
    ) -> [SchemeFileInfo] {
        let base = isPackage ? root.appendingPathComponent(".swiftpm/xcode") : root
        let directories = [
            (base.appendingPathComponent("xcshareddata/xcschemes"), true),
            (base.appendingPathComponent("xcuserdata/" + currentUser + ".xcuserdatad/xcschemes"), false)
        ]
        let manager = FileManager.default
        var result: [SchemeFileInfo] = []
        for (directory, shared) in directories {
            guard let files = try? manager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else { continue }
            for file in files where file.pathExtension == "xcscheme" {
                let name = file.deletingPathExtension().lastPathComponent
                result.append(SchemeFileInfo(
                    name: name,
                    url: file,
                    isShared: shared,
                    isPackage: isPackage,
                    containerName: isPackage ? containerName : containerName + " project",
                    containerURL: containerURL
                ))
            }
        }
        return result
    }

    private static func localPackages(in project: URL) -> [URL] {
        guard let xcodeproj = try? XcodeProj(path: Path(project.path)) else { return [] }
        let base = project.deletingLastPathComponent()
        return (xcodeproj.pbxproj.rootObject?.localPackages ?? []).map {
            URL(fileURLWithPath: $0.relativePath, relativeTo: base).standardizedFileURL
        }
    }

    static func targets(in container: XcodeContainer) -> [SchemeTarget] {
        ProjectSigningInfo.projects(in: container).flatMap { projectURL -> [SchemeTarget] in
            guard let xcodeproj = try? XcodeProj(path: Path(projectURL.path)) else { return [] }
            let containerName = "container:" + projectURL.lastPathComponent
            return xcodeproj.pbxproj.nativeTargets.map { target in
                let productType = target.productType?.rawValue ?? ""
                let sdkRoot = sdkRoot(in: target.buildConfigurationList)
                    ?? sdkRoot(in: xcodeproj.pbxproj.rootObject?.buildConfigurationList)
                return SchemeTarget(
                    id: target.uuid,
                    name: target.name,
                    productName: target.product?.path ?? target.productName ?? target.name,
                    kind: SchemeKind.kind(productType: productType, targetName: target.name, sdkRoot: sdkRoot),
                    referencedContainer: containerName,
                    productType: productType
                )
            }
        }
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

    static func autogeneratedSchemeNames(for container: XcodeContainer) -> [String] {
        guard container.kind != .swiftPackage, autocreateEnabled(for: container) else { return [] }
        var seen: Set<String> = []
        return targets(in: container).compactMap { target in
            guard autogeneratesScheme(target.kind), seen.insert(target.name).inserted else { return nil }
            return target.name
        }
    }

    private static func autogeneratesScheme(_ kind: SchemeKind) -> Bool {
        switch kind {
        case .application, .appClip, .watchApplication, .appExtension, .widgetExtension,
             .framework, .staticLibrary, .dynamicLibrary, .commandLineTool:
            return true
        case .unitTests, .uiTests, .aggregate, .package, .other:
            return false
        }
    }

    static func configurations(in container: XcodeContainer) -> [String] {
        for project in ProjectSigningInfo.projects(in: container) {
            guard let xcodeproj = try? XcodeProj(path: Path(project.path)) else { continue }
            let names = xcodeproj.pbxproj.rootObject?.buildConfigurationList?.buildConfigurations.map(\.name) ?? []
            if !names.isEmpty { return names }
        }
        return ["Debug", "Release"]
    }

    static func draft(for info: SchemeFileInfo, in container: XcodeContainer) -> SchemeDraft? {
        guard let scheme = try? XCScheme(path: Path(info.url.path)) else { return nil }
        let configurations = Self.configurations(in: container)
        let available = Self.targets(in: container)
        let buildFor = scheme.buildAction?.buildActionEntries ?? []
        let targets = buildFor.compactMap { entry -> SchemeBuildTarget? in
            let reference = entry.buildableReference
            let flags = entry.buildFor
            let target = available.first { $0.id == reference.blueprintIdentifier }
            return SchemeBuildTarget(
                id: reference.blueprintIdentifier ?? reference.blueprintName,
                name: reference.blueprintName,
                kind: target?.kind ?? .other,
                analyze: flags.contains(.analyzing),
                test: flags.contains(.testing),
                run: flags.contains(.running),
                profile: flags.contains(.profiling),
                archive: flags.contains(.archiving)
            )
        }
        let launch = scheme.launchAction
        let test = scheme.testAction
        let testItems = test?.testPlans?.map { $0.reference }
            ?? test?.testables.map { $0.buildableReference.blueprintName }
            ?? []
        return SchemeDraft(
            name: scheme.name,
            isPackage: info.isPackage,
            isShared: info.isShared,
            configurations: configurations,
            architecture: architecture(from: scheme.buildAction?.buildArchitectures),
            findImplicitDependencies: scheme.buildAction?.buildImplicitDependencies ?? true,
            manualBuildOrder: !(scheme.buildAction?.parallelizeBuild ?? true),
            targets: targets,
            availableTargets: available,
            runConfiguration: launch?.buildConfiguration ?? "Debug",
            testConfiguration: test?.buildConfiguration ?? "Debug",
            profileConfiguration: scheme.profileAction?.buildConfiguration ?? "Release",
            analyzeConfiguration: scheme.analyzeAction?.buildConfiguration ?? "Debug",
            archiveConfiguration: scheme.archiveAction?.buildConfiguration ?? "Release",
            executableName: launch?.runnable?.buildableReference?.buildableName ?? "",
            debugExecutable: launch?.selectedDebuggerIdentifier == XCScheme.defaultDebugger,
            arguments: (launch?.commandlineArguments?.arguments ?? []).map {
                SchemeArgument(name: $0.name, isEnabled: $0.enabled)
            },
            environmentVariables: (launch?.environmentVariables ?? []).map {
                SchemeEnvironmentVariable(key: $0.variable, value: $0.value, isEnabled: $0.enabled)
            },
            workingDirectory: launch?.customWorkingDirectory ?? "",
            useCustomWorkingDirectory: launch?.useCustomWorkingDirectory ?? false,
            testItems: testItems,
            revealArchiveInOrganizer: scheme.archiveAction?.revealArchiveInOrganizer ?? true
        )
    }

    private static func architecture(from value: XCScheme.BuildAction.Architectures?) -> SchemeArchitecture {
        guard let value else { return .target }
        switch value {
        case .matchRunDestination: return .match
        case .universal: return .universal
        case .useTargetSettings: return .target
        }
    }

    private static func architecture(from value: SchemeArchitecture) -> XCScheme.BuildAction.Architectures {
        switch value {
        case .match: .matchRunDestination
        case .universal: .universal
        case .target: .useTargetSettings
        }
    }

    static func draft(for target: SchemeTarget, in container: XcodeContainer) -> SchemeDraft {
        let configurations = Self.configurations(in: container)
        let isTest = target.productType.hasSuffix("unit-test") || target.productType.hasSuffix("ui-testing")
        let flags = SchemeBuildTarget(
            id: target.id,
            name: target.name,
            kind: target.kind,
            analyze: true,
            test: true,
            run: !isTest,
            profile: !isTest,
            archive: !isTest
        )
        var draft = SchemeDraft.placeholder
        draft.name = target.name
        draft.isPackage = false
        draft.isShared = true
        draft.configurations = configurations
        draft.targets = [flags]
        draft.availableTargets = Self.targets(in: container)
        draft.runConfiguration = "Debug"
        draft.testConfiguration = "Debug"
        draft.profileConfiguration = "Release"
        draft.analyzeConfiguration = "Debug"
        draft.archiveConfiguration = "Release"
        draft.executableName = target.productName
        return draft
    }

    static func write(_ draft: SchemeDraft, info: SchemeFileInfo?, in container: XcodeContainer) throws -> URL {
        let scheme: XCScheme
        let source: URL?
        if let info, let existing = try? XCScheme(path: Path(info.url.path)) {
            scheme = existing
            source = info.url
        } else {
            scheme = makeScheme(from: draft)
            source = nil
        }
        apply(draft, to: scheme)

        let destination = directory(for: draft, info: info, in: container)
            .appendingPathComponent(draft.name + ".xcscheme")
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let source, source.standardizedFileURL != destination.standardizedFileURL {
            try FileManager.default.moveItem(at: source, to: destination)
        }
        try scheme.write(path: Path(destination.path), override: true)
        return destination
    }

    private static func makeScheme(from draft: SchemeDraft) -> XCScheme {
        let reference = draft.targets.first.flatMap { referenceFor($0, draft: draft) }
        let entries = draft.targets.compactMap { target -> XCScheme.BuildAction.Entry? in
            guard let reference = referenceFor(target, draft: draft) else { return nil }
            return XCScheme.BuildAction.Entry(buildableReference: reference, buildFor: buildFor(target))
        }
        let buildAction = XCScheme.BuildAction(
            buildActionEntries: entries,
            parallelizeBuild: !draft.manualBuildOrder,
            buildImplicitDependencies: draft.findImplicitDependencies,
            buildArchitectures: architecture(from: draft.architecture)
        )
        let runnable = reference.map {
            XCScheme.BuildableProductRunnable(buildableReference: $0, runnableDebuggingMode: "0")
        }
        let arguments = XCScheme.CommandLineArguments(
            arguments: draft.arguments.map {
                XCScheme.CommandLineArguments.CommandLineArgument(name: $0.name, enabled: $0.isEnabled)
            }
        )
        let variables = draft.environmentVariables.map {
            XCScheme.EnvironmentVariable(variable: $0.key, value: $0.value, enabled: $0.isEnabled)
        }
        let launch = XCScheme.LaunchAction(
            runnable: runnable,
            buildConfiguration: draft.runConfiguration,
            macroExpansion: reference,
            customWorkingDirectory: draft.workingDirectory,
            useCustomWorkingDirectory: draft.useCustomWorkingDirectory,
            commandlineArguments: arguments,
            environmentVariables: variables
        )
        let test = XCScheme.TestAction(
            buildConfiguration: draft.testConfiguration,
            macroExpansion: reference,
            testables: draft.targets.filter { $0.test }.compactMap { target in
                guard let reference = referenceFor(target, draft: draft) else { return nil }
                return XCScheme.TestableReference(skipped: false, buildableReference: reference)
            }
        )
        let profile = XCScheme.ProfileAction(
            runnable: runnable,
            buildConfiguration: draft.profileConfiguration,
            macroExpansion: reference
        )
        let analyze = XCScheme.AnalyzeAction(buildConfiguration: draft.analyzeConfiguration)
        let archive = XCScheme.ArchiveAction(
            buildConfiguration: draft.archiveConfiguration,
            revealArchiveInOrganizer: draft.revealArchiveInOrganizer
        )
        return XCScheme(
            name: draft.name,
            lastUpgradeVersion: "2700",
            version: "1.7",
            buildAction: buildAction,
            testAction: test,
            launchAction: launch,
            profileAction: profile,
            analyzeAction: analyze,
            archiveAction: archive
        )
    }

    private static func apply(_ draft: SchemeDraft, to scheme: XCScheme) {
        scheme.name = draft.name
        scheme.buildAction?.buildActionEntries = draft.targets.compactMap { target in
            guard let reference = referenceFor(target, draft: draft) else { return nil }
            return XCScheme.BuildAction.Entry(buildableReference: reference, buildFor: buildFor(target))
        }
        scheme.buildAction?.parallelizeBuild = !draft.manualBuildOrder
        scheme.buildAction?.buildImplicitDependencies = draft.findImplicitDependencies
        scheme.buildAction?.buildArchitectures = architecture(from: draft.architecture)

        if let launch = scheme.launchAction {
            launch.buildConfiguration = draft.runConfiguration
            launch.selectedDebuggerIdentifier = draft.debugExecutable ? XCScheme.defaultDebugger : ""
            launch.selectedLauncherIdentifier = draft.debugExecutable ? XCScheme.defaultLauncher : ""
            launch.commandlineArguments = XCScheme.CommandLineArguments(
                arguments: draft.arguments.map {
                    XCScheme.CommandLineArguments.CommandLineArgument(name: $0.name, enabled: $0.isEnabled)
                }
            )
            launch.environmentVariables = draft.environmentVariables.map {
                XCScheme.EnvironmentVariable(variable: $0.key, value: $0.value, enabled: $0.isEnabled)
            }
            launch.customWorkingDirectory = draft.workingDirectory
            launch.useCustomWorkingDirectory = draft.useCustomWorkingDirectory
        }
        scheme.testAction?.buildConfiguration = draft.testConfiguration
        scheme.profileAction?.buildConfiguration = draft.profileConfiguration
        scheme.analyzeAction?.buildConfiguration = draft.analyzeConfiguration
        scheme.archiveAction?.buildConfiguration = draft.archiveConfiguration
        scheme.archiveAction?.revealArchiveInOrganizer = draft.revealArchiveInOrganizer
    }

    private static func referenceFor(_ target: SchemeBuildTarget, draft: SchemeDraft) -> XCScheme.BuildableReference? {
        guard let available = draft.availableTargets.first(where: { $0.id == target.id }) else { return nil }
        return XCScheme.BuildableReference(
            referencedContainer: available.referencedContainer,
            blueprintIdentifier: available.id,
            buildableName: available.productName,
            blueprintName: available.name
        )
    }

    private static func buildFor(_ target: SchemeBuildTarget) -> [XCScheme.BuildAction.Entry.BuildFor] {
        var flags: [XCScheme.BuildAction.Entry.BuildFor] = []
        if target.analyze { flags.append(.analyzing) }
        if target.test { flags.append(.testing) }
        if target.run { flags.append(.running) }
        if target.profile { flags.append(.profiling) }
        if target.archive { flags.append(.archiving) }
        return flags
    }

    private static func directory(
        for draft: SchemeDraft,
        info: SchemeFileInfo?,
        in container: XcodeContainer
    ) -> URL {
        let base: URL
        if info?.isPackage == true || container.kind == .swiftPackage {
            base = (info?.containerURL ?? container.url).appendingPathComponent(".swiftpm/xcode")
        } else {
            base = info?.containerURL ?? container.url
        }
        if draft.isShared {
            return base.appendingPathComponent("xcshareddata/xcschemes")
        }
        return base.appendingPathComponent("xcuserdata/" + currentUser + ".xcuserdatad/xcschemes")
    }

    static func duplicate(_ info: SchemeFileInfo, in container: XcodeContainer) throws -> URL {
        guard var draft = draft(for: info, in: container) else {
            throw SchemeFileServiceError.unreadableScheme(info.name)
        }
        let existing = Set(schemeFiles(for: container, names: [], kinds: [:]).map(\.name))
        var name = info.name + " copy"
        var suffix = 2
        while existing.contains(name) {
            name = info.name + " copy \(suffix)"
            suffix += 1
        }
        draft.name = name
        return try write(draft, info: nil, in: container)
    }

    static func delete(_ info: SchemeFileInfo) throws {
        let manager = FileManager.default
        let trash: URL
        if let url = try? manager.url(for: .trashDirectory, in: .userDomainMask, appropriateFor: nil, create: false) {
            trash = url
        } else {
            trash = manager.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")
        }
        try manager.createDirectory(at: trash, withIntermediateDirectories: true)
        var resulting: NSURL?
        try manager.trashItem(at: info.url, resultingItemURL: &resulting)
    }

    static func autocreateEnabled(for container: XcodeContainer) -> Bool {
        guard let settingsPath = workspaceSettingsPath(for: container) else { return true }
        let settings = try? WorkspaceSettings.at(path: Path(settingsPath.path))
        return settings?.autoCreateSchemes ?? true
    }

    static func setAutocreate(_ enabled: Bool, for container: XcodeContainer) throws {
        guard let settingsPath = workspaceSettingsPath(for: container) else { return }
        let settings = (try? WorkspaceSettings.at(path: Path(settingsPath.path))) ?? WorkspaceSettings()
        settings.autoCreateSchemes = enabled
        try settings.write(path: Path(settingsPath.path), override: true)
    }

    private static func workspaceSettingsPath(for container: XcodeContainer) -> URL? {
        switch container.kind {
        case .swiftPackage:
            return nil
        case .project:
            return container.url.appendingPathComponent("project.xcworkspace/xcshareddata/WorkspaceSettings.xcsettings")
        case .workspace:
            return container.url.appendingPathComponent("xcshareddata/WorkspaceSettings.xcsettings")
        }
    }

    static func createMissingSchemes(for container: XcodeContainer) throws -> [String] {
        let existing = Set(targets(in: container).map(\.name))
        let names = schemeFiles(for: container, names: [], kinds: [:]).map(\.name)
        var created: [String] = []
        for target in targets(in: container) where canAutocreate(target.productType) {
            guard !existing.isEmpty else { break }
            guard !names.contains(target.name) else { continue }
            let draft = Self.draft(for: target, in: container)
            _ = try write(draft, info: nil, in: container)
            created.append(target.name)
        }
        return created
    }

    private static func canAutocreate(_ productType: String) -> Bool {
        switch productType {
        case PBXProductType.application.rawValue,
             PBXProductType.messagesApplication.rawValue,
             PBXProductType.onDemandInstallCapableApplication.rawValue,
             PBXProductType.framework.rawValue,
             PBXProductType.staticFramework.rawValue,
             PBXProductType.xcFramework.rawValue,
             PBXProductType.staticLibrary.rawValue,
             PBXProductType.dynamicLibrary.rawValue,
             PBXProductType.commandLineTool.rawValue:
            true
        default:
            false
        }
    }

    static func setShown(_ name: String, shown: Bool, for container: XcodeContainer) throws {
        for path in schemeManagementPaths(for: container) {
            var management = (try? XCSchemeManagement(path: Path(path.path))) ?? XCSchemeManagement()
            var states = management.schemeUserState ?? []
            let key = name + ".xcscheme"
            if let index = states.firstIndex(where: { $0.name == key }) {
                states[index].isShown = shown
            } else {
                states.append(XCSchemeManagement.UserStateScheme(name: key, isShown: shown))
            }
            management.schemeUserState = states
            try management.write(path: Path(path.path), override: true)
        }
    }

    private static func schemeManagementPaths(for container: XcodeContainer) -> [URL] {
        let suffix = "xcuserdata/" + currentUser + ".xcuserdatad/xcschemes/xcschememanagement.plist"
        let manager = FileManager.default
        var result: [URL] = []
        func add(_ base: URL) {
            let path = base.appendingPathComponent(suffix)
            if manager.fileExists(atPath: path.path) { result.append(path) }
        }
        if container.kind == .swiftPackage {
            add(container.url.appendingPathComponent(".swiftpm/xcode"))
        } else {
            if container.kind == .workspace { add(container.url) }
            for project in ProjectSigningInfo.projects(in: container) {
                add(project)
                for package in localPackages(in: project) {
                    add(package.appendingPathComponent(".swiftpm/xcode"))
                }
            }
        }
        return result
    }

    static func revealInFinder(_ info: SchemeFileInfo) {
        NSWorkspace.shared.activateFileViewerSelecting([info.url])
    }

    struct LaunchOptions: Sendable {
        let arguments: [String]
        let environmentVariables: [String: String]
        let workingDirectory: URL?

        static let empty = LaunchOptions(arguments: [], environmentVariables: [:], workingDirectory: nil)
    }

    static func launchOptions(
        for schemeName: String,
        kinds: [String: SchemeKind] = [:],
        in container: XcodeContainer
    ) -> LaunchOptions {
        guard let info = schemeFiles(for: container, names: [schemeName], kinds: kinds).first,
              let scheme = try? XCScheme(path: Path(info.url.path)),
              let launch = scheme.launchAction else {
            return .empty
        }
        let arguments = (launch.commandlineArguments?.arguments ?? [])
            .filter { $0.enabled && !$0.name.isEmpty }
            .map(\.name)
        var environment: [String: String] = [:]
        for variable in launch.environmentVariables ?? [] where variable.enabled && !variable.variable.isEmpty {
            environment[variable.variable] = variable.value
        }
        let workingDirectory: URL?
        if launch.useCustomWorkingDirectory,
           let raw = launch.customWorkingDirectory?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty {
            let expanded = (raw as NSString).expandingTildeInPath
            if expanded.hasPrefix("/") {
                workingDirectory = URL(fileURLWithPath: expanded, isDirectory: true)
            } else {
                let base = container.workingDirectory ?? container.url.deletingLastPathComponent()
                workingDirectory = base
                    .appendingPathComponent(expanded, isDirectory: true)
                    .standardizedFileURL
            }
        } else {
            workingDirectory = nil
        }
        return LaunchOptions(
            arguments: arguments,
            environmentVariables: environment,
            workingDirectory: workingDirectory
        )
    }
}
