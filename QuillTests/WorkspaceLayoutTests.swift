import AppKit
import Foundation
import SwiftUI
import Testing

@MainActor
struct WorkspaceLayoutTests {
    private static let dividerHeight: CGFloat = 6

    @Test(arguments: SnapshotAppearance.allCases)
    func consoleSitsAtTheBottomOfTheDetailArea(appearance: SnapshotAppearance) async throws {
        let fixture = try WorkspaceFixture()
        try await withDetail(fixture, size: CGSize(width: 1200, height: 800), appearance: appearance, name: "workspace-1200x800") { host in
            let console = try #require(host.metric("workspace.console"))
            let editor = try #require(host.metric("workspace.editor"))
            let tabStrip = try #require(host.metric("editor.tabStrip"))

            #expect(abs(console.height - 200) <= 2)
            #expect(abs(console.maxY - 800) <= 1)
            #expect(abs(editor.minY) <= 1)
            #expect(abs(editor.maxY - console.minY) <= Self.dividerHeight + 1)
            #expect(abs(editor.height - 594) <= 2)
            #expect(abs(editor.width - 1200) <= 1)

            #expect(abs(tabStrip.minY) <= 1)
            #expect(abs(tabStrip.height - 28) <= 1)
            #expect(tabStrip.maxY <= editor.maxY)
            #expect(tabStrip.maxY <= console.minY)
        }
    }

    @Test(arguments: SnapshotAppearance.allCases)
    func consoleKeepsItsHeightOnATallerWindow(appearance: SnapshotAppearance) async throws {
        let fixture = try WorkspaceFixture()
        try await withDetail(fixture, size: CGSize(width: 1200, height: 1000), appearance: appearance, name: "workspace-1200x1000") { host in
            let console = try #require(host.metric("workspace.console"))
            let editor = try #require(host.metric("workspace.editor"))

            #expect(abs(console.height - 200) <= 2)
            #expect(abs(console.maxY - 1000) <= 1)
            #expect(abs(editor.height - 794) <= 2)
            #expect(abs(editor.maxY - console.minY) <= Self.dividerHeight + 1)
        }
    }

    @Test(arguments: SnapshotAppearance.allCases)
    func hidingTheConsoleGivesTheEditorTheFullHeight(appearance: SnapshotAppearance) async throws {
        let fixture = try WorkspaceFixture()
        fixture.controller.isConsoleVisible = false
        try await withDetail(fixture, size: CGSize(width: 1200, height: 800), appearance: appearance, name: "workspace-console-hidden") { host in
            let editor = try #require(host.metric("workspace.editor"))

            #expect(host.metric("workspace.console") == nil)
            #expect(abs(editor.height - 800) <= 1)
            #expect(abs(editor.maxY - 800) <= 1)
        }
    }

    @Test(arguments: SnapshotAppearance.allCases)
    func workingTreeDiffFillsTheDetailArea(appearance: SnapshotAppearance) async throws {
        let fixture = try WorkspaceFixture(change: .workingTree)
        try await withDetail(fixture, size: CGSize(width: 1200, height: 800), appearance: appearance, name: "diff-working-tree-unified") { host in
            try expectDiffFillsDetail(host)
        }
    }

    @Test(arguments: SnapshotAppearance.allCases)
    func commitDiffFillsTheDetailArea(appearance: SnapshotAppearance) async throws {
        let fixture = try WorkspaceFixture(change: .commit)
        try await withDetail(fixture, size: CGSize(width: 1200, height: 800), appearance: appearance, name: "diff-commit-unified") { host in
            try expectDiffFillsDetail(host)
            let commitHeader = try #require(host.metric("diff.commitHeader"))
            #expect(commitHeader.minY >= 28)
        }
    }

    @Test(arguments: SnapshotAppearance.allCases)
    func splitDiffFillsTheDetailArea(appearance: SnapshotAppearance) async throws {
        UserDefaults.standard.set("split", forKey: "diffStyle")
        defer { UserDefaults.standard.removeObject(forKey: "diffStyle") }
        let fixture = try WorkspaceFixture(change: .commit)
        try await withDetail(fixture, size: CGSize(width: 1200, height: 800), appearance: appearance, name: "diff-commit-split") { host in
            try expectDiffFillsDetail(host)
        }
    }

    private func withDetail(
        _ fixture: WorkspaceFixture,
        size: CGSize,
        appearance: SnapshotAppearance,
        name: String,
        _ body: (SnapshotHost<AnyView>) throws -> Void
    ) async throws {
        let host = SnapshotHost(size: size, appearance: appearance) {
            AnyView(DetailView(controller: fixture.controller))
        }
        if fixture.hasDiffSelection {
            try await Self.renderUntilLoaded(host)
        } else {
            try await host.settleEditor()
        }
        try host.writePNG(named: name)
        try body(host)
    }

    private static func renderUntilLoaded(_ host: SnapshotHost<AnyView>) async throws {
        host.render(settlingPasses: 10)
        var stableRenders = 0
        for _ in 0..<60 {
            try await Task.sleep(for: .milliseconds(120))
            host.render(settlingPasses: 4)
            let metrics = host.metrics
            if metrics["diff.content"] != nil,
               metrics["diff.header"] != nil,
               host.hostingView.descendants(of: NSProgressIndicator.self).isEmpty {
                stableRenders += 1
                if stableRenders >= 3 { return }
            } else {
                stableRenders = 0
            }
        }
        throw DiffLoadError.timedOut
    }

    private func expectDiffFillsDetail(_ host: SnapshotHost<AnyView>) throws {
        let header = try #require(host.metric("diff.header"))
        let content = try #require(host.metric("diff.content"))
        let console = try #require(host.metric("workspace.console"))
        let commitHeader = host.metric("diff.commitHeader")
        var expectedTop = header.maxY
        if let commitHeader {
            #expect(abs(commitHeader.minY - header.maxY) <= 2)
            expectedTop = commitHeader.maxY
        }

        #expect(abs(header.minY) <= 1, "header=\(header) metrics=\(host.metrics)")
        #expect(abs(header.height - 28) <= 1, "header=\(header)")
        #expect(abs(content.minY - expectedTop) <= 2)
        #expect(abs(content.maxY - console.minY) <= Self.dividerHeight + 1)
        #expect(content.height > 400)
    }
}

enum DiffLoadError: Error {
    case timedOut
}
