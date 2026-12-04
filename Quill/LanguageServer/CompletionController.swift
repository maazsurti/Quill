import AppKit
import CodeEditSourceEditor
import CodeEditTextView
import LanguageServerProtocol
import QuillLanguageServer
import SwiftUI

@MainActor
final class CompletionController: NSObject, CodeSuggestionDelegate {
    private weak var service: LanguageServerService?
    private var document: OpenDocument?
    private var items: [CompletionEntry] = []
    private var prefixRange: NSRange?
    private var rawPrefix = ""
    private var lineStarts: [Int] = []
    private var cachedEntries: [CompletionEntry] = []
    private var lastRequestID = 0

    init(service: LanguageServerService) {
        self.service = service
    }

    func attach(document: OpenDocument) {
        self.document = document
        items = []
        cachedEntries = []
        prefixRange = nil
        rawPrefix = ""
    }

    nonisolated func completionTriggerCharacters() -> Set<String> {
        ["."]
    }

    func completionSuggestionsRequested(
        textView: TextViewController,
        cursorPosition: CursorPosition
    ) async -> (windowPosition: CursorPosition, items: [CodeSuggestionEntry])? {
        guard let service, let document else { return nil }
        let text = textView.textView.string
        let offset = cursorPosition.range.location
        lineStarts = PositionMap.lineStarts(in: text)
        let position = PositionMap.position(of: offset, starts: lineStarts)
        let prefix = Self.identifierPrefix(in: text, before: offset)
        rawPrefix = prefix.text
        prefixRange = prefix.range
        lastRequestID += 1
        let requestID = lastRequestID

        guard let result = await service.completion(
            url: document.url,
            position: position,
            triggerKind: prefix.text.isEmpty ? .invoked : .invoked,
            triggerCharacter: nil
        ) else { return nil }
        guard requestID == lastRequestID else { return nil }

        let entries = result.items.map { CompletionEntry(item: $0, identifier: $0.label) }
        items = entries
        cachedEntries = Self.ranked(entries, prefix: rawPrefix)
        guard !cachedEntries.isEmpty else { return nil }

        let windowPosition = CursorPosition(range: NSRange(location: offset, length: 0))
        return (windowPosition, Array(cachedEntries.prefix(200)))
    }

    func completionOnCursorMove(
        textView: TextViewController,
        cursorPosition: CursorPosition
    ) -> [CodeSuggestionEntry]? {
        guard !items.isEmpty else { return nil }
        let text = textView.textView.string
        let offset = cursorPosition.range.location
        let prefix = Self.identifierPrefix(in: text, before: offset)
        guard prefix.text != rawPrefix || prefix.range == prefixRange else {
            return nil
        }
        rawPrefix = prefix.text
        prefixRange = prefix.range
        guard !prefix.text.isEmpty else { return nil }
        let filtered = Self.ranked(items, prefix: prefix.text)
        return filtered.isEmpty ? nil : Array(filtered.prefix(200))
    }

    func completionWindowApplyCompletion(
        item: CodeSuggestionEntry,
        textView: TextViewController,
        cursorPosition: CursorPosition?
    ) {
        guard let entry = item as? CompletionEntry,
              let textView = textView.textView else { return }
        let text = textView.string
        let starts = PositionMap.lineStarts(in: text)
        let caret = textView.selectionManager.textSelections.first?.range.location ?? text.count

        var range: NSRange
        if let editRange = entry.textEditRange {
            range = NSRange(
                location: PositionMap.offset(of: editRange.start, starts: starts, length: text.count),
                length: max(0, PositionMap.offset(of: editRange.end, starts: starts, length: text.count)
                    - PositionMap.offset(of: editRange.start, starts: starts, length: text.count))
            )
        } else if let prefixRange {
            range = prefixRange
        } else {
            range = NSRange(location: caret, length: 0)
        }
        guard range.location <= text.count, range.location + range.length <= text.count else { return }

        let insertion = entry.isSnippet
            ? SnippetText.plainText(from: entry.insertText)
            : entry.insertText
        let undo = textView.undoManager
        undo?.beginUndoGrouping()
        textView.replaceCharacters(in: range, with: insertion)
        if entry.isSnippet {
            let placeholders = SnippetText.placeholders(in: entry.insertText)
            if let first = placeholders.first {
                let selection = NSRange(
                    location: range.location + first.offset + (first.offset > 0 ? 0 : 0),
                    length: first.length
                )
                textView.selectionManager.setSelectedRange(
                    NSRange(location: selection.location, length: selection.length)
                )
            }
        }
        undo?.endUndoGrouping()
        textView.window?.makeFirstResponder(textView)
        items = []
        cachedEntries = []
        prefixRange = nil
        rawPrefix = ""
    }

    func completionWindowDidClose() {
        items = []
        cachedEntries = []
        prefixRange = nil
        rawPrefix = ""
    }

    func completionWindowDidSelect(item: CodeSuggestionEntry) {
        guard let entry = item as? CompletionEntry, entry.documentation == nil else { return }
        guard let service, document != nil else { return }
        Task {
            guard let resolved = await service.resolve(item: entry.item) else { return }
            let replacement = CompletionEntry(item: resolved, identifier: resolved.label)
            if let index = cachedEntries.firstIndex(where: { $0.identifier == entry.identifier }) {
                cachedEntries[index] = replacement
            }
            SuggestionReloader.reload(cachedEntries)
        }
    }

    static func identifierPrefix(in text: String, before offset: Int) -> (text: String, range: NSRange) {
        let units = Array(text.utf16)
        guard offset > 0, offset <= units.count else { return ("", NSRange(location: offset, length: 0)) }
        var index = offset
        while index > 0 {
            let value = units[index - 1]
            let isIdentifier = (value >= 97 && value <= 122)
                || (value >= 65 && value <= 90)
                || (value >= 48 && value <= 57)
                || value == 95
            guard isIdentifier else { break }
            index -= 1
        }
        let length = offset - index
        let slice = String(utf16CodeUnits: Array(units[index..<offset]), count: length)
        return (slice, NSRange(location: index, length: length))
    }

    static func ranked(_ entries: [CompletionEntry], prefix: String) -> [CompletionEntry] {
        let needle = prefix.lowercased()
        guard !needle.isEmpty else {
            return entries.sorted { sortKey($0).localizedStandardCompare(sortKey($1)) == .orderedAscending }
        }
        var scored: [(entry: CompletionEntry, rank: Int, fuzzy: Int)] = []
        for entry in entries {
            let candidate = (entry.item.filterText ?? entry.label).lowercased()
            if candidate.hasPrefix(needle) {
                scored.append((entry, 0, 0))
            } else if let fuzzy = fuzzyScore(candidate: candidate, needle: needle) {
                scored.append((entry, 1, fuzzy))
            }
        }
        return scored
            .sorted { lhs, rhs in
                if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
                if lhs.fuzzy != rhs.fuzzy { return lhs.fuzzy < rhs.fuzzy }
                return sortKey(lhs.entry).localizedStandardCompare(sortKey(rhs.entry)) == .orderedAscending
            }
            .map(\.entry)
    }

    private static func sortKey(_ entry: CompletionEntry) -> String {
        entry.item.sortText ?? entry.label
    }

    private static func fuzzyScore(candidate: String, needle: String) -> Int? {
        var index = candidate.startIndex
        var score = 0
        for character in needle {
            guard let found = candidate[index...].firstIndex(of: character) else { return nil }
            score += candidate.distance(from: index, to: found)
            index = candidate.index(after: found)
        }
        return score
    }
}

enum SnippetText {
    struct Placeholder {
        let offset: Int
        let length: Int
        let index: Int
    }

    static func plainText(from snippet: String) -> String {
        var result = ""
        var index = snippet.startIndex
        while index < snippet.endIndex {
            let character = snippet[index]
            if character == "\\", snippet.index(after: index) < snippet.endIndex,
               snippet[snippet.index(after: index)] == "$" || snippet[snippet.index(after: index)] == "}" {
                result.append(snippet[snippet.index(after: index)])
                index = snippet.index(index, offsetBy: 2)
                continue
            }
            if character == "$" {
                let next = snippet.index(after: index)
                if next < snippet.endIndex, snippet[next] == "{" {
                    var cursor = snippet.index(after: next)
                    var number = ""
                    while cursor < snippet.endIndex, snippet[cursor].isNumber {
                        number.append(snippet[cursor])
                        cursor = snippet.index(after: cursor)
                    }
                    if cursor < snippet.endIndex, snippet[cursor] == ":" {
                        cursor = snippet.index(after: cursor)
                        var body = ""
                        var depth = 1
                        while cursor < snippet.endIndex {
                            let current = snippet[cursor]
                            if current == "}" {
                                depth -= 1
                                if depth == 0 { break }
                            } else if current == "{" {
                                depth += 1
                            }
                            body.append(current)
                            cursor = snippet.index(after: cursor)
                        }
                        result += body
                        index = cursor < snippet.endIndex ? snippet.index(after: cursor) : cursor
                        continue
                    }
                    if cursor < snippet.endIndex, snippet[cursor] == "}" {
                        if let value = Int(number), value > 0, value <= 9 {
                            result += "\(value)"
                        }
                        index = snippet.index(after: cursor)
                        continue
                    }
                }
            }
            result.append(character)
            index = snippet.index(after: index)
        }
        return result
    }

    static func placeholders(in snippet: String) -> [Placeholder] {
        var placeholders: [Placeholder] = []
        var index = snippet.startIndex
        while index < snippet.endIndex {
            guard snippet[index] == "$", snippet.index(after: index) < snippet.endIndex,
                  snippet[snippet.index(after: index)] == "{"
            else {
                index = snippet.index(after: index)
                continue
            }
            var cursor = snippet.index(index, offsetBy: 2)
            var number = ""
            while cursor < snippet.endIndex, snippet[cursor].isNumber {
                number.append(snippet[cursor])
                cursor = snippet.index(after: cursor)
            }
            guard cursor < snippet.endIndex else { break }
            if snippet[cursor] == ":" {
                cursor = snippet.index(after: cursor)
                let start = snippet.distance(from: snippet.startIndex, to: cursor)
                var body = ""
                var depth = 1
                while cursor < snippet.endIndex {
                    let current = snippet[cursor]
                    if current == "}" {
                        depth -= 1
                        if depth == 0 { break }
                    } else if current == "{" {
                        depth += 1
                    }
                    body.append(current)
                    cursor = snippet.index(after: cursor)
                }
                if let value = Int(number), value > 0, value <= 9 {
                    placeholders.append(Placeholder(offset: start, length: body.count, index: value))
                }
                index = cursor < snippet.endIndex ? snippet.index(after: cursor) : cursor
            } else if snippet[cursor] == "}" {
                if let value = Int(number), value > 0, value <= 9 {
                    let at = snippet.distance(from: snippet.startIndex, to: cursor)
                    placeholders.append(Placeholder(offset: at, length: 0, index: value))
                }
                index = snippet.index(after: cursor)
            } else {
                index = snippet.index(after: index)
            }
        }
        return placeholders
    }
}
