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
        #expect(CodeLanguage.language(for: URL(fileURLWithPath: "/tmp/Makefile")).id == .plainText)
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
