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

    private func create(name: String, organization: String, in destination: URL) throws -> URL {
        try NewProjectService()
            .create(
                NewProjectConfiguration(
                    platform: .iOS,
                    template: .app,
                    name: name,
                    organizationIdentifier: organization,
                    teamIdentifier: nil,
                    deviceFamily: .universal,
                    testing: .none,
                    storage: .none,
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
