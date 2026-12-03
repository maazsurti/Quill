import AppKit
import Testing

@MainActor
struct TabPinningTests {
    @Test func pinMovesTabToEndOfPinnedGroup() throws {
        let fixture = try PinFixture()
        let app = fixture.document(0)
        let readme = fixture.document(2)
        fixture.controller.pin(app)
        fixture.controller.pin(readme)
        #expect(fixture.names == ["App.swift", "README.md", "Info.plist"])
        #expect(fixture.controller.isPinned(readme))
        fixture.controller.pin(readme)
        #expect(fixture.names == ["App.swift", "README.md", "Info.plist"])
    }

    @Test func unpinMovesTabToStartOfUnpinnedGroup() throws {
        let fixture = try PinFixture()
        let app = fixture.document(0)
        fixture.controller.pin(app)
        fixture.controller.pin(fixture.document(2))
        fixture.controller.unpin(app)
        #expect(fixture.names == ["README.md", "App.swift", "Info.plist"])
    }

    @Test func newTabOpensAfterPinnedGroup() throws {
        let fixture = try PinFixture()
        let app = fixture.document(0)
        fixture.controller.pin(fixture.document(2))
        fixture.controller.closeImmediately(app)
        let fresh = try fixture.write(name: "Notes.md")
        fixture.controller.openDocument(at: fresh)
        #expect(fixture.names == ["README.md", "Info.plist", "Notes.md"])
    }

    @Test func closingRulesKeepPinnedTabs() throws {
        let fixture = try PinFixture()
        fixture.controller.pin(fixture.document(1))
        fixture.controller.closeAllDocuments()
        #expect(fixture.names == ["Info.plist"])

        let second = try PinFixture()
        let app = second.document(0)
        second.controller.pin(app)
        second.controller.closeOtherDocuments(than: app)
        #expect(second.names == ["App.swift"])

        let third = try PinFixture()
        third.controller.pin(third.document(2))
        third.controller.closeDocuments(toRightOf: third.document(1))
        #expect(third.names == ["README.md", "App.swift"])
    }

    @Test func closeRulesReportNothingLeftToClose() throws {
        let fixture = try PinFixture()
        let documents = fixture.controller.documents
        fixture.controller.pin(documents[0])
        fixture.controller.pin(documents[1])
        fixture.controller.openDocument(at: documents[2].url)
        #expect(fixture.controller.canCloseTabsToRight == false)
        #expect(fixture.controller.canCloseOtherTabs == false)
        #expect(fixture.controller.canCloseAllTabs)
    }

    @Test func menuOffersUnpinAndDisablesEmptyActions() throws {
        let fixture = try PinFixture()
        let readme = fixture.document(2)
        fixture.controller.pin(readme)
        #expect(fixture.names == ["README.md", "App.swift", "Info.plist"])

        let pinnedMenu = fixture.controller.tabMenu(for: readme)
        #expect(pinnedMenu.item(.unpin)?.isEnabled == true)
        #expect(pinnedMenu.item(.pin) == nil)

        let last = fixture.controller.tabMenu(for: fixture.document(2))
        #expect(last.item(.pin)?.isEnabled == true)
        #expect(last.item(.closeToRight)?.isEnabled == false)
        #expect(last.item(.closeAll)?.isEnabled == true)
        #expect(last.actions.contains(.closeToRight))
    }

    @Test func pinnedFilesSurviveReopen() throws {
        let fixture = try PinFixture()
        let defaults = try #require(UserDefaults(suiteName: "QuillPinsTests.\(UUID().uuidString)"))
        let readme = fixture.document(2)
        fixture.controller.pin(readme)
        fixture.controller.persistPins(defaults: defaults)
        #expect(defaults.stringArray(forKey: fixture.controller.pinsDefaultsKey) == [readme.url.path])

        let reopened = fixture.makeController()
        reopened.restorePins(defaults: defaults)
        #expect(reopened.documents.map(\.name) == ["README.md"])
        #expect(reopened.isPinned(reopened.documents[0]))
        defaults.removePersistentDomain(forName: defaults.description)
    }

    @Test func pinIsDroppedWhenTheTabCloses() throws {
        let fixture = try PinFixture()
        let defaults = try #require(UserDefaults(suiteName: "QuillPinsTests.\(UUID().uuidString)"))
        let app = fixture.document(0)
        fixture.controller.pin(app)
        fixture.controller.persistPins(defaults: defaults)
        fixture.controller.closeImmediately(app)
        fixture.controller.persistPins(defaults: defaults)
        #expect(defaults.stringArray(forKey: fixture.controller.pinsDefaultsKey)?.isEmpty ?? true)
    }
}

@MainActor
private struct PinFixture {
    let root: URL
    let controller: WorkspaceController

    var names: [String] {
        controller.documents.map(\.name)
    }

    init() throws {
        root = try Fixtures.tempDirectory()
        controller = WorkspaceController(projectURL: Self.projectURL(root), rootURL: root)
        for name in ["App.swift", "Info.plist", "README.md"] {
            let url = try write(name: name)
            controller.openDocument(at: url)
        }
    }

    func makeController() -> WorkspaceController {
        WorkspaceController(projectURL: Self.projectURL(root), rootURL: root)
    }

    static func projectURL(_ root: URL) -> URL {
        root.appendingPathComponent("Sample.xcodeproj")
    }

    func document(_ index: Int) -> OpenDocument {
        controller.documents[index]
    }

    func write(name: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try "// \(name)\n".write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}

@MainActor
struct FileTreeRowTests {
    @Test func directoriesToggleAndFilesOpen() throws {
        let root = try Fixtures.tempDirectory()
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Sources"), withIntermediateDirectories: true
        )
        try "struct A {}\n".write(
            to: root.appendingPathComponent("Sources/App.swift"), atomically: true, encoding: .utf8
        )
        let nodes = FileTree.build(root: root)
        let folder = try #require(nodes.first { $0.isDirectory })
        let file = try #require(folder.children.first)

        #expect(FileTreeExpansion.rowAction(for: folder) == .toggle)
        #expect(FileTreeExpansion.rowAction(for: file) == .open)
        #expect(FileTreeExpansion.toggling(folder.relativePath, in: []) == [folder.relativePath])
        #expect(FileTreeExpansion.toggling(folder.relativePath, in: [folder.relativePath]).isEmpty)
    }

    @Test func togglingAChildLeavesParentsAlone() {
        let expanded: Set<String> = ["Sources", "Sources/Models"]
        let next = FileTreeExpansion.toggling("Sources/Models", in: expanded)
        #expect(next == ["Sources"])
    }
}
