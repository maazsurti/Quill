import AppKit
import SwiftUI
import Testing

@MainActor
struct ToolbarBleedTests {
    @Test(arguments: [true, false])
    func tabStripStartsBelowTheToolbar(sidebarVisible: Bool) async throws {
        let fixture = try WorkspaceFixture()
        fixture.controller.isNavigatorVisible = sidebarVisible
        let host = WindowHost(size: CGSize(width: 1200, height: 800)) {
            WorkspaceView(controller: fixture.controller).environment(AppModel())
        }
        defer { host.close() }

        try await settle(host)

        let strip = try #require(host.metric("editor.tabStrip"), "no tab strip metric")
        let top = host.hostingView.safeAreaInsets.top
        #expect(top > 0, "the window has no reserved titlebar area")
        #expect(
            strip.minY >= top - 1,
            "tab strip starts at \(strip.minY) but the toolbar ends at \(top)"
        )
    }

    @Test(arguments: [true, false])
    func toolbarEdgeSitsAboveTheTabStrip(sidebarVisible: Bool) async throws {
        let fixture = try WorkspaceFixture()
        fixture.controller.isNavigatorVisible = sidebarVisible
        let host = WindowHost(size: CGSize(width: 1200, height: 800)) {
            WorkspaceView(controller: fixture.controller).environment(AppModel())
        }
        defer { host.close() }

        try await settle(host)

        let strip = try #require(host.metric("editor.tabStrip"))
        let editor = try #require(host.metric("workspace.editor"))
        #expect(strip.maxY <= editor.maxY)
        #expect(abs(strip.height - 28) <= 1)
    }

    private func settle<V: View>(_ host: WindowHost<V>) async throws {
        for _ in 0..<12 {
            host.hostingView.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(60))
        }
    }
}
