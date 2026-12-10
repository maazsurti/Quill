import AppKit
import CodeEditSourceEditor
import CodeEditTextView
import LanguageServerProtocol
import SwiftUI

struct CompletionEntry: CodeSuggestionEntry, Sendable {
    let item: CompletionItem
    let identifier: String
    var matchedRanges: [NSRange] = []

    var label: String { item.label }
    var detail: String? { item.labelDetails?.detail ?? item.detail }
    var documentation: String? { Self.plain(item.documentation) }
    var pathComponents: [String]? { nil }
    var targetPosition: CursorPosition? { nil }
    var sourcePreview: String? { nil }
    var deprecated: Bool { item.deprecated ?? false }
    var matchedLabelRanges: [NSRange] { matchedRanges }
    var trailingDetail: String? { item.labelDetails?.description }

    var image: SwiftUI.Image {
        SwiftUI.Image(systemName: symbolName)
    }

    var imageColor: SwiftUI.Color {
        Self.color(for: item.kind)
    }

    var badge: String? { Self.badge(for: item.kind) }

    var insertText: String {
        switch item.textEdit {
        case .optionA(let textEdit): return textEdit.newText
        case .optionB(let replaceEdit): return replaceEdit.newText
        case .none: return item.insertText ?? item.label
        }
    }

    var isSnippet: Bool {
        item.insertTextFormat == .snippet
    }

    var textEditRange: LSPRange? {
        switch item.textEdit {
        case .optionA(let textEdit): return textEdit.range
        case .optionB(let replaceEdit): return replaceEdit.insert
        case .none: return nil
        }
    }

    var additionalTextEdits: [TextEdit] { item.additionalTextEdits ?? [] }

    func withMatches(_ ranges: [NSRange]) -> CompletionEntry {
        var copy = self
        copy.matchedRanges = ranges
        return copy
    }

    private var symbolName: String {
        switch item.kind {
        case .function: "f.square.fill"
        case .method: "m.square.fill"
        case .constructor: "c.square.fill"
        case .field: "f.circle.fill"
        case .property: "p.square.fill"
        case .variable: "v.square.fill"
        case .class: "c.square.fill"
        case .struct: "s.square.fill"
        case .enumMember: "e.circle.fill"
        case .enum: "e.square.fill"
        case .interface, .typeParameter: "t.square.fill"
        case .module: "m.square.fill"
        case .keyword: "k.square.fill"
        case .constant: "c.circle.fill"
        case .operator: "o.square.fill"
        case .snippet: "curlybraces.square.fill"
        default: "questionmark.square.fill"
        }
    }

    private static func badge(for kind: CompletionItemKind?) -> String? {
        switch kind {
        case .method: "M"
        case .function: "F"
        case .constructor: "I"
        case .field: "F"
        case .property: "P"
        case .variable: "V"
        case .class: "C"
        case .struct: "S"
        case .enum, .enumMember: "E"
        case .interface: "P"
        case .typeParameter: "T"
        case .module: "M"
        case .keyword: "K"
        case .constant: "C"
        case .operator: "O"
        case .snippet: "S"
        case .value: "V"
        case .event: "E"
        case .file: "F"
        case .reference: "R"
        case .folder: "D"
        case .color: "C"
        case .unit: "U"
        case .text: "A"
        default: nil
        }
    }

    private static func color(for kind: CompletionItemKind?) -> SwiftUI.Color {
        switch kind {
        case .function, .method, .constructor: return SwiftUI.Color(red: 0.64, green: 0.36, blue: 0.72)
        case .field, .property: return SwiftUI.Color(red: 0.30, green: 0.63, blue: 0.62)
        case .variable: return SwiftUI.Color(red: 0.42, green: 0.60, blue: 0.35)
        case .class, .struct, .enum, .interface, .typeParameter: return SwiftUI.Color(red: 0.55, green: 0.42, blue: 0.72)
        case .keyword: return SwiftUI.Color(red: 0.80, green: 0.45, blue: 0.35)
        case .constant, .enumMember: return SwiftUI.Color(red: 0.39, green: 0.51, blue: 0.78)
        case .module: return SwiftUI.Color(red: 0.55, green: 0.55, blue: 0.60)
        case .snippet: return SwiftUI.Color(red: 0.45, green: 0.45, blue: 0.55)
        default: return SwiftUI.Color(red: 0.50, green: 0.50, blue: 0.55)
        }
    }

    private static func plain(_ documentation: TwoTypeOption<String, MarkupContent>?) -> String? {
        switch documentation {
        case .optionA(let text): return text
        case .optionB(let content): return content.value
        case .none: return nil
        }
    }
}

enum PositionMap {
    static func lineStarts(in text: String) -> [Int] {
        var starts: [Int] = [0]
        var index = 0
        for scalar in text.unicodeScalars {
            index += 1
            if scalar == "\n" {
                starts.append(index)
            }
        }
        return starts
    }

    static func offset(of position: Position, starts: [Int], length: Int) -> Int {
        guard position.line >= 0, position.line < starts.count else { return length }
        let start = starts[position.line]
        let end = position.line + 1 < starts.count ? starts[position.line + 1] - 1 : length
        return min(max(start, start + position.character), max(start, end))
    }

    static func isIdentifierCharacter(_ value: unichar) -> Bool {
        (value >= 97 && value <= 122)
            || (value >= 65 && value <= 90)
            || (value >= 48 && value <= 57)
            || value == 95
    }

    static func identifierRange(in text: NSString, at offset: Int) -> NSRange? {
        guard offset >= 0, offset < text.length, isIdentifierCharacter(text.character(at: offset)) else { return nil }
        var start = offset
        var end = offset + 1
        while start > 0, isIdentifierCharacter(text.character(at: start - 1)) {
            start -= 1
        }
        while end < text.length, isIdentifierCharacter(text.character(at: end)) {
            end += 1
        }
        return NSRange(location: start, length: end - start)
    }

    static func position(of offset: Int, starts: [Int]) -> Position {
        guard !starts.isEmpty else { return Position(line: 0, character: 0) }
        var low = 0
        var high = starts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if starts[mid] <= offset {
                low = mid
            } else {
                high = mid - 1
            }
        }
        return Position(line: low, character: max(0, offset - starts[low]))
    }
}
