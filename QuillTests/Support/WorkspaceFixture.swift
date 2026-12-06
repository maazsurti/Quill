import Foundation
import SwiftUI

@MainActor
struct WorkspaceFixture {
    enum Change {
        case workingTree
        case commit
    }

    let root: URL
    let repository: URL
    let controller: WorkspaceController
    let commit: GitCommit?

    var hasDiffSelection: Bool {
        commit != nil || controller.changesSelection != nil
    }

    init(change: Change? = nil) throws {
        let root = try Fixtures.tempDirectory()
        try Self.writeProject(at: root)
        self.root = root
        repository = root
        try Self.makeRepository(at: root)

        controller = WorkspaceController(
            projectURL: root.appendingPathComponent("Sample.xcodeproj"),
            container: XcodeContainer(kind: .project, url: root.appendingPathComponent("Sample.xcodeproj")),
            rootURL: root
        )
        controller.repoRoot = root
        controller.schemes = ["Sample"]
        controller.selectedScheme = "Sample"
        controller.selectedDestination = Destination(
            id: "sim-1",
            name: "iPhone 17 Pro",
            kind: .simulator,
            osVersion: "26.0",
            isBooted: true
        )
        controller.status = "Ready"
        controller.openDocument(at: root.appendingPathComponent("Sample.swift"))
        controller.openDocument(at: root.appendingPathComponent("ContentView.swift"))

        switch change {
        case .workingTree:
            controller.sidebarTab = .changes
            controller.changesSelection = .workingTree(path: "Sample.swift")
            commit = nil
        case .commit:
            controller.sidebarTab = .history
            let value = try Self.headCommit(at: root)
            controller.historySelection = .commit(value)
            commit = value
        case nil:
            commit = nil
        }
    }

    func detail() -> some View {
        DetailView(controller: controller)
            .frame(width: nil)
    }

    static func writeProject(at root: URL) throws {
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Sample.xcodeproj", isDirectory: true),
            withIntermediateDirectories: true
        )
        try Self.write(
            """
            import SwiftUI

            struct Sample: View {
                var body: some View {
                    Text("Hello")
                }
            }
            """,
            to: root.appendingPathComponent("Sample.swift")
        )
        try Self.write(
            """
            import SwiftUI

            struct ContentView: View {
                var body: some View {
                    Text("Content")
                }
            }
            """,
            to: root.appendingPathComponent("ContentView.swift")
        )
    }

    static func makeRepository(at root: URL) throws {
        try git(root, ["init", "-q", "-b", "main"])
        try git(root, ["config", "user.name", "Quill Tests"])
        try git(root, ["config", "user.email", "quill@example.com"])
        try git(root, ["add", "-A"])
        try git(root, ["commit", "-q", "-m", "Initial commit"])

        try Self.write(
            """
            import SwiftUI

            struct Sample: View {
                var body: some View {
                    VStack {
                        Text("Hello")
                        Text("World")
                    }
                }
            }
            """,
            to: root.appendingPathComponent("Sample.swift")
        )
        try git(root, ["add", "-A"])
        try git(root, ["commit", "-q", "-m", "Add a second text row"])

        try Self.write(
            """
            import SwiftUI

            struct Sample: View {
                var body: some View {
                    VStack {
                        Text("Hello")
                        Text("World")
                        Text("Again")
                    }
                }
            }

            struct SamplePreview: PreviewProvider {
                static var previews: some View {
                    Sample()
                }
            }
            """,
            to: root.appendingPathComponent("Sample.swift")
        )
    }

    static func headCommit(at root: URL) throws -> GitCommit {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", root.path, "log", "-1", "--format=%H%n%h%n%an%n%aI%n%s"]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        process.waitUntilExit()
        let text = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let parts = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard parts.count >= 5 else { throw FixtureError.missingTemplate }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return GitCommit(
            id: String(parts[0]),
            shortHash: String(parts[1]),
            author: String(parts[2]),
            date: formatter.date(from: String(parts[3])) ?? Date(timeIntervalSince1970: 0),
            subject: parts[4...].joined(separator: "\n"),
            parents: [],
            refs: []
        )
    }

    static func write(_ text: String, to url: URL) throws {
        try Data(text.utf8).write(to: url, options: .atomic)
    }

    static func git(_ root: URL, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", root.path] + arguments
        let errorPipe = Pipe()
        process.standardError = errorPipe
        process.standardOutput = Pipe()
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            let message = String(data: errorPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw GitFixtureError.failed(arguments.joined(separator: " "), message)
        }
    }
}
