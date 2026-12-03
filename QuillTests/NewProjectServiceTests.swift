import Foundation
import Testing

enum FixtureError: Error {
    case missingTemplate
}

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

    @Test func createsAnIOSProjectWithSyncedFolders() throws {
        let destination = try Fixtures.tempDirectory()
        let project = try create(name: "SampleApp", in: destination)

        #expect(project.lastPathComponent == "SampleApp.xcodeproj")
        #expect(FileManager.default.fileExists(atPath: project.path))

        let root = project.deletingLastPathComponent()
        let pbx = try String(
            contentsOf: root.appendingPathComponent("SampleApp.xcodeproj/project.pbxproj"),
            encoding: .utf8
        )
        #expect(pbx.contains("objectVersion = 77"))
        #expect(pbx.contains("PBXFileSystemSynchronizedRootGroup"))
        #expect(pbx.contains("app.sample.SampleApp"))
        #expect(pbx.contains("SDKROOT = iphoneos"))
        #expect(pbx.contains("TARGETED_DEVICE_FAMILY = \"1,2\""))
        #expect(pbx.contains("__NAME__") == false)

        let app = try String(contentsOf: root.appendingPathComponent("SampleApp/App.swift"), encoding: .utf8)
        #expect(app.contains("struct SampleAppApp: App"))

        let icon = root.appendingPathComponent("SampleApp/Assets.xcassets/AppIcon.appiconset/Contents.json")
        #expect(FileManager.default.fileExists(atPath: icon.path))

        let scheme = root.appendingPathComponent("SampleApp.xcodeproj/xcshareddata/xcschemes/SampleApp.xcscheme")
        #expect(FileManager.default.fileExists(atPath: scheme.path))
    }

    @Test func honoursTheChosenPlatformAndDeploymentTarget() throws {
        let destination = try Fixtures.tempDirectory()
        let project = try create(name: "MacApp", platform: .macOS, in: destination)
        let pbx = try String(
            contentsOf: project.deletingLastPathComponent().appendingPathComponent("MacApp.xcodeproj/project.pbxproj"),
            encoding: .utf8
        )
        #expect(pbx.contains("SDKROOT = macosx"))
        #expect(pbx.contains("SUPPORTED_PLATFORMS = macosx"))
        #expect(pbx.contains("ENABLE_APP_SANDBOX = YES"))
        #expect(pbx.contains("ENABLE_USER_SELECTED_FILES = readonly"))
        #expect(pbx.contains("MACOSX_DEPLOYMENT_TARGET = \(DeploymentTargets.current().macOS)"))
    }

    @Test func multiplatformTargetCoversIOSMacOSAndVisionOS() throws {
        let destination = try Fixtures.tempDirectory()
        let project = try create(name: "Everywhere", platform: .multiplatform, in: destination)
        let pbx = try String(
            contentsOf: project.deletingLastPathComponent().appendingPathComponent("Everywhere.xcodeproj/project.pbxproj"),
            encoding: .utf8
        )
        #expect(pbx.contains("SDKROOT = auto"))
        #expect(pbx.contains("SUPPORTED_PLATFORMS = \"iphoneos iphonesimulator macosx xros xrsimulator\""))
        #expect(pbx.contains("TARGETED_DEVICE_FAMILY = \"1,2,7\""))
    }

    @Test func addsTestTargetsAndWiresThemIntoTheScheme() throws {
        let destination = try Fixtures.tempDirectory()
        let project = try create(name: "Tested", testing: .swiftTesting, in: destination)
        let root = project.deletingLastPathComponent()
        let pbx = try String(contentsOf: root.appendingPathComponent("Tested.xcodeproj/project.pbxproj"), encoding: .utf8)
        #expect(pbx.contains("com.apple.product-type.bundle.unit-test"))
        #expect(pbx.contains("com.apple.product-type.bundle.ui-testing"))

        let scheme = try String(
            contentsOf: root.appendingPathComponent("Tested.xcodeproj/xcshareddata/xcschemes/Tested.xcscheme"),
            encoding: .utf8
        )
        #expect(scheme.contains("TestedTests"))
        #expect(scheme.contains("TestedUITests"))

        let test = try String(contentsOf: root.appendingPathComponent("TestedTests/TestedTests.swift"), encoding: .utf8)
        #expect(test.contains("import Testing"))
    }

    @Test func swiftDataAddsTheModelAndContainer() throws {
        let destination = try Fixtures.tempDirectory()
        let project = try create(name: "Stored", storage: .swiftData, in: destination)
        let root = project.deletingLastPathComponent()
        let app = try String(contentsOf: root.appendingPathComponent("Stored/App.swift"), encoding: .utf8)
        #expect(app.contains("modelContainer"))
        let item = try String(contentsOf: root.appendingPathComponent("Stored/Item.swift"), encoding: .utf8)
        #expect(item.contains("@Model"))
    }

    @Test func buildsASwiftPackage() throws {
        let destination = try Fixtures.tempDirectory()
        let project = try create(name: "Kit", platform: .multiplatform, template: .package, in: destination)
        #expect(project.pathExtension.isEmpty)
        let manifest = try String(contentsOf: project.appendingPathComponent("Package.swift"), encoding: .utf8)
        #expect(manifest.contains("name: \"Kit\""))
        #expect(FileManager.default.fileExists(atPath: project.appendingPathComponent("Sources/Kit/Kit.swift").path))
    }

    @Test func createsAGitRepositoryWhenAsked() throws {
        let destination = try Fixtures.tempDirectory()
        let project = try create(name: "Tracked", createGitRepository: true, in: destination)
        let root = project.deletingLastPathComponent()
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent(".git").path))
        let ignore = try String(contentsOf: root.appendingPathComponent(".gitignore"), encoding: .utf8)
        #expect(ignore.contains("xcuserdata/"))
    }

    @Test func refusesAnExistingDestination() throws {
        let destination = try Fixtures.tempDirectory()
        _ = try create(name: "Twice", in: destination)
        #expect(throws: NewProjectError.self) {
            _ = try create(name: "Twice", in: destination)
        }
    }

    @Test func refusesAMissingLocation() throws {
        let destination = try Fixtures.tempDirectory().appendingPathComponent("Nowhere", isDirectory: true)
        #expect(throws: NewProjectError.self) {
            _ = try create(name: "Orphan", in: destination)
        }
    }

    @Test func refusesInvalidNamesAndOrganizations() throws {
        let destination = try Fixtures.tempDirectory()
        #expect(throws: NewProjectError.self) {
            _ = try create(name: "1Bad", in: destination)
        }
        #expect(throws: NewProjectError.self) {
            _ = try NewProjectService().create(configuration(
                name: "Good", organization: "app sample", in: destination
            ))
        }
    }

    private func create(
        name: String,
        platform: NewProjectPlatform = .iOS,
        template: NewProjectTemplateKind = .app,
        organization: String = "app.sample",
        testing: TestingSystem = .none,
        storage: StorageStyle = .none,
        createGitRepository: Bool = false,
        in destination: URL
    ) throws -> URL {
        try NewProjectService().create(configuration(
            name: name,
            platform: platform,
            template: template,
            organization: organization,
            testing: testing,
            storage: storage,
            createGitRepository: createGitRepository,
            in: destination
        )).projectURL
    }

    private func configuration(
        name: String,
        platform: NewProjectPlatform = .iOS,
        template: NewProjectTemplateKind = .app,
        organization: String = "app.sample",
        testing: TestingSystem = .none,
        storage: StorageStyle = .none,
        createGitRepository: Bool = false,
        in destination: URL
    ) -> NewProjectConfiguration {
        NewProjectConfiguration(
            platform: platform,
            template: template,
            name: name,
            organizationIdentifier: organization,
            teamIdentifier: nil,
            deviceFamily: .universal,
            testing: testing,
            storage: storage,
            location: destination,
            createGitRepository: createGitRepository
        )
    }
}
