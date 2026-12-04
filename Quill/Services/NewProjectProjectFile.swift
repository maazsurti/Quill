import Foundation
import PathKit
import XcodeProj

struct NewProjectProjectFile: Sendable {
    let configuration: NewProjectConfiguration
    let targets: DeploymentTargets

    init(configuration: NewProjectConfiguration) {
        self.configuration = configuration
        self.targets = DeploymentTargets.current()
    }

    func write(at root: URL) throws {
        let projectPath = root.appendingPathComponent("\(configuration.name).xcodeproj", isDirectory: true)
        let project = try makeProject()
        let xcodeproj = XcodeProj(workspace: XCWorkspace(), pbxproj: project)
        try xcodeproj.write(path: Path(projectPath.path), override: true)
        try writeSchemes(project: project, root: projectPath)
    }

    private var bundleIdentifier: String { configuration.bundleIdentifier }
    private var platform: NewProjectPlatform { configuration.platform }

    private struct ConfigurationSet {
        let list: XCConfigurationList
        let configurations: [XCBuildConfiguration]
    }

    private func makeConfigurations(_ settings: BuildSettings) -> ConfigurationSet {
        let debug = XCBuildConfiguration(name: "Debug", buildSettings: settings)
        let release = XCBuildConfiguration(name: "Release", buildSettings: settings)
        let list = XCConfigurationList(buildConfigurations: [debug, release], defaultConfigurationName: "Debug")
        return ConfigurationSet(list: list, configurations: [debug, release])
    }

    private func makeProject() throws -> PBXProj {
        var objects: [PBXObject] = []

        let productsGroup = PBXGroup(children: [], sourceTree: .group, name: "Products")
        let mainGroup = PBXGroup(children: [], sourceTree: .group)

        let projectConfigurations = makeConfigurations(projectSettings(debug: true))
        let projectRelease = XCBuildConfiguration(name: "Release", buildSettings: projectSettings(debug: false))
        let projectConfigurationList = XCConfigurationList(
            buildConfigurations: [projectConfigurations.configurations[0], projectRelease],
            defaultConfigurationName: "Debug"
        )

        let project = PBXProject(
            name: configuration.name,
            buildConfigurationList: projectConfigurationList,
            compatibilityVersion: nil,
            preferredProjectObjectVersion: 77,
            minimizedProjectReferenceProxies: 1,
            mainGroup: mainGroup,
            developmentRegion: "en",
            knownRegions: ["Base", "en"],
            productsGroup: productsGroup,
            attributes: ["BuildIndependentTargetsInParallel": .string("YES")]
        )

        objects.append(contentsOf: [
            project, mainGroup, productsGroup, projectConfigurationList,
            projectConfigurations.configurations[0], projectRelease,
        ])

        var allTargets: [PBXNativeTarget] = []
        var targetAttributes: [PBXTarget: [String: ProjectAttribute]] = [:]

        let appGroup = PBXFileSystemSynchronizedRootGroup(sourceTree: .group, path: configuration.name)
        mainGroup.children.append(appGroup)


        let appConfigurations = makeConfigurations(appSettings)
        let appProduct = PBXFileReference(
            sourceTree: .buildProductsDir,
            explicitFileType: configuration.template == .framework ? "wrapper.framework" : "wrapper.application",
            path: productFileName,
            includeInIndex: false
        )
        let sourcesPhase = PBXSourcesBuildPhase()
        let frameworksPhase = PBXFrameworksBuildPhase()
        let resourcesPhase = PBXResourcesBuildPhase()
        let appBuildPhases: [PBXBuildPhase] = [sourcesPhase, frameworksPhase, resourcesPhase]

        let appTarget = PBXNativeTarget(
            name: targetName,
            buildConfigurationList: appConfigurations.list,
            buildPhases: appBuildPhases,
            productName: targetName,
            product: appProduct,
            productType: configuration.template == .framework ? .framework : .application
        )
        appTarget.fileSystemSynchronizedGroups = [appGroup]

        allTargets.append(appTarget)
        targetAttributes[appTarget] = ["ProvisioningStyle": .string("Automatic")]
        productsGroup.children.append(appProduct)
        objects.append(contentsOf: [appGroup, appTarget, appProduct, appConfigurations.list])
        objects.append(contentsOf: appConfigurations.configurations)
        objects.append(contentsOf: appBuildPhases)

        for testTarget in makeTestTargets(host: appTarget, mainGroup: mainGroup, productsGroup: productsGroup) {
            allTargets.append(testTarget.target)
            targetAttributes[testTarget.target] = ["ProvisioningStyle": .string("Automatic")]
            productsGroup.children.append(testTarget.product)
            objects.append(contentsOf: [testTarget.group, testTarget.target, testTarget.product, testTarget.configurations.list])
            objects.append(contentsOf: testTarget.configurations.configurations)
            objects.append(contentsOf: testTarget.buildPhases)
        }

        project.targets = allTargets
        project.targetAttributes = targetAttributes

        return PBXProj(rootObject: project, objectVersion: 77, archiveVersion: 1, objects: objects)
    }

    private struct TestTarget {
        let group: PBXFileSystemSynchronizedRootGroup
        let target: PBXNativeTarget
        let product: PBXFileReference
        let configurations: ConfigurationSet
        let buildPhases: [PBXBuildPhase]
    }

    private func makeTestTargets(
        host: PBXNativeTarget,
        mainGroup: PBXGroup,
        productsGroup: PBXGroup
    ) -> [TestTarget] {
        guard configuration.testingResolved != .none else { return [] }
        var result: [TestTarget] = []
        let framework = configuration.template == .framework

        result.append(makeTestTarget(
            name: "\(configuration.name)Tests",
            productType: .unitTestBundle,
            testHost: framework ? nil : (targetName, host),
            mainGroup: mainGroup
        ))

        if !framework, configuration.platform.supportsUITests {
            result.append(makeTestTarget(
                name: "\(configuration.name)UITests",
                productType: .uiTestBundle,
                testHost: nil,
                mainGroup: mainGroup
            ))
        }
        return result
    }

    private func makeTestTarget(
        name: String,
        productType: PBXProductType,
        testHost: (String, PBXNativeTarget)?,
        mainGroup: PBXGroup
    ) -> TestTarget {
        let group = PBXFileSystemSynchronizedRootGroup(sourceTree: .group, path: name)
        mainGroup.children.append(group)

        let product = PBXFileReference(
            sourceTree: .buildProductsDir,
            explicitFileType: "wrapper.cfbundle",
            path: "\(name).xctest",
            includeInIndex: false
        )

        var settings = testSettings(name: name, productType: productType)
        if let testHost {
            let name = testHost.0
            let applePath = "$(BUILT_PRODUCTS_DIR)/\(name).app/\(name)"
            settings["TEST_HOST"] = .string(applePath)
            settings["BUNDLE_LOADER"] = .string("$(TEST_HOST)")
            if platform == .macOS {
                settings["TEST_HOST"] = .string("$(BUILT_PRODUCTS_DIR)/\(name).app/Contents/MacOS/\(name)")
            } else if platform == .multiplatform {
                let macPath = "$(BUILT_PRODUCTS_DIR)/\(name).app/Contents/MacOS/\(name)"
                settings["TEST_HOST[sdk=macosx*]"] = .string(macPath)
                settings["BUNDLE_LOADER[sdk=macosx*]"] = .string(macPath)
                settings["TEST_HOST[sdk=iphoneos*]"] = .string(applePath)
                settings["TEST_HOST[sdk=iphonesimulator*]"] = .string(applePath)
            }
        }

        let configurations = makeConfigurations(settings)
        let buildPhases: [PBXBuildPhase] = [
            PBXSourcesBuildPhase(), PBXFrameworksBuildPhase(), PBXResourcesBuildPhase(),
        ]
        let target = PBXNativeTarget(
            name: name,
            buildConfigurationList: configurations.list,
            buildPhases: buildPhases,
            productName: name,
            product: product,
            productType: productType
        )
        target.fileSystemSynchronizedGroups = [group]
        return TestTarget(
            group: group,
            target: target,
            product: product,
            configurations: configurations,
            buildPhases: buildPhases
        )
    }

    private var targetName: String { configuration.name }

    private var productFileName: String {
        configuration.template == .framework ? "\(targetName).framework" : "\(targetName).app"
    }

    private func projectSettings(debug: Bool) -> BuildSettings {
        var settings: BuildSettings = [
            "ALWAYS_SEARCH_USER_PATHS": .string("NO"),
            "CLANG_ENABLE_MODULES": .string("YES"),
            "CLANG_ENABLE_OBJC_ARC": .string("YES"),
            "COPY_PHASE_STRIP": .string("NO"),
            "ENABLE_STRICT_OBJC_MSGSEND": .string("YES"),
            "GCC_C_LANGUAGE_STANDARD": .string("gnu17"),
            "GCC_NO_COMMON_BLOCKS": .string("YES"),
            "MTL_FAST_MATH": .string("YES"),
            "SDKROOT": .string(platform.sdkroot),
            "SWIFT_VERSION": .string("6.0"),
            platform.deploymentKey: .string(targets.version(for: platform)),
        ]
        if debug {
            settings["DEBUG_INFORMATION_FORMAT"] = .string("dwarf")
            settings["ENABLE_TESTABILITY"] = .string("YES")
            settings["GCC_OPTIMIZATION_LEVEL"] = .string("0")
            settings["GCC_PREPROCESSOR_DEFINITIONS"] = .array(["$(inherited)", "DEBUG=1"])
            settings["MTL_ENABLE_DEBUG_INFO"] = .string("INCLUDE_SOURCE")
            settings["ONLY_ACTIVE_ARCH"] = .string("YES")
            settings["SWIFT_ACTIVE_COMPILATION_CONDITIONS"] = .string("DEBUG")
            settings["SWIFT_OPTIMIZATION_LEVEL"] = .string("-Onone")
        } else {
            settings["DEBUG_INFORMATION_FORMAT"] = .string("dwarf-with-dsym")
            settings["ENABLE_NS_ASSERTIONS"] = .string("NO")
            settings["MTL_ENABLE_DEBUG_INFO"] = .string("NO")
            settings["SWIFT_COMPILATION_MODE"] = .string("wholemodule")
            settings["SWIFT_OPTIMIZATION_LEVEL"] = .string("-O")
            settings["VALIDATE_PRODUCT"] = .string("YES")
        }
        return settings
    }

    private var appSettings: BuildSettings {
        var settings: BuildSettings = [
            "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": .string("AccentColor"),
            "CODE_SIGN_STYLE": .string("Automatic"),
            "CURRENT_PROJECT_VERSION": .string("1"),
            "GENERATE_INFOPLIST_FILE": .string("YES"),
            "MARKETING_VERSION": .string("1.0"),
            "PRODUCT_BUNDLE_IDENTIFIER": .string(bundleIdentifier),
            "PRODUCT_NAME": .string("$(TARGET_NAME)"),
            "SDKROOT": .string(platform.sdkroot),
            "SUPPORTED_PLATFORMS": .string(platform.supportedPlatforms),
            "SWIFT_VERSION": .string("6.0"),
            platform.deploymentKey: .string(targets.version(for: platform)),
        ]
        if let team = configuration.teamIdentifier {
            settings["DEVELOPMENT_TEAM"] = .string(team)
        }

        switch configuration.template {
        case .framework:
            settings["DEFINES_MODULE"] = .string("YES")
            settings["SKIP_INSTALL"] = .string("YES")
            settings["LD_RUNPATH_SEARCH_PATHS"] = .array(["$(inherited)", "@executable_path/../Frameworks", "@loader_path/Frameworks"])
        case .app, .package:
            settings["ENABLE_PREVIEWS"] = .string("YES")
            settings["SWIFT_EMIT_LOC_STRINGS"] = .string("YES")
            settings["ASSETCATALOG_COMPILER_APPICON_NAME"] = .string(iconName)
            settings["INFOPLIST_KEY_CFBundleDisplayName"] = .string(configuration.name)
            if configuration.interfaceResolved == .uiKit {
                settings["INFOPLIST_FILE"] = .string("Info.plist")
            }
            settings["LD_RUNPATH_SEARCH_PATHS"] = .array(["$(inherited)", "@executable_path/../Frameworks"])
            if platform == .macOS || platform == .multiplatform {
                settings["ENABLE_APP_SANDBOX"] = .string("YES")
                settings["ENABLE_USER_SELECTED_FILES"] = .string("readonly")
            }
            if let families = deviceFamilies {
                settings["TARGETED_DEVICE_FAMILY"] = .string(families)
            }
            switch platform {
            case .multiplatform:
                settings["INFOPLIST_KEY_UILaunchScreen_Generation"] = .string("YES")
                settings["INFOPLIST_KEY_UIApplicationSceneManifest_Generation"] = .string("YES")
                settings["INFOPLIST_KEY_UIApplicationSupportsIndirectInputEvents"] = .string("YES")
                settings["INFOPLIST_KEY_UISupportedInterfaceOrientations_iPhone"] = .string("UIInterfaceOrientationPortrait UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight")
                settings["INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad"] = .string("UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight")
                settings["INFOPLIST_KEY_NSHumanReadableCopyright"] = .string("")
            case .iOS:
                settings["INFOPLIST_KEY_UILaunchScreen_Generation"] = .string("YES")
                if configuration.interfaceResolved != .uiKit {
                    settings["INFOPLIST_KEY_UIApplicationSceneManifest_Generation"] = .string("YES")
                }
                settings["INFOPLIST_KEY_UIApplicationSupportsIndirectInputEvents"] = .string("YES")
                settings["INFOPLIST_KEY_UISupportedInterfaceOrientations_iPhone"] = .string("UIInterfaceOrientationPortrait UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight")
                if configuration.deviceFamily != .iPhone {
                    settings["INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad"] = .string("UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight")
                }
            case .macOS:
                settings["COMBINE_HIDPI_IMAGES"] = .string("YES")
                settings["INFOPLIST_KEY_NSHumanReadableCopyright"] = .string("")
            case .watchOS:
                settings["INFOPLIST_KEY_UISupportedInterfaceOrientations"] = .string("UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown")
                settings["INFOPLIST_KEY_WKWatchOnly"] = .string("YES")
                settings["SKIP_INSTALL"] = .string("YES")
            case .tvOS:
                settings["INFOPLIST_KEY_UIUserInterfaceStyle"] = .string("Automatic")
            case .visionOS:
                settings["INFOPLIST_KEY_UIApplicationSceneManifest_Generation"] = .string("YES")
            }
        }
        return settings
    }

    private var iconName: String {
        platform.appIconArtwork.assetName
    }

    private var deviceFamilies: String? {
        platform == .iOS ? configuration.deviceFamily.rawValue : platform.deviceFamilies
    }

    private func testSettings(name: String, productType: PBXProductType) -> BuildSettings {
        var settings: BuildSettings = [
            "CODE_SIGN_STYLE": .string("Automatic"),
            "CURRENT_PROJECT_VERSION": .string("1"),
            "GENERATE_INFOPLIST_FILE": .string("YES"),
            "MARKETING_VERSION": .string("1.0"),
            "PRODUCT_BUNDLE_IDENTIFIER": .string("\(bundleIdentifier).\(name)"),
            "PRODUCT_NAME": .string("$(TARGET_NAME)"),
            "SDKROOT": .string(platform.sdkroot),
            "STRING_CATALOG_GENERATE_SYMBOLS": .string("NO"),
            "SUPPORTED_PLATFORMS": .string(platform.supportedPlatforms),
            "SWIFT_EMIT_LOC_STRINGS": .string("NO"),
            "SWIFT_VERSION": .string("6.0"),
            platform.deploymentKey: .string(targets.version(for: platform)),
        ]
        if let team = configuration.teamIdentifier {
            settings["DEVELOPMENT_TEAM"] = .string(team)
        }
        if productType == .uiTestBundle {
            settings["TEST_TARGET_NAME"] = .string(targetName)
        }
        return settings
    }

    private func writeSchemes(project: PBXProj, root: URL) throws {
        guard let rootObject = project.rootObject,
              let appTarget = rootObject.targets.first(where: {
                  $0.productType == .application || $0.productType == .framework
              })
        else { return }

        let container = "container:\(configuration.name).xcodeproj"
        let appReference = XCScheme.BuildableReference(
            referencedContainer: container,
            blueprint: appTarget,
            buildableName: productFileName,
            blueprintName: appTarget.name
        )

        let testTargets = rootObject.targets.filter {
            $0.productType == .unitTestBundle || $0.productType == .uiTestBundle
        }
        let testReferences = testTargets.map { target in
            XCScheme.BuildableReference(
                referencedContainer: container,
                blueprint: target,
                buildableName: "\(target.name).xctest",
                blueprintName: target.name
            )
        }

        var entries = [
            XCScheme.BuildAction.Entry(
                buildableReference: appReference,
                buildFor: [.running, .testing, .profiling, .archiving, .analyzing]
            ),
        ]
        for reference in testReferences {
            entries.append(XCScheme.BuildAction.Entry(buildableReference: reference, buildFor: [.testing, .analyzing]))
        }

        let scheme = XCScheme(
            name: configuration.name,
            lastUpgradeVersion: "2720",
            version: "1.7",
            buildAction: XCScheme.BuildAction(
                buildActionEntries: entries,
                parallelizeBuild: true,
                buildImplicitDependencies: true
            ),
            testAction: XCScheme.TestAction(
                buildConfiguration: "Debug",
                macroExpansion: appReference,
                testables: testReferences.map { XCScheme.TestableReference(skipped: false, buildableReference: $0) }
            ),
            launchAction: XCScheme.LaunchAction(
                runnable: XCScheme.BuildableProductRunnable(buildableReference: appReference),
                buildConfiguration: "Debug"
            ),
            profileAction: XCScheme.ProfileAction(
                runnable: XCScheme.BuildableProductRunnable(buildableReference: appReference),
                buildConfiguration: "Release"
            ),
            analyzeAction: XCScheme.AnalyzeAction(buildConfiguration: "Debug"),
            archiveAction: XCScheme.ArchiveAction(buildConfiguration: "Release", revealArchiveInOrganizer: true)
        )

        let directory = root.appendingPathComponent("xcshareddata/xcschemes", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try scheme.write(path: Path(directory.appendingPathComponent("\(configuration.name).xcscheme").path), override: true)
    }
}
