import Foundation
import SwiftTreeSitter
import Testing
import TreeSitterSwift
import QuillLanguages

struct QuillLanguagesTests {
    @Test func swiftSourceParsesToASyntaxTree() throws {
        let language = try #require(CodeLanguage.swift.language)
        let parser = Parser()
        try parser.setLanguage(language)
        let source = """
        import SwiftUI

        struct Sample: View {
            let count: Int = 42
            var body: some View {
                Text("Hello")
            }
        }
        """
        let tree = try #require(parser.parse(source))
        let root = try #require(tree.rootNode)
        #expect(root.nodeType == "source_file")
        #expect((root.childCount) > 0)
        #expect(root.hasError == false)
    }

    @Test func swiftHighlightQueryLoadsAndCapturesTokens() throws {
        let language = try #require(CodeLanguage.swift.language)
        let query = try #require(TreeSitterModel.shared.query(for: .swift))
        let parser = Parser()
        try parser.setLanguage(language)
        let source = """
        struct Sample {
            let count: Int = 42
            func greet() -> String { "Hello" }
        }
        """
        let tree = try #require(parser.parse(source))
        let cursor = query.execute(node: tree.rootNode!, in: tree)
        var captures: Set<String> = []
        for match in cursor {
            for capture in match.captures {
                if let name = capture.name {
                    captures.insert(name)
                }
            }
        }
        #expect(captures.contains("keyword"))
        #expect(captures.contains("type"))
        #expect(captures.contains("string"))
        #expect(captures.contains("number"))
    }

    @Test func jsonSourceParsesAndHighlights() throws {
        let language = try #require(CodeLanguage.json.language)
        let parser = Parser()
        try parser.setLanguage(language)
        let tree = try #require(parser.parse("{\"key\": [1, true, null]}"))
        #expect(tree.rootNode?.nodeType == "document")
        let query = try #require(TreeSitterModel.shared.query(for: .json))
        let cursor = query.execute(node: tree.rootNode!, in: tree)
        var captures: Set<String> = []
        for match in cursor {
            for capture in match.captures {
                if let name = capture.name { captures.insert(name) }
            }
        }
        #expect(captures.contains("string"))
        #expect(captures.contains("number"))
    }

    @Test func unknownFileTypesFallBackToPlainText() {
        #expect(CodeLanguage.language(for: URL(fileURLWithPath: "/tmp/a.swift")).id == .swift)
        #expect(CodeLanguage.language(for: URL(fileURLWithPath: "/tmp/a.json")).id == .json)
        #expect(CodeLanguage.language(for: URL(fileURLWithPath: "/tmp/a.rb")).id == .ruby)
        #expect(CodeLanguage.language(for: URL(fileURLWithPath: "/tmp/a.xyz")).id == .plainText)
        #expect(CodeLanguage.language(for: URL(fileURLWithPath: "/tmp/Makefile")).id == .make)
        #expect(CodeLanguage.plainText.language == nil)
        #expect(TreeSitterModel.shared.query(for: .plainText) == nil)
    }

    @Test func swiftAndJSONUseDistinctParsers() throws {
        let swift = try #require(CodeLanguage.swift.language)
        let json = try #require(CodeLanguage.json.language)
        let parser = Parser()
        try parser.setLanguage(swift)
        #expect(parser.parse("struct A {}")?.rootNode?.nodeType == "source_file")
        try parser.setLanguage(json)
        #expect(parser.parse("{}")?.rootNode?.nodeType == "document")
    }
}

struct QuillLanguageSample: Sendable {
    let fileName: String
    let language: TreeSitterLanguage
    let source: String
    let expectedCaptures: Set<String>
}

struct QuillLanguageHighlightTests {
    static let samples: [QuillLanguageSample] = [
        QuillLanguageSample(
            fileName: "Info.plist",
            language: .xml,
            source: "<plist version=\"1.0\"><dict><key>Name</key><string>Quill</string></dict></plist>",
            expectedCaptures: ["tag"]
        ),
        QuillLanguageSample(
            fileName: "project.yml",
            language: .yaml,
            source: "name: Quill\ntargets:\n  app: Quill\n",
            expectedCaptures: ["property"]
        ),
        QuillLanguageSample(
            fileName: "Package.resolved",
            language: .json,
            source: "{\"pins\": [{\"identity\": \"swift-log\"}]}",
            expectedCaptures: ["string"]
        ),
        QuillLanguageSample(
            fileName: "README.md",
            language: .markdown,
            source: "# Title\n\nSome **bold** and *italic* text.\n",
            expectedCaptures: ["keyword"]
        ),
        QuillLanguageSample(
            fileName: "Fastfile",
            language: .ruby,
            source: "lane :beta do\n  gym(scheme: \"Quill\")\nend\n",
            expectedCaptures: ["method"]
        ),
        QuillLanguageSample(
            fileName: "build.sh",
            language: .bash,
            source: "#!/bin/bash\nset -e\nxcodebuild -scheme Quill build\n",
            expectedCaptures: ["function"]
        ),
        QuillLanguageSample(
            fileName: "build.py",
            language: .python,
            source: "def build(scheme: str) -> None:\n    print(scheme)\n",
            expectedCaptures: ["keyword"]
        ),
        QuillLanguageSample(
            fileName: "Quill-Bridging-Header.h",
            language: .objc,
            source: "@interface QLLBuild : NSObject\n@property (nonatomic, copy) NSString *scheme;\n@end\n",
            expectedCaptures: ["keyword"]
        ),
        QuillLanguageSample(
            fileName: "Cargo.toml",
            language: .toml,
            source: "[package]\nname = \"quill\"\nversion = \"0.1\"\n",
            expectedCaptures: ["property"]
        ),
        QuillLanguageSample(
            fileName: "Quill.ini",
            language: .ini,
            source: "[build]\nscheme = Quill\n",
            expectedCaptures: ["property"]
        ),
        QuillLanguageSample(
            fileName: "Makefile",
            language: .make,
            source: "APP := Quill\n\nbuild:\n\txcodebuild -scheme $(APP) build\n",
            expectedCaptures: ["variable"]
        )
    ]

    @Test(arguments: QuillLanguageHighlightTests.samples)
    func sampleDetectsHighlightsAndCompiles(_ sample: QuillLanguageSample) throws {
        let url = URL(fileURLWithPath: "/tmp/\(sample.fileName)")
        #expect(CodeLanguage.language(for: url).id == sample.language)

        let codeLanguage = try #require(CodeLanguage.allLanguages.first(where: { $0.id == sample.language }))
        let treeSitterLanguage = try #require(codeLanguage.language)
        let query = try #require(TreeSitterModel.shared.query(for: sample.language))

        let parser = Parser()
        try parser.setLanguage(treeSitterLanguage)
        let tree = try #require(parser.parse(sample.source))
        let root = try #require(tree.rootNode)

        var captures: Set<String> = []
        for match in query.execute(node: root, in: tree) {
            for capture in match.captures {
                if let name = capture.name { captures.insert(name) }
            }
        }
        #expect(!captures.isDisjoint(with: sample.expectedCaptures), "\(sample.fileName) produced \(captures)")
    }

    @Test func fileNamesWithoutExtensionsAreDetected() {
        #expect(CodeLanguage.language(for: URL(fileURLWithPath: "/tmp/Makefile")).id == .make)
        #expect(CodeLanguage.language(for: URL(fileURLWithPath: "/tmp/makefile")).id == .make)
        #expect(CodeLanguage.language(for: URL(fileURLWithPath: "/tmp/README")).id == .markdown)
        #expect(CodeLanguage.language(for: URL(fileURLWithPath: "/tmp/Fastfile")).id == .ruby)
        #expect(CodeLanguage.language(for: URL(fileURLWithPath: "/tmp/.gitignore")).id == .ignore)
        #expect(CodeLanguage.language(for: URL(fileURLWithPath: "/tmp/.env")).id == .dotenv)
        #expect(CodeLanguage.language(for: URL(fileURLWithPath: "/tmp/.envrc")).id == .bash)
        #expect(CodeLanguage.language(for: URL(fileURLWithPath: "/tmp/.zshrc")).id == .bash)
        #expect(CodeLanguage.language(for: URL(fileURLWithPath: "/tmp/.gitconfig")).id == .ini)
        #expect(CodeLanguage.language(for: URL(fileURLWithPath: "/tmp/.editorconfig")).id == .ini)
        #expect(CodeLanguage.language(for: URL(fileURLWithPath: "/tmp/Quill.xcconfig")).id == .xcconfig)
        #expect(CodeLanguage.language(for: URL(fileURLWithPath: "/tmp/Localizable.strings")).id == .strings)
        #expect(CodeLanguage.language(for: URL(fileURLWithPath: "/tmp/build.py")).id == .python)
        #expect(CodeLanguage.language(for: URL(fileURLWithPath: "/tmp/Header.h")).id == .objc)
    }

    @Test func commentSyntaxMatchesEachLanguage() {
        #expect(CodeLanguage.xml.rangeCommentStrings == ("<!--", "-->"))
        #expect(CodeLanguage.markdown.rangeCommentStrings == ("<!--", "-->"))
        #expect(CodeLanguage.yaml.lineCommentString == "#")
        #expect(CodeLanguage.bash.lineCommentString == "#")
        #expect(CodeLanguage.ruby.lineCommentString == "#")
        #expect(CodeLanguage.toml.lineCommentString == "#")
        #expect(CodeLanguage.ini.lineCommentString == "#")
        #expect(CodeLanguage.make.lineCommentString == "#")
        #expect(CodeLanguage.objc.lineCommentString == "//")
        #expect(CodeLanguage.python.lineCommentString == "#")
    }

    @Test func shebangDetectionPicksShellAndPython() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let shell = directory.appendingPathComponent("ci")
        try "#!/bin/zsh\nxcodebuild build\n".write(to: shell, atomically: true, encoding: .utf8)
        #expect(CodeLanguage.language(for: shell).id == .bash)

        let python = directory.appendingPathComponent("deploy")
        try "#!/usr/bin/env python3\nprint(1)\n".write(to: python, atomically: true, encoding: .utf8)
        #expect(CodeLanguage.language(for: python).id == .python)
    }

    @Test func markdownInlineGrammarHighlightsEmphasisAndLinks() throws {
        let codeLanguage = try #require(CodeLanguage.allLanguages.first(where: { $0.id == .markdownInline }))
        let language = try #require(codeLanguage.language)
        let query = try #require(TreeSitterModel.shared.query(for: .markdownInline))
        let parser = Parser()
        try parser.setLanguage(language)
        let source = "Some **bold**, *italic*, ~struck~ and a [link](https://example.com)."
        let tree = try #require(parser.parse(source))
        let root = try #require(tree.rootNode)
        var captures: Set<String> = []
        for match in query.execute(node: root, in: tree) {
            for capture in match.captures {
                if let name = capture.name { captures.insert(name) }
            }
        }
        #expect(captures.contains("strong"))
        #expect(captures.contains("emphasis"))
        #expect(captures.contains("type"))
    }
}
