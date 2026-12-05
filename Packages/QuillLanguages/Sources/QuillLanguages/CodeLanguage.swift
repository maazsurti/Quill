import Foundation
import SwiftTreeSitter
import TreeSitterSwift
import TreeSitterJSON
import TreeSitterXML
import TreeSitterYAML
import TreeSitterMarkdown
import TreeSitterMarkdownInline
import TreeSitterBash
import TreeSitterJavaScript
import TreeSitterRuby
import TreeSitterObjc
import TreeSitterPython
import TreeSitterTOML
import TreeSitterIni
import TreeSitterMake

public enum TreeSitterLanguage: String, CaseIterable, Hashable, Sendable {
    case swift
    case json
    case xml
    case yaml
    case markdown
    case markdownInline = "markdown_inline"
    case bash
    case javascript
    case ruby
    case objc
    case python
    case toml
    case ini
    case make
    case xcconfig
    case dotenv
    case strings
    case ignore
    case plainText
}

public struct CodeLanguage {
    public let id: TreeSitterLanguage
    public let name: String
    public let extensions: Set<String>
    public let fileNames: Set<String>
    public let lineCommentString: String
    public let rangeCommentStrings: (String, String)
    public let additionalHighlights: Set<String>?
    public let queryResource: String?

    public var language: Language? {
        switch id {
        case .swift:
            return Language(language: tree_sitter_swift())
        case .json:
            return Language(language: tree_sitter_json())
        case .xml:
            return Language(language: tree_sitter_xml())
        case .yaml:
            return Language(language: tree_sitter_yaml())
        case .markdown:
            return Language(language: tree_sitter_markdown())
        case .markdownInline:
            return Language(language: tree_sitter_markdown_inline())
        case .bash:
            return Language(language: tree_sitter_bash())
        case .javascript:
            return Language(language: tree_sitter_javascript())
        case .ruby:
            return Language(language: tree_sitter_ruby())
        case .objc:
            return Language(language: tree_sitter_objc())
        case .python:
            return Language(language: tree_sitter_python())
        case .toml:
            return Language(language: tree_sitter_toml())
        case .ini:
            return Language(language: tree_sitter_ini())
        case .make:
            return Language(language: tree_sitter_make())
        case .xcconfig, .dotenv, .strings, .ignore, .plainText:
            return nil
        }
    }

    public static let swift = CodeLanguage(
        id: .swift,
        name: "swift",
        extensions: ["swift", "swiftinterface"],
        fileNames: [],
        lineCommentString: "//",
        rangeCommentStrings: ("/*", "*/"),
        additionalHighlights: nil,
        queryResource: "swift-highlights"
    )

    public static let json = CodeLanguage(
        id: .json,
        name: "json",
        extensions: ["json", "xcstrings", "resolved", "jsonc", "json5", "geojson", "webmanifest", "code-workspace"],
        fileNames: [],
        lineCommentString: "//",
        rangeCommentStrings: ("/*", "*/"),
        additionalHighlights: nil,
        queryResource: "json-highlights"
    )

    public static let xml = CodeLanguage(
        id: .xml,
        name: "xml",
        extensions: ["plist", "entitlements", "xcprivacy", "xml", "storyboard", "xib", "xcscheme", "xcworkspacedata", "svg"],
        fileNames: [],
        lineCommentString: "",
        rangeCommentStrings: ("<!--", "-->"),
        additionalHighlights: nil,
        queryResource: "xml-highlights"
    )

    public static let yaml = CodeLanguage(
        id: .yaml,
        name: "yaml",
        extensions: ["yml", "yaml"],
        fileNames: [],
        lineCommentString: "#",
        rangeCommentStrings: ("", ""),
        additionalHighlights: nil,
        queryResource: "yaml-highlights"
    )

    public static let markdown = CodeLanguage(
        id: .markdown,
        name: "markdown",
        extensions: ["md", "markdown", "mdx"],
        fileNames: ["README", "CHANGELOG", "LICENSE"],
        lineCommentString: "",
        rangeCommentStrings: ("<!--", "-->"),
        additionalHighlights: ["injections"],
        queryResource: "markdown-highlights"
    )

    public static let markdownInline = CodeLanguage(
        id: .markdownInline,
        name: "markdown_inline",
        extensions: [],
        fileNames: [],
        lineCommentString: "",
        rangeCommentStrings: ("<!--", "-->"),
        additionalHighlights: nil,
        queryResource: "markdown-inline-highlights"
    )

    public static let bash = CodeLanguage(
        id: .bash,
        name: "shell",
        extensions: ["sh", "bash", "zsh", "command"],
        fileNames: [".zshrc", ".zprofile", ".zshenv", ".bashrc", ".bash_profile", ".profile", ".aliases"],
        lineCommentString: "#",
        rangeCommentStrings: ("", ""),
        additionalHighlights: nil,
        queryResource: "bash-highlights"
    )

    public static let javascript = CodeLanguage(
        id: .javascript,
        name: "javascript",
        extensions: ["js", "mjs", "cjs"],
        fileNames: [],
        lineCommentString: "//",
        rangeCommentStrings: ("/*", "*/"),
        additionalHighlights: nil,
        queryResource: "javascript-highlights"
    )

    public static let ruby = CodeLanguage(
        id: .ruby,
        name: "ruby",
        extensions: ["rb"],
        fileNames: ["Fastfile", "Appfile", "Matchfile", "Pluginfile", "Gemfile", "Podfile", "Dangerfile", "Brewfile"],
        lineCommentString: "#",
        rangeCommentStrings: ("=begin", "=end"),
        additionalHighlights: nil,
        queryResource: "ruby-highlights"
    )

    public static let objc = CodeLanguage(
        id: .objc,
        name: "objective-c",
        extensions: ["m", "mm", "h", "c"],
        fileNames: [],
        lineCommentString: "//",
        rangeCommentStrings: ("/*", "*/"),
        additionalHighlights: nil,
        queryResource: "objc-highlights"
    )

    public static let python = CodeLanguage(
        id: .python,
        name: "python",
        extensions: ["py"],
        fileNames: [],
        lineCommentString: "#",
        rangeCommentStrings: ("\"\"\"", "\"\"\""),
        additionalHighlights: nil,
        queryResource: "python-highlights"
    )

    public static let toml = CodeLanguage(
        id: .toml,
        name: "toml",
        extensions: ["toml"],
        fileNames: ["Cargo.lock"],
        lineCommentString: "#",
        rangeCommentStrings: ("", ""),
        additionalHighlights: nil,
        queryResource: "toml-highlights"
    )

    public static let ini = CodeLanguage(
        id: .ini,
        name: "ini",
        extensions: ["ini", "cfg", "conf"],
        fileNames: [".gitconfig", ".editorconfig", ".gitmodules"],
        lineCommentString: "#",
        rangeCommentStrings: ("", ""),
        additionalHighlights: nil,
        queryResource: "ini-highlights"
    )

    public static let make = CodeLanguage(
        id: .make,
        name: "make",
        extensions: ["mk"],
        fileNames: ["Makefile", "makefile", "GNUmakefile"],
        lineCommentString: "#",
        rangeCommentStrings: ("", ""),
        additionalHighlights: nil,
        queryResource: "make-highlights"
    )

    public static let xcconfig = CodeLanguage(
        id: .xcconfig,
        name: "xcconfig",
        extensions: ["xcconfig"],
        fileNames: [],
        lineCommentString: "//",
        rangeCommentStrings: ("/*", "*/"),
        additionalHighlights: nil,
        queryResource: nil
    )

    public static let dotenv = CodeLanguage(
        id: .dotenv,
        name: "dotenv",
        extensions: ["env"],
        fileNames: [".env", ".env.local", ".env.development", ".env.production"],
        lineCommentString: "#",
        rangeCommentStrings: ("", ""),
        additionalHighlights: nil,
        queryResource: nil
    )

    public static let strings = CodeLanguage(
        id: .strings,
        name: "strings",
        extensions: ["strings"],
        fileNames: [],
        lineCommentString: "",
        rangeCommentStrings: ("/*", "*/"),
        additionalHighlights: nil,
        queryResource: nil
    )

    public static let ignore = CodeLanguage(
        id: .ignore,
        name: "ignore",
        extensions: ["gitignore", "gitattributes", "dockerignore", "npmignore", "cursorignore"],
        fileNames: [".gitignore", ".gitattributes", ".dockerignore", ".npmignore", ".cursorignore"],
        lineCommentString: "#",
        rangeCommentStrings: ("", ""),
        additionalHighlights: nil,
        queryResource: nil
    )

    public static let plainText = CodeLanguage(id: .plainText, name: "plainText", extensions: [], fileNames: [], lineCommentString: "", rangeCommentStrings: ("", ""), additionalHighlights: nil, queryResource: nil)

    public static let allLanguages: [CodeLanguage] = [
        .swift, .json, .xml, .yaml, .markdown, .markdownInline, .bash, .javascript, .ruby, .objc, .python,
        .toml, .ini, .make, .xcconfig, .dotenv, .strings, .ignore, .plainText
    ]

    public static func language(for url: URL) -> CodeLanguage {
        let fileExtension = url.pathExtension.lowercased()
        if !fileExtension.isEmpty,
           let match = allLanguages.first(where: { $0.extensions.contains(fileExtension) }) {
            return match
        }
        let fileName = url.lastPathComponent
        let lowercasedName = fileName.lowercased()
        if let match = allLanguages.first(where: { $0.fileNames.contains(where: { $0.lowercased() == lowercasedName }) }) {
            return match
        }
        if lowercasedName == ".env" || lowercasedName.hasPrefix(".env.") { return .dotenv }
        if lowercasedName == ".envrc" { return .bash }
        if fileExtension.isEmpty, let match = shebangLanguage(for: url) {
            return match
        }
        return .plainText
    }

    private static func shebangLanguage(for url: URL) -> CodeLanguage? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 256),
              let line = String(data: data, encoding: .utf8)?.split(separator: "\n").first,
              line.hasPrefix("#!")
        else {
            return nil
        }
        var parts = line.dropFirst(2).split(separator: " ").map(String.init)
        if let first = parts.first, first.hasSuffix("/env") {
            parts.removeFirst()
        }
        let interpreter = parts
            .first?
            .split(separator: "/")
            .last
            .map(String.init)?
            .lowercased()
        switch interpreter {
        case "sh", "bash", "zsh":
            return .bash
        case "python", "python3":
            return .python
        case "ruby":
            return .ruby
        default:
            return nil
        }
    }

    public static func injectedLanguage(named name: String) -> CodeLanguage? {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return nil }
        if let match = allLanguages.first(where: { $0.id.rawValue == key }) {
            return match
        }
        switch key {
        case "sh", "bash", "zsh", "shell", "console":
            return .bash
        case "py", "python3":
            return .python
        case "js":
            return .javascript
        case "rb":
            return .ruby
        case "yml":
            return .yaml
        case "md":
            return .markdown
        case "objective-c", "objectivec", "objc", "m", "mm", "c", "h":
            return .objc
        case "plist", "entitlements", "svg", "storyboard", "xib":
            return .xml
        default:
            return allLanguages.first(where: { $0.extensions.contains(key) })
        }
    }

    public func queryURL() -> URL? {
        guard let queryResource, let root = Bundle.module.resourceURL else { return nil }
        let url = root.appendingPathComponent("Resources").appendingPathComponent("\(queryResource).scm")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
}

extension CodeLanguage: Hashable {
    public static func == (lhs: CodeLanguage, rhs: CodeLanguage) -> Bool {
        lhs.id == rhs.id
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}
