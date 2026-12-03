import Foundation
import SwiftTreeSitter
import TreeSitterSwift
import TreeSitterJSON

public enum TreeSitterLanguage: String, CaseIterable, Hashable {
    case swift
    case json
    case html
    case javascript
    case typescript
    case jsx
    case tsx
    case jsdoc
    case python
    case ruby
    case plainText
}

public struct CodeLanguage {
    public let id: TreeSitterLanguage
    public let name: String
    public let extensions: Set<String>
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
        default:
            return nil
        }
    }

    public static let swift = CodeLanguage(
        id: .swift,
        name: "swift",
        extensions: ["swift"],
        lineCommentString: "//",
        rangeCommentStrings: ("/*", "*/"),
        additionalHighlights: nil,
        queryResource: "swift-highlights"
    )

    public static let json = CodeLanguage(
        id: .json,
        name: "json",
        extensions: ["json"],
        lineCommentString: "",
        rangeCommentStrings: ("", ""),
        additionalHighlights: nil,
        queryResource: "json-highlights"
    )

    public static let html = CodeLanguage(id: .html, name: "html", extensions: ["html"], lineCommentString: "", rangeCommentStrings: ("<!--", "-->"), additionalHighlights: nil, queryResource: nil)
    public static let javascript = CodeLanguage(id: .javascript, name: "javascript", extensions: ["js"], lineCommentString: "//", rangeCommentStrings: ("/*", "*/"), additionalHighlights: nil, queryResource: nil)
    public static let typescript = CodeLanguage(id: .typescript, name: "typescript", extensions: ["ts"], lineCommentString: "//", rangeCommentStrings: ("/*", "*/"), additionalHighlights: nil, queryResource: nil)
    public static let jsx = CodeLanguage(id: .jsx, name: "jsx", extensions: ["jsx"], lineCommentString: "//", rangeCommentStrings: ("/*", "*/"), additionalHighlights: nil, queryResource: nil)
    public static let tsx = CodeLanguage(id: .tsx, name: "tsx", extensions: ["tsx"], lineCommentString: "//", rangeCommentStrings: ("/*", "*/"), additionalHighlights: nil, queryResource: nil)
    public static let jsdoc = CodeLanguage(id: .jsdoc, name: "jsdoc", extensions: [], lineCommentString: "", rangeCommentStrings: ("", ""), additionalHighlights: nil, queryResource: nil)
    public static let python = CodeLanguage(id: .python, name: "python", extensions: ["py"], lineCommentString: "#", rangeCommentStrings: ("'''", "'''"), additionalHighlights: nil, queryResource: nil)
    public static let ruby = CodeLanguage(id: .ruby, name: "ruby", extensions: ["rb"], lineCommentString: "#", rangeCommentStrings: ("", ""), additionalHighlights: nil, queryResource: nil)
    public static let plainText = CodeLanguage(id: .plainText, name: "plainText", extensions: [], lineCommentString: "", rangeCommentStrings: ("", ""), additionalHighlights: nil, queryResource: nil)

    public static let allLanguages: [CodeLanguage] = [
        .swift, .json, .html, .javascript, .typescript, .jsx, .tsx, .jsdoc, .python, .ruby, .plainText
    ]

    public static func language(for url: URL) -> CodeLanguage {
        let fileExtension = url.pathExtension.lowercased()
        guard !fileExtension.isEmpty else { return .plainText }
        return allLanguages.first { $0.extensions.contains(fileExtension) } ?? .plainText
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
