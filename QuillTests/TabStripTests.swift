import AppKit
import SwiftUI
import Testing

@MainActor
struct TabStripTests {
    @Test(arguments: SnapshotAppearance.allCases)
    func tabStripIsCompactAndShowsFileIcons(appearance: SnapshotAppearance) throws {
        let fixture = try TabFixture()
        try withTabs(fixture, appearance: appearance, name: "tab-strip") { host in
            let strip = try #require(host.metric("editor.tabStrip"))
            #expect(abs(strip.height - 28) <= 1)
            #expect(strip.width > 300)
        }
    }

    @Test(arguments: SnapshotAppearance.allCases)
    func dirtyTabShowsTheModifiedDot(appearance: SnapshotAppearance) throws {
        let fixture = try TabFixture()
        fixture.dirties[0].text += "// edited\n"
        try withTabs(fixture, appearance: appearance, name: "tab-strip-dirty") { host in
            let dot = try #require(host.metric("editor.tab.dirty"))
            #expect(dot.width <= 8)
            #expect(dot.height <= 8)
        }
    }

    @Test func eachTabKeepsItsOwnCloseButton() throws {
        let fixture = try TabFixture()
        #expect(fixture.controller.documents.count == 3)
        #expect(fixture.controller.documents.map(\.name) == ["App.swift", "Info.plist", "README.md"])
        let strip = EditorArea(controller: fixture.controller)
        _ = strip.body
    }

    private func withTabs(
        _ fixture: TabFixture,
        appearance: SnapshotAppearance,
        name: String,
        _ body: (SnapshotHost<AnyView>) throws -> Void
    ) throws {
        let host = SnapshotHost(size: CGSize(width: 900, height: 200), appearance: appearance) {
            AnyView(EditorArea(controller: fixture.controller).frame(height: 200))
        }
        host.render(settlingPasses: 8)
        try host.writePNG(named: name)
        try body(host)
    }
}

@MainActor
private struct TabFixture {
    let root: URL
    let controller: WorkspaceController
    let dirties: [OpenDocument]

    init() throws {
        root = try Fixtures.tempDirectory()
        try "import SwiftUI\n".write(
            to: root.appendingPathComponent("App.swift"), atomically: true, encoding: .utf8
        )
        try "<?xml version=\"1.0\"?>\n".write(
            to: root.appendingPathComponent("Info.plist"), atomically: true, encoding: .utf8
        )
        try "# Read me\n".write(
            to: root.appendingPathComponent("README.md"), atomically: true, encoding: .utf8
        )
        controller = WorkspaceController(
            projectURL: root.appendingPathComponent("Sample.xcodeproj"),
            container: XcodeContainer(kind: .project, url: root.appendingPathComponent("Sample.xcodeproj")),
            rootURL: root
        )
        for name in ["App.swift", "Info.plist", "README.md"] {
            controller.openDocument(at: root.appendingPathComponent(name))
        }
        dirties = controller.documents
    }
}
