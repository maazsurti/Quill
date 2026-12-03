import Foundation
import Testing

struct FuzzyMatcherTests {
    private func file(_ path: String) -> FinderFile {
        FinderFile(url: URL(fileURLWithPath: "/root/\(path)"), name: (path as NSString).lastPathComponent, relativePath: path)
    }

    @Test func matchesCharactersInOrderCaseInsensitively() {
        let hit = FuzzyMatcher.match("cvi", in: "ContentView.swift")
        #expect(hit != nil)
        #expect(hit?.indices == [0, 7, 8])
    }

    @Test func rejectsCharactersOutOfOrder() {
        #expect(FuzzyMatcher.match("ivc", in: "ContentView.swift") == nil)
    }

    @Test func ranksFileNameMatchesAbovePathOnlyMatches() {
        let files = [file("Sources/Deep/Sample.swift"), file("Sample.swift")]
        let results = FuzzyMatcher.rank(files, query: "sample")
        #expect(results.first?.file.name == "Sample.swift")
        #expect(results.count == 2)
    }

    @Test func contiguousMatchBeatsScatteredMatch() {
        let files = [file("SAAAmple.swift"), file("Sample.swift")]
        let results = FuzzyMatcher.rank(files, query: "sample")
        #expect(results.first?.file.name == "Sample.swift")
    }

    @Test func camelCaseBoundaryBeatsMidWordMatch() {
        let files = [file("Xcontentview.swift"), file("ContentView.swift")]
        let results = FuzzyMatcher.rank(files, query: "cv")
        #expect(results.first?.file.name == "ContentView.swift")
    }

    @Test func nameIndicesPointAtMatchedCharacters() throws {
        let results = FuzzyMatcher.rank([file("ContentView.swift")], query: "cv")
        let indices = try #require(results.first?.nameIndices)
        let characters = Array("ContentView.swift")
        #expect(indices.map { characters[$0] } == ["C", "V"])
    }

    @Test func emptyQueryListsEveryFileAlphabetically() {
        let files = [file("Zebra.swift"), file("Alpha.swift")]
        let results = FuzzyMatcher.rank(files, query: "")
        #expect(results.map(\.file.name) == ["Alpha.swift", "Zebra.swift"])
        #expect(results.allSatisfy { $0.score == 0 })
    }

    @Test func nonMatchingQueryReturnsNothing() {
        #expect(FuzzyMatcher.rank([file("Sample.swift")], query: "zzz").isEmpty)
    }

    @Test func scoresOrderDeterministically() {
        let files = [file("A/Sample.swift"), file("Sample.swift")]
        let first = FuzzyMatcher.rank(files, query: "sample").map(\.file.id)
        let second = FuzzyMatcher.rank(files.reversed(), query: "sample").map(\.file.id)
        #expect(first == second)
    }
}

@MainActor
struct FileFinderControllerTests {
    private func makeController(files: [String: String] = ["Sample.swift": "let a = 1\n", "ContentView.swift": "let b = 2\n"]) throws -> (WorkspaceController, URL) {
        let root = try Fixtures.tempDirectory()
        for (name, text) in files {
            let url = root.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url, options: .atomic)
        }
        let controller = WorkspaceController(projectURL: root, rootURL: root)
        return (controller, root)
    }

    @Test func newFinderTabOpensWithEveryProjectFile() throws {
        let (controller, root) = try makeController()
        controller.openFinder()

        #expect(controller.isFinderPresented)
        let finder = try #require(controller.finder)
        #expect(finder.results.map(\.file.name).sorted() == ["ContentView.swift", "Sample.swift"])
    }

    @Test func openingASelectionReplacesTheFinder() throws {
        let (controller, root) = try makeController()
        controller.openFinder()
        controller.finder?.query = "Sample"
        controller.openFinderSelection()

        #expect(!controller.isFinderPresented)
        #expect(controller.finder == nil)
        #expect(controller.activeDocumentID == root.appendingPathComponent("Sample.swift").standardizedFileURL)
        #expect(controller.documents.count == 1)
    }

    @Test func escapeRestoresThePreviousTab() throws {
        let (controller, root) = try makeController()
        let sample = root.appendingPathComponent("Sample.swift")
        let content = root.appendingPathComponent("ContentView.swift")
        controller.openDocument(at: sample)
        controller.openDocument(at: content)

        controller.openFinder()
        #expect(controller.activeDocumentID == content.standardizedFileURL)
        controller.dismissFinder()

        #expect(controller.activeDocumentID == content.standardizedFileURL)
        #expect(controller.documents.count == 2)
        #expect(controller.activeDocument?.url == content.standardizedFileURL)
    }

    @Test func openingAFileThatIsAlreadyOpenSwitchesToItsTab() throws {
        let (controller, root) = try makeController()
        let sample = root.appendingPathComponent("Sample.swift")
        controller.openDocument(at: sample)

        controller.openFinder()
        controller.finder?.query = "Sample"
        controller.openFinderSelection()

        #expect(controller.documents.count == 1)
        #expect(controller.activeDocumentID == sample.standardizedFileURL)
        #expect(!controller.isFinderPresented)
    }

    @Test func selectionMovesWithinBounds() throws {
        let (controller, _) = try makeController()
        controller.openFinder()
        let finder = try #require(controller.finder)

        finder.moveSelection(by: -1)
        #expect(finder.selection == 0)
        finder.moveSelection(by: 1)
        #expect(finder.selection == 1)
        finder.moveSelection(by: 100)
        #expect(finder.selection == finder.results.count - 1)
    }

    @Test func hiddenEntriesAreExcluded() throws {
        let (controller, root) = try makeController()
        try FileManager.default.createDirectory(at: root.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: root.appendingPathComponent(".git/config"))
        try Data("x".utf8).write(to: root.appendingPathComponent(".DS_Store"))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("DerivedData"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: root.appendingPathComponent("DerivedData/Thing.swift"))

        controller.openFinder()
        let names = try #require(controller.finder).results.map(\.file.name)

        #expect(!names.contains(".DS_Store"))
        #expect(!names.contains("config"))
        #expect(!names.contains("Thing.swift"))
    }
}

struct FileFinderShortcutTests {
    @Test func newTabUsesCommandT() {
        #expect(ShortcutAction.newTab.defaultShortcut?.glyphs == "⌘T")
        #expect(ShortcutAction.newTab.group == .file)
        #expect(ShortcutAction.newTab.title == "New Tab")
    }

    @Test func openQuicklyUsesCommandShiftO() {
        #expect(ShortcutAction.openQuickly.defaultShortcut?.glyphs == "⇧⌘O")
        #expect(ShortcutAction.openQuickly.group == .file)
        #expect(ShortcutAction.openQuickly.title == "Open Quickly…")
    }

    @Test func bothCombinationsAreFree() {
        #expect(ShortcutPolicy.rejection(for: ShortcutCombo(key: "t", modifiers: [.command]), action: .newTab, overrides: [:]) == nil)
        #expect(ShortcutPolicy.rejection(for: ShortcutCombo(key: "o", modifiers: [.command, .shift]), action: .openQuickly, overrides: [:]) == nil)
    }

    @Test func shortcutsAreRebindable() {
        let overrides: [ShortcutAction: ShortcutOverride] = [
            .newTab: ShortcutOverride(combo: ShortcutCombo(key: "t", modifiers: [.command, .option])),
        ]
        #expect(ShortcutPolicy.effective(for: .newTab, overrides: overrides)?.glyphs == "⌥⌘T")
        #expect(ShortcutPolicy.effective(for: .openQuickly, overrides: overrides)?.glyphs == "⇧⌘O")
    }
}
