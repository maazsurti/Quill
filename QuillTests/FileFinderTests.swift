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

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<400 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test func newFinderTabOpensWithEveryProjectFile() async throws {
        let (controller, _) = try makeController()
        controller.openFinder()

        #expect(controller.isFinderPresented)
        let finder = try #require(controller.finder)
        await waitUntil { finder.results.count == 2 }
        #expect(finder.results.map(\.file.name).sorted() == ["ContentView.swift", "Sample.swift"])
    }

    @Test func openingASelectionReplacesTheFinder() async throws {
        let (controller, root) = try makeController()
        controller.openFinder()
        let finder = try #require(controller.finder)
        finder.query = "Sample"
        await waitUntil { finder.results.first?.file.name == "Sample.swift" }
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

    @Test func openingAFileThatIsAlreadyOpenSwitchesToItsTab() async throws {
        let (controller, root) = try makeController()
        let sample = root.appendingPathComponent("Sample.swift")
        controller.openDocument(at: sample)

        controller.openFinder()
        let finder = try #require(controller.finder)
        finder.query = "Sample"
        await waitUntil { finder.results.first?.file.name == "Sample.swift" }
        controller.openFinderSelection()

        #expect(controller.documents.count == 1)
        #expect(controller.activeDocumentID == sample.standardizedFileURL)
        #expect(!controller.isFinderPresented)
    }

    @Test func selectionMovesWithinBounds() async throws {
        let (controller, _) = try makeController()
        controller.openFinder()
        let finder = try #require(controller.finder)
        await waitUntil { finder.results.count == 2 }

        finder.moveSelection(by: -1)
        #expect(finder.selection == 0)
        finder.moveSelection(by: 1)
        #expect(finder.selection == 1)
        finder.moveSelection(by: 100)
        #expect(finder.selection == finder.results.count - 1)
    }

    @Test func hiddenEntriesAreExcluded() async throws {
        let (controller, root) = try makeController()
        try FileManager.default.createDirectory(at: root.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: root.appendingPathComponent(".git/config"))
        try Data("x".utf8).write(to: root.appendingPathComponent(".DS_Store"))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("DerivedData"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: root.appendingPathComponent("DerivedData/Thing.swift"))

        controller.openFinder()
        let finder = try #require(controller.finder)
        await waitUntil { !finder.isIndexing }
        let names = finder.results.map(\.file.name)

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

@MainActor
struct ProjectFileFilterTests {
    private func makeTree() throws -> URL {
        let root = try Fixtures.tempDirectory()
        let manager = FileManager.default
        try manager.createDirectory(at: root.appendingPathComponent("App/Sources"), withIntermediateDirectories: true)
        try manager.createDirectory(at: root.appendingPathComponent("DesignAssets/.venv/lib/site-packages"), withIntermediateDirectories: true)
        try manager.createDirectory(at: root.appendingPathComponent("App/__pycache__"), withIntermediateDirectories: true)
        try manager.createDirectory(at: root.appendingPathComponent("Web/node_modules/pkg"), withIntermediateDirectories: true)
        try manager.createDirectory(
            at: root.appendingPathComponent("App/Assets.xcassets/Icons.appiconset"),
            withIntermediateDirectories: true
        )
        try manager.createDirectory(at: root.appendingPathComponent("Sample.xcodeproj/xcuserdata"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: root.appendingPathComponent("App/Sources/App.swift"))
        try Data("x".utf8).write(to: root.appendingPathComponent("DesignAssets/.venv/lib/site-packages/__init__.pyc"))
        try Data("x".utf8).write(to: root.appendingPathComponent("App/__pycache__/Thing.pyc"))
        try Data("x".utf8).write(to: root.appendingPathComponent("Web/node_modules/pkg/index.js"))
        try Data("x".utf8).write(to: root.appendingPathComponent("App/Assets.xcassets/Contents.json"))
        try Data("x".utf8).write(to: root.appendingPathComponent("App/Assets.xcassets/Icons.appiconset/Contents.json"))
        try Data("x".utf8).write(to: root.appendingPathComponent("Sample.xcodeproj/project.pbxproj"))
        try Data("x".utf8).write(to: root.appendingPathComponent("Sample.xcodeproj/xcuserdata/me.xcuserdatad"))
        return root
    }

    @Test func nestedDotDirectoriesAreExcluded() throws {
        let root = try makeTree()
        let paths = ProjectFileFilter.files(root: root).map(\.relativePath)
        #expect(paths.contains("App/Sources/App.swift"))
        #expect(!paths.contains { $0.contains(".venv") })
        #expect(!paths.contains { $0.hasPrefix("Sample.xcodeproj/") })
    }

    @Test func pythonCacheDirectoriesAreExcluded() throws {
        let root = try makeTree()
        let paths = ProjectFileFilter.files(root: root).map(\.relativePath)
        #expect(!paths.contains { $0.contains("__pycache__") })
    }

    @Test func nodeModulesIsExcluded() throws {
        let root = try makeTree()
        let paths = ProjectFileFilter.files(root: root).map(\.relativePath)
        #expect(!paths.contains { $0.contains("node_modules") })
    }

    @Test func assetCatalogsAreListedAsLeaves() throws {
        let root = try makeTree()
        let paths = ProjectFileFilter.files(root: root).map(\.relativePath)
        #expect(paths.contains("App/Assets.xcassets"))
        #expect(!paths.contains { $0.hasSuffix("Contents.json") })
        #expect(!paths.contains { $0.contains(".appiconset") })
    }

    @Test func filesTheNavigatorShowsAreIndexed() throws {
        let root = try Fixtures.tempDirectory()
        let sources = root.appendingPathComponent("Sources")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        var flagged = sources.appendingPathComponent("Flagged.swift")
        try Data("x".utf8).write(to: flagged)
        var values = URLResourceValues()
        values.isHidden = true
        try flagged.setResourceValues(values)

        let package = try Fixtures.tempDirectory()
        try FileManager.default.createDirectory(at: package.appendingPathComponent("Sources"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: package.appendingPathComponent("Sources/SharedThing.swift"))
        let dependency = PackageDependency(
            identity: "shared",
            name: "SharedKit",
            version: "local",
            checkoutURL: package,
            isLocal: true
        )

        let paths = FileFinder.files(root: root, dependencies: [dependency]).map(\.relativePath)
        #expect(paths.contains("Sources/Flagged.swift"))
        #expect(paths.contains("SharedKit/Sources/SharedThing.swift"))
    }

    @Test func sourceExtensionsAreRecognised() throws {
        for name in ["A.swift", "A.m", "A.h", "Info.plist", "a.json", "a.xcconfig", "a.md"] {
            let file = FinderFile(url: URL(fileURLWithPath: "/tmp/\(name)"), name: name, relativePath: name)
            #expect(ProjectFileFilter.isSourceFile(file))
        }
        let other = FinderFile(url: URL(fileURLWithPath: "/tmp/a.png"), name: "a.png", relativePath: "a.png")
        #expect(!ProjectFileFilter.isSourceFile(other))
    }
}

struct FinderEmptyQueryOrderTests {
    private func file(_ path: String) -> FinderFile {
        FinderFile(url: URL(fileURLWithPath: "/root/\(path)"), name: (path as NSString).lastPathComponent, relativePath: path)
    }

    @Test func openDocumentsComeFirstInTabOrder() {
        let files = [file("Alpha.swift"), file("Beta.swift"), file("Gamma.swift")]
        let open = [
            URL(fileURLWithPath: "/root/Gamma.swift"),
            URL(fileURLWithPath: "/root/Alpha.swift"),
        ]
        let results = FuzzyMatcher.rank(files, query: "", openURLs: open)
        #expect(results.prefix(2).map(\.file.name) == ["Gamma.swift", "Alpha.swift"])
        #expect(results.last?.file.name == "Beta.swift")
    }

    @Test func sourceFilesRankAboveOtherFiles() {
        let files = [file("a.png"), file("z.swift"), file("b.json")]
        let results = FuzzyMatcher.rank(files, query: "", openURLs: [])
        #expect(results.map(\.file.name) == ["b.json", "z.swift", "a.png"])
    }

    @Test func resultCountIsCapped() {
        let files = (0..<500).map { file("File\($0).swift") }
        #expect(FuzzyMatcher.rank(files, query: "", openURLs: []).count == FuzzyMatcher.resultLimit)
        #expect(FuzzyMatcher.rank(files, query: "file", openURLs: []).count == FuzzyMatcher.resultLimit)
    }
}


struct FuzzyMatcherTierTests {
    private func file(_ path: String) -> FinderFile {
        FinderFile(url: URL(fileURLWithPath: "/root/\(path)"), name: (path as NSString).lastPathComponent, relativePath: path)
    }

    @Test func loginRanksPrefixMatchesAboveScatteredAndSubstringMatches() {
        let files = [
            file("Logic/Auth/ViewModels/LogoutIntent.swift"),
            file("DesignAssets/Laundry Login Mockup and Asset Guide.png"),
            file("Logic/Auth/ViewModels/LoginViewModel.swift"),
            file("Logic/Auth/ViewModels/LoginIntent.swift"),
            file("Core/Extensions/Helpers/LoginGate.swift"),
        ]
        let names = FuzzyMatcher.rank(files, query: "login").map(\.file.name)

        let loginCount = names.prefix { $0.hasPrefix("Login") }.count
        #expect(loginCount == 3)
        let logout = try! #require(names.firstIndex(of: "LogoutIntent.swift"))
        let mockup = try! #require(names.firstIndex(of: "Laundry Login Mockup and Asset Guide.png"))
        #expect(logout >= loginCount)
        #expect(mockup >= loginCount)
    }

    @Test func gemfRanksGemfileFirst() {
        let files = [file("Gemfile.lock"), file("Gemfile"), file("Config/Gemfile.swift")]
        #expect(FuzzyMatcher.rank(files, query: "gemf").first?.file.name == "Gemfile")
    }

    @Test func avmFindsTheViewModelBySubsequence() {
        let files = [
            file("Logic/Addresses/ViewModels/AddressesViewModel.swift"),
            file("Logic/Order/ViewModels/OrderViewModel.swift"),
        ]
        let results = FuzzyMatcher.rank(files, query: "avm")
        #expect(results.first?.file.name == "AddressesViewModel.swift")
        #expect(results.first?.nameIndices.isEmpty == false)
    }

    @Test func exactNameBeatsPrefix() {
        let files = [file("Login.swift"), file("LoginViewModel.swift")]
        #expect(FuzzyMatcher.rank(files, query: "login").first?.file.name == "Login.swift")
    }

    @Test func contiguousSubstringBeatsScatteredMatch() {
        let files = [file("LogItemNote.swift"), file("MyLogin.swift")]
        let names = FuzzyMatcher.rank(files, query: "login").map(\.file.name)
        #expect(names.first == "MyLogin.swift")
    }

    @Test func wordBoundaryStartBeatsMidWord() {
        let files = [file("Prelogin.swift"), file("UserLogin.swift")]
        let names = FuzzyMatcher.rank(files, query: "login").map(\.file.name)
        #expect(names.first == "UserLogin.swift")
    }

    @Test func pathOnlyMatchesComeLast() {
        let files = [file("Logic/Login/Store.swift"), file("Login.swift")]
        let names = FuzzyMatcher.rank(files, query: "login").map(\.file.name)
        #expect(names == ["Login.swift", "Store.swift"])
    }
}
