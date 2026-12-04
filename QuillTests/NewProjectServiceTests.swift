import Foundation
import Testing
import XcodeProj

@MainActor
struct NewProjectServiceTests {
    @Test func acceptsSimpleIdentifierNames() {
        #expect(NewProjectService.isValidName("QuillApp"))
        #expect(NewProjectService.isValidName("A"))
        #expect(NewProjectService.isValidName("App_2"))
    }

    @Test func rejectsNamesThatAreNotIdentifiers() {
        #expect(NewProjectService.isValidName("") == false)
        #expect(NewProjectService.isValidName("2App") == false)
        #expect(NewProjectService.isValidName("_App") == false)
        #expect(NewProjectService.isValidName("My App") == false)
        #expect(NewProjectService.isValidName("App-2") == false)
        #expect(NewProjectService.isValidName("Appé") == false)
    }

    @Test func createsProject() throws {
        let destination = try Fixtures.tempDirectory()
        let project = try create(name: "SampleApp", organization: "app.sample", in: destination)

        #expect(project.lastPathComponent == "SampleApp.xcodeproj")
        #expect(project.pathExtension == "xcodeproj")
        #expect(FileManager.default.fileExists(atPath: project.path))

        let root = project.deletingLastPathComponent()
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("SampleApp.xcodeproj/project.pbxproj").path))

        let appSource = root.appendingPathComponent("SampleApp/App.swift")
        let source = try String(contentsOf: appSource, encoding: .utf8)
        #expect(source.contains("SampleApp"))
        #expect(source.contains("__NAME__") == false)

        let pbx = try String(
            contentsOf: root.appendingPathComponent("SampleApp.xcodeproj/project.pbxproj"),
            encoding: .utf8
        )
        #expect(pbx.contains("app.sample.SampleApp"))
        #expect(pbx.contains("__ORG__") == false)
        #expect(pbx.contains("__NAME__") == false)
    }

    @Test func refusesAnExistingDestination() throws {
        let destination = try Fixtures.tempDirectory()
        _ = try create(name: "Twice", organization: "app.sample", in: destination)

        #expect(throws: NewProjectError.self) {
            _ = try create(name: "Twice", organization: "app.sample", in: destination)
        }
    }

    @Test func refusesInvalidNamesAndOrganizations() throws {
        let destination = try Fixtures.tempDirectory()

        #expect(throws: NewProjectError.self) {
            _ = try create(name: "1Bad", organization: "app.sample", in: destination)
        }
        #expect(throws: NewProjectError.self) {
            _ = try create(name: "Good", organization: "app sample", in: destination)
        }
    }

    @Test func refusesAMissingLocation() throws {
        let destination = try Fixtures.tempDirectory().appendingPathComponent("NotHere", isDirectory: true)

        #expect(throws: NewProjectError.self) {
            _ = try create(name: "Sample", organization: "app.sample", in: destination)
        }
    }

    @Test func writesResolvableBuildPhases() throws {
        let destination = try Fixtures.tempDirectory()
        let projectURL = try NewProjectService().create(
            NewProjectConfiguration(
                platform: .iOS,
                template: .app,
                name: "PhaseApp",
                organizationIdentifier: "app.sample",
                teamIdentifier: nil,
                deviceFamily: .universal,
                testing: .xctest,
                storage: .none,
                location: destination,
                createGitRepository: false
            )
        ).projectURL

        let pbxURL = projectURL.appendingPathComponent("project.pbxproj")
        let pbx = try String(contentsOf: pbxURL, encoding: .utf8)
        #expect(pbx.contains("TEMP_") == false)

        let parsed = try PBXProj(data: Data(contentsOf: pbxURL))
        let targets = try #require(parsed.rootObject?.targets)
        #expect(targets.count == 3)
        for target in targets {
            let phases = target.buildPhases
            #expect(phases.count == 3)
            #expect(phases.contains { $0 is PBXSourcesBuildPhase })
            #expect(phases.contains { $0 is PBXFrameworksBuildPhase })
            #expect(phases.contains { $0 is PBXResourcesBuildPhase })
        }
    }

    @Test func uiKitIOSAppWritesProgrammaticSources() throws {
        let destination = try Fixtures.tempDirectory()
        let project = try create(
            name: "UIKitSample",
            organization: "app.sample",
            in: destination,
            interface: .uiKit
        )
        let root = project.deletingLastPathComponent()
        let sources = root.appendingPathComponent("UIKitSample", isDirectory: true)

        for file in ["AppDelegate.swift", "SceneDelegate.swift", "ViewController.swift", "Info.plist"] {
            #expect(FileManager.default.fileExists(atPath: sources.appendingPathComponent(file).path))
        }
        #expect(!FileManager.default.fileExists(atPath: sources.appendingPathComponent("App.swift").path))

        let appDelegate = try String(contentsOf: sources.appendingPathComponent("AppDelegate.swift"), encoding: .utf8)
        #expect(appDelegate.contains("@main"))
        #expect(appDelegate.contains("configuration.delegateClass = SceneDelegate.self"))
        let sceneDelegate = try String(contentsOf: sources.appendingPathComponent("SceneDelegate.swift"), encoding: .utf8)
        #expect(sceneDelegate.contains("UIWindow(windowScene: windowScene)"))
        #expect(sceneDelegate.contains("rootViewController = ViewController()"))
        let viewController = try String(contentsOf: sources.appendingPathComponent("ViewController.swift"), encoding: .utf8)
        #expect(viewController.contains("Hello, world!"))
        #expect(viewController.contains("centerXAnchor.constraint(equalTo: view.centerXAnchor)"))

        let paths = try FileManager.default.subpathsOfDirectory(atPath: root.path)
        #expect(paths.contains { $0.hasSuffix(".storyboard") } == false)
    }

    @Test func uiKitPlistNamesSceneDelegateWithoutStoryboardKeys() throws {
        let destination = try Fixtures.tempDirectory()
        let project = try create(
            name: "SceneApp",
            organization: "app.sample",
            in: destination,
            interface: .uiKit
        )
        let root = project.deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("SceneApp/Info.plist"))
        guard let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else {
            Issue.record("Info.plist is not a dictionary")
            return
        }
        guard let manifest = plist["UIApplicationSceneManifest"] as? [String: Any],
              let configurations = manifest["UISceneConfigurations"] as? [String: Any],
              let scenes = configurations["UIWindowSceneSessionRoleApplication"] as? [[String: Any]],
              let scene = scenes.first
        else {
            Issue.record("Info.plist has no application window scene configuration")
            return
        }

        #expect(manifest["UIApplicationSupportsMultipleScenes"] as? Bool == false)
        #expect(scene["UISceneDelegateClassName"] as? String == "$(PRODUCT_MODULE_NAME).SceneDelegate")
        #expect((plist["UILaunchScreen"] as? [String: Any])?.isEmpty == true)
        #expect(plist["UISceneStoryboardFile"] == nil)
        #expect(plist["UIMainStoryboardFile"] == nil)
        #expect(plist["UILaunchStoryboardName"] == nil)
        #expect(scene["UISceneStoryboardFile"] == nil)

        let pbx = try String(contentsOf: project.appendingPathComponent("project.pbxproj"), encoding: .utf8)
        #expect(pbx.contains("INFOPLIST_FILE = SceneApp/Info.plist;"))
        #expect(pbx.contains("INFOPLIST_KEY_UIApplicationSceneManifest_Generation") == false)
    }

    @Test func interfaceAvailabilityMatchesXcode() {
        #expect(NewProjectInterface.available(for: .iOS, template: .app) == [.swiftUI, .uiKit])
        #expect(NewProjectInterface.available(for: .tvOS, template: .app) == [.swiftUI, .uiKit])
        #expect(NewProjectInterface.available(for: .macOS, template: .app) == [.swiftUI])
        #expect(NewProjectInterface.available(for: .watchOS, template: .app) == [.swiftUI])
        #expect(NewProjectInterface.available(for: .visionOS, template: .app) == [.swiftUI])
        #expect(NewProjectInterface.available(for: .multiplatform, template: .app) == [.swiftUI])
        #expect(NewProjectInterface.available(for: .iOS, template: .framework) == [.swiftUI])
        #expect(NewProjectInterface.available(for: .iOS, template: .package) == [.swiftUI])
        #expect(NewProjectInterface.swiftUI.title == "SwiftUI")
        #expect(NewProjectInterface.uiKit.title == "UIKit")
    }

    @Test func unsupportedInterfaceFallsBackToSwiftUI() throws {
        let destination = try Fixtures.tempDirectory()
        let project = try create(
            name: "FallbackApp",
            organization: "app.sample",
            in: destination,
            platform: .macOS,
            interface: .uiKit
        )
        let root = project.deletingLastPathComponent()
        let sources = root.appendingPathComponent("FallbackApp", isDirectory: true)
        #expect(FileManager.default.fileExists(atPath: sources.appendingPathComponent("App.swift").path))
        #expect(!FileManager.default.fileExists(atPath: sources.appendingPathComponent("AppDelegate.swift").path))
        let pbx = try String(contentsOf: project.appendingPathComponent("project.pbxproj"), encoding: .utf8)
        #expect(pbx.contains("INFOPLIST_FILE = FallbackApp/Info.plist;") == false)
    }

    @Test func uiKitAppKeepsTestTargets() throws {
        let destination = try Fixtures.tempDirectory()
        let project = try create(
            name: "TestedUIKit",
            organization: "app.sample",
            in: destination,
            interface: .uiKit,
            testing: .swiftTesting
        )
        let root = project.deletingLastPathComponent()
        let unit = try String(
            contentsOf: root.appendingPathComponent("TestedUIKitTests/TestedUIKitTests.swift"),
            encoding: .utf8
        )
        let ui = try String(
            contentsOf: root.appendingPathComponent("TestedUIKitUITests/TestedUIKitUITests.swift"),
            encoding: .utf8
        )
        #expect(unit.contains("import Testing"))
        #expect(unit.contains("_ = ViewController()"))
        #expect(ui.contains("XCUIApplication"))
        let pbx = try String(contentsOf: project.appendingPathComponent("project.pbxproj"), encoding: .utf8)
        #expect(pbx.contains("TestedUIKitTests"))
        #expect(pbx.contains("TestedUIKitUITests"))
    }
    @Test func swiftDataViewControllerMatchesPlatform() throws {
        let destination = try Fixtures.tempDirectory()
        let tvProject = try create(
            name: "TVDataApp",
            organization: "app.sample",
            in: destination,
            platform: .tvOS,
            interface: .uiKit,
            storage: .swiftData
        )
        let tvSources = tvProject.deletingLastPathComponent().appendingPathComponent("TVDataApp", isDirectory: true)
        let tvController = try String(
            contentsOf: tvSources.appendingPathComponent("ViewController.swift"),
            encoding: .utf8
        )
        #expect(tvController.contains("style: .grouped"))
        #expect(tvController.contains("view.backgroundColor = .black"))
        #expect(tvController.contains("commit editingStyle") == false)

        let iosProject = try create(
            name: "IOSDataApp",
            organization: "app.sample",
            in: destination,
            interface: .uiKit,
            storage: .swiftData
        )
        let iosSources = iosProject.deletingLastPathComponent().appendingPathComponent("IOSDataApp", isDirectory: true)
        let iosController = try String(
            contentsOf: iosSources.appendingPathComponent("ViewController.swift"),
            encoding: .utf8
        )
        #expect(iosController.contains("style: .insetGrouped"))
        #expect(iosController.contains("view.backgroundColor = .systemBackground"))
    }
    private func create(
        name: String,
        organization: String,
        in destination: URL,
        platform: NewProjectPlatform = .iOS,
        template: NewProjectTemplateKind = .app,
        interface: NewProjectInterface = .swiftUI,
        testing: TestingSystem = .none,
        storage: StorageStyle = .none
    ) throws -> URL {
        try NewProjectService()
            .create(
                NewProjectConfiguration(
                    platform: platform,
                    template: template,
                    name: name,
                    organizationIdentifier: organization,
                    teamIdentifier: nil,
                    deviceFamily: .universal,
                    interface: interface,
                    testing: testing,
                    storage: storage,
                    location: destination,
                    createGitRepository: false
                )
            )
            .projectURL
    }
}

enum FixtureError: Error {
    case missingTemplate
}
