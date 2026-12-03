import Foundation
import Testing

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

    @Test func createsProjectFromBundledTemplate() throws {
        let destination = try Fixtures.tempDirectory()
        let service = NewProjectService(templateDirectory: try bundledTemplate())

        let project = try service.create(
            name: "SampleApp",
            organizationIdentifier: "app.sample",
            in: destination
        )

        #expect(project.lastPathComponent == "SampleApp.xcodeproj")
        #expect(project.pathExtension == "xcodeproj")
        #expect(FileManager.default.fileExists(atPath: project.path))

        let root = project.deletingLastPathComponent()
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("SampleApp.xcodeproj/project.pbxproj").path))

        let appSource = root.appendingPathComponent("Sources/SampleAppApp.swift")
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
        let service = NewProjectService(templateDirectory: try bundledTemplate())
        _ = try service.create(name: "Twice", organizationIdentifier: "app.sample", in: destination)

        #expect(throws: NewProjectError.self) {
            _ = try service.create(name: "Twice", organizationIdentifier: "app.sample", in: destination)
        }
    }

    @Test func refusesInvalidNamesAndOrganizations() throws {
        let destination = try Fixtures.tempDirectory()
        let service = NewProjectService(templateDirectory: try bundledTemplate())

        #expect(throws: NewProjectError.self) {
            _ = try service.create(name: "1Bad", organizationIdentifier: "app.sample", in: destination)
        }
        #expect(throws: NewProjectError.self) {
            _ = try service.create(name: "Good", organizationIdentifier: "app sample", in: destination)
        }
    }

    @Test func reportsAMissingTemplateDirectory() throws {
        let destination = try Fixtures.tempDirectory()
        let missing = destination.appendingPathComponent("NotHere", isDirectory: true)
        let service = NewProjectService(templateDirectory: missing)

        #expect(throws: NewProjectError.self) {
            _ = try service.create(name: "Sample", organizationIdentifier: "app.sample", in: destination)
        }
    }

    private func bundledTemplate() throws -> URL {
        let bundle = Bundle(for: BundleMarker.self)
        let candidates = [
            bundle.url(forResource: "SwiftUIApp", withExtension: nil, subdirectory: "Templates"),
            bundle.resourceURL?.appendingPathComponent("Templates/SwiftUIApp", isDirectory: true),
        ]
        for candidate in candidates.compactMap({ $0 }) {
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDirectory),
               isDirectory.boolValue {
                return candidate
            }
        }
        throw FixtureError.missingTemplate
    }
}

private final class BundleMarker {}

enum FixtureError: Error {
    case missingTemplate
}
