import Foundation
import SwiftUI
import Testing

struct FileIconTests {
    @Test func swiftUsesSwiftSymbolInOrange() {
        let spec = FileIcon.spec(for: URL(fileURLWithPath: "/tmp/App.swift"), isDirectory: false)
        #expect(spec.symbol == "swift")
        #expect(spec.tone == .orange)
    }

    @Test func foldersUseFolderSymbolInBlue() {
        let folder = FileIcon.spec(for: URL(fileURLWithPath: "/tmp/Sources"), isDirectory: true)
        #expect(folder.symbol == "folder.fill")
        #expect(folder.tone == .folderBlue)

        let assets = FileIcon.spec(for: URL(fileURLWithPath: "/tmp/Assets.xcassets"), isDirectory: true)
        #expect(assets.symbol == "photo.on.rectangle.angled")
        #expect(assets.tone == .folderBlue)

        let project = FileIcon.spec(for: URL(fileURLWithPath: "/tmp/App.xcodeproj"), isDirectory: true)
        #expect(project.symbol == "shippingbox")
        #expect(project.tone == .folderBlue)
    }

    @Test(arguments: [
        ("config.json", "curlybraces", FileIcon.Tone.scarlet),
        ("Info.plist", "tablecells", FileIcon.Tone.steel),
        ("workflow.yml", "curlybraces", FileIcon.Tone.scarlet),
        ("README.md", "doc.plaintext", FileIcon.Tone.steel),
        ("photo.png", "photo", FileIcon.Tone.blue),
        ("logo.svg", "square.fill.on.circle.fill", FileIcon.Tone.blue),
        ("App.entitlements", "checkmark.seal", FileIcon.Tone.amber),
        ("Localizable.xcstrings", "text.quote", FileIcon.Tone.scarlet),
        ("Localizable.strings", "text.quote", FileIcon.Tone.scarlet),
        ("build.sh", "terminal", FileIcon.Tone.steel),
        ("index.html", "chevron.left.forwardslash.chevron.right", FileIcon.Tone.orange),
        ("theme.css", "curlybraces", FileIcon.Tone.teal),
        ("app.js", "chevron.left.forwardslash.chevron.right", FileIcon.Tone.amber),
        ("AppDelegate.m", "m.square", FileIcon.Tone.indigo),
        ("Bridge.h", "h.square", FileIcon.Tone.red),
        ("Package.resolved", "curlybraces", FileIcon.Tone.scarlet),
        ("Program.cs", "doc.plaintext", FileIcon.Tone.steel)
    ])
    func mapsFileTypeToSymbolAndTone(name: String, symbol: String, tone: FileIcon.Tone) {
        let spec = FileIcon.spec(for: URL(fileURLWithPath: "/tmp/" + name), isDirectory: false)
        #expect(spec.symbol == symbol, "symbol for \(name)")
        #expect(spec.tone == tone, "tone for \(name)")
    }

    @Test func matchesCaseInsensitiveExtensions() {
        let upper = FileIcon.spec(for: URL(fileURLWithPath: "/tmp/App.SWIFT"), isDirectory: false)
        #expect(upper.symbol == "swift")
    }

    @Test func dotFilesMapByExactName() {
        #expect(FileIcon.spec(for: URL(fileURLWithPath: "/tmp/.gitignore"), isDirectory: false).symbol
            == "arrow.triangle.branch")
        let license = FileIcon.spec(for: URL(fileURLWithPath: "/tmp/LICENSE"), isDirectory: false)
        #expect(license.symbol == "key.fill")
        #expect(license.tone == .amber)
    }

    @Test func unknownFilesFallBackToPlainDocument() {
        let spec = FileIcon.spec(for: URL(fileURLWithPath: "/tmp/notes.zzz"), isDirectory: false)
        #expect(spec.symbol == "doc")
        #expect(spec.tone == .steel)
    }

    @Test func everyMappedSymbolExistsOnThisSystem() {
        let names = [
            "config.json", "Info.plist", "workflow.yml", "README.md", "photo.png", "photo.jpg",
            "logo.svg", "App.entitlements", "Localizable.xcstrings", "Localizable.strings",
            "build.sh", "setup.zsh", "index.html", "theme.css", "app.js", "app.jsx",
            "main.swift", "Model.m", "Model.h", "Package.resolved", "LICENSE",
            "app.py", "task.rb", "app.go", "notes.txt", "README.rtf", "movie.mp4",
            "sound.wav", "build.xcconfig", "App.xcodeproj", "Scene.xib", "Mesh.metal", "data.csv"
        ]
        for name in names {
            let spec = FileIcon.spec(for: URL(fileURLWithPath: "/tmp/" + name), isDirectory: false)
            #expect(
                NSImage(systemSymbolName: spec.symbol, accessibilityDescription: nil) != nil,
                "missing SF Symbol \(spec.symbol) for \(name)"
            )
        }
    }
}

@MainActor
struct FileTreeExpansionTests {
    @Test func foldersStartCollapsedOnFirstOpen() throws {
        let root = try makeTree()
        let defaults = try makeDefaults()
        let expanded = FileTreeExpansion.load(for: root, defaults: defaults)
        #expect(expanded.isEmpty)

        let nodes = FileTree.build(root: root)
        let rows = FileTree.visibleRows(nodes: nodes, expanded: expanded)
        #expect(rows.map(\.node.name) == ["Nested", "App.swift", "README.md"])
        #expect(rows.first?.isExpanded == false)
    }

    @Test func expansionPersistsPerProjectRoot() throws {
        let root = try makeTree()
        let other = try makeTree()
        let defaults = try makeDefaults()

        FileTreeExpansion.save(["Nested"], for: root, defaults: defaults)
        #expect(FileTreeExpansion.load(for: root, defaults: defaults) == ["Nested"])
        #expect(FileTreeExpansion.load(for: other, defaults: defaults).isEmpty)

        let rows = FileTree.visibleRows(
            nodes: FileTree.build(root: root),
            expanded: FileTreeExpansion.load(for: root, defaults: defaults)
        )
        #expect(rows.map(\.node.name) == ["Nested", "Child.swift", "App.swift", "README.md"])
        #expect(rows[1].depth == 1)
    }

    @Test func keysAreScopedToTheStandardizedRootPath() {
        let first = FileTreeExpansion.defaultsKey(for: URL(fileURLWithPath: "/tmp/A/../Project"))
        let second = FileTreeExpansion.defaultsKey(for: URL(fileURLWithPath: "/tmp/Project"))
        #expect(first == second)
        #expect(first.hasPrefix("Quill.fileTree.expanded."))
    }

    @Test func hidingDotFilesKeepsTheExistingHiddenSet() throws {
        let root = try makeTree()
        let names = FileTree.build(root: root).map(\.name)
        #expect(!names.contains(".hidden"))
        #expect(!names.contains(".git"))
        #expect(names.contains("App.swift"))
    }

    @Test func treeHidesEveryPathTheFinderHides() throws {
        let root = try Fixtures.tempDirectory()
        for folder in ["node_modules", "build", "Pods", "Carthage", "__pycache__", "Sources"] {
            try FileManager.default.createDirectory(
                at: root.appendingPathComponent(folder), withIntermediateDirectories: true
            )
            try "x\n".write(
                to: root.appendingPathComponent(folder).appendingPathComponent("File.swift"),
                atomically: true, encoding: .utf8
            )
        }
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("App.xcodeproj"), withIntermediateDirectories: true
        )
        try "{}".write(
            to: root.appendingPathComponent("App.xcodeproj/project.pbxproj"),
            atomically: true, encoding: .utf8
        )

        let names = FileTree.build(root: root).map(\.name)
        #expect(names == ["Sources"])
    }

    @Test func assetCatalogStaysALeaf() throws {
        let root = try Fixtures.tempDirectory()
        let assets = root.appendingPathComponent("Assets.xcassets")
        try FileManager.default.createDirectory(
            at: assets.appendingPathComponent("AppIcon.appiconset"), withIntermediateDirectories: true
        )
        try "{}".write(
            to: assets.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8
        )

        let nodes = FileTree.build(root: root)
        let catalog = try #require(nodes.first { $0.name == "Assets.xcassets" })
        #expect(catalog.isDirectory == false)
        #expect(catalog.children.isEmpty)
    }

    @Test func relativePathIsComputedFromTheProjectRoot() throws {
        let root = URL(fileURLWithPath: "/tmp/Project")
        let file = URL(fileURLWithPath: "/tmp/Project/Sources/App.swift")
        #expect(FileTree.relativePath(from: root, to: file) == "Sources/App.swift")
        #expect(FileTree.relativePath(from: root, to: root) == "")
    }

    private func makeDefaults() throws -> UserDefaults {
        let name = "quill-filetree-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private func makeTree() throws -> URL {
        let root = try Fixtures.tempDirectory()
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Nested"),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent(".git"),
            withIntermediateDirectories: true
        )
        try "let a = 1\n".write(to: root.appendingPathComponent("App.swift"), atomically: true, encoding: .utf8)
        try "nested\n".write(to: root.appendingPathComponent("Nested/Child.swift"), atomically: true, encoding: .utf8)
        try "readme\n".write(to: root.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        try "secret\n".write(to: root.appendingPathComponent(".hidden"), atomically: true, encoding: .utf8)
        return root
    }
}
