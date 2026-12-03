import AppKit
import Foundation
import SwiftTerm
import SwiftUI
import Testing

@MainActor
struct BottomPaneTests {
    @Test(arguments: SnapshotAppearance.allCases)
    func consoleTabRendersTheConsole(appearance: SnapshotAppearance) throws {
        let fixture = try PaneFixture()
        fixture.controller.bottomTab = .console
        fixture.controller.logLines = [
            LogLine(text: "Building SampleApp…", source: .build),
            LogLine(text: "/tmp/Sample.swift:4:9: warning: unused variable 'value'", source: .build),
            LogLine(text: "/tmp/Sample.swift:9:5: error: cannot find 'missing' in scope", source: .build),
            LogLine(text: "** BUILD FAILED **", source: .system),
        ]

        let host = SnapshotHost(size: CGSize(width: 1200, height: 200), appearance: appearance) {
            AnyView(BottomPane(controller: fixture.controller))
        }
        host.render(settlingPasses: 10)
        try host.writePNG(named: "bottom-pane-console")

        #expect(fixture.controller.bottomTab == .console)
        #expect(fixture.controller.terminalSession.shellProcessID == 0)
        #expect(host.hostingView.frame.width == 1200)
        #expect(host.hostingView.descendants(of: LocalProcessTerminalView.self).isEmpty)
        #expect(fixture.controller.logLines.count == 4)
    }

    @Test(arguments: SnapshotAppearance.allCases)
    func terminalTabRendersColouredOutput(appearance: SnapshotAppearance) async throws {
        let fixture = try PaneFixture()
        fixture.controller.bottomTab = .terminal
        let session = fixture.controller.terminalSession
        #expect(try await Self.waitUntil { session.shellProcessID > 0 })

        Self.send(
            "printf '\\033[31mred\\033[0m \\033[32mgreen\\033[0m \\033[1;34mbold blue\\033[0m\\n'\n",
            to: session
        )
        try await Task.sleep(for: .milliseconds(700))

        let host = SnapshotHost(size: CGSize(width: 1200, height: 200), appearance: appearance) {
            AnyView(BottomPane(controller: fixture.controller))
        }
        host.render(settlingPasses: 14)
        try host.writePNG(named: "bottom-pane-terminal")

        let terminals = host.hostingView.descendants(of: LocalProcessTerminalView.self)
        #expect(terminals.count == 1)
        let terminal = try #require(terminals.first)
        let frame = terminal.convert(terminal.bounds, to: host.hostingView)
        #expect(frame.width > 1100)
        #expect(frame.height > 150)
        #expect(fixture.controller.bottomTab == .terminal)
        session.terminate()
    }

    @Test(arguments: SnapshotAppearance.allCases)
    func exitedTerminalShowsTheRestartButton(appearance: SnapshotAppearance) async throws {
        let fixture = try PaneFixture()
        fixture.controller.bottomTab = .terminal
        let session = fixture.controller.terminalSession
        #expect(try await Self.waitUntil { session.shellProcessID > 0 })
        Self.send("exit 3\n", to: session)
        #expect(try await Self.waitUntil { session.hasExited })
        #expect(session.exitCode == 3)

        let host = SnapshotHost(size: CGSize(width: 1200, height: 200), appearance: appearance) {
            AnyView(BottomPane(controller: fixture.controller))
        }
        host.render(settlingPasses: 14)
        try host.writePNG(named: "terminal-pane-exited")

        let restart = try #require(host.metric("terminal.restart"))
        let message = try #require(host.metric("terminal.message"))

        #expect(message.maxY <= restart.minY)
        #expect(restart.width > 20)
        #expect(restart.height > 10)
        #expect(abs(restart.midX - 600) <= 1)
        #expect(abs(message.midX - 600) <= 1)
        #expect(restart.minY > 20)
        #expect(restart.maxY < 180)

        session.restart()
        #expect(try await Self.waitUntil { session.shellProcessID > 0 })
        #expect(session.hasExited == false)
        session.terminate()
    }

    private static func send(_ text: String, to session: TerminalSession) {
        session.view.process.send(data: ArraySlice(Array(text.utf8)))
    }

    private static func waitUntil(
        timeout: Duration = .seconds(10),
        _ condition: () -> Bool
    ) async throws -> Bool {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }
}

@MainActor
private struct PaneFixture {
    let root: URL
    let controller: WorkspaceController

    init() throws {
        root = try Fixtures.tempDirectory()
        try WorkspaceFixture.writeProject(at: root)
        controller = WorkspaceController(
            projectURL: root.appendingPathComponent("Sample.xcodeproj"),
            container: XcodeContainer(kind: .project, url: root.appendingPathComponent("Sample.xcodeproj")),
            rootURL: root
        )
    }
}
