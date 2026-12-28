import AppKit
import CodeEditSourceEditor
import CodeEditTextView
import LanguageServerProtocol
import QuillLanguageServer
import SwiftUI

@MainActor
final class CompletionController: NSObject, CodeSuggestionDelegate {
    private static let maximumItems = 200
    private static let typingDebounce = Duration.milliseconds(90)
    private static let requeryDebounce = Duration.milliseconds(110)

    private weak var service: LanguageServerService?
    private var document: OpenDocument?
    private var items: [CompletionEntry] = []
    private var prefixRange: NSRange?
    private var rawPrefix = ""
    private var cachedEntries: [CompletionEntry] = []
    private var lastRequestID = 0
    private var isIncomplete = false
    private var requeryTask: Task<Void, Never>?

    init(service: LanguageServerService) {
        self.service = service
    }

    func attach(document: OpenDocument) {
        self.document = document
        reset()
    }

    nonisolated func completionTriggerCharacters() -> Set<String> {
        [".", ":"]
    }

    func completionSuggestionsRequested(
        textView: TextViewController,
        cursorPosition: CursorPosition
    ) async -> (windowPosition: CursorPosition, items: [CodeSuggestionEntry])? {
        await completionSuggestionsRequested(
            textView: textView,
            cursorPosition: cursorPosition,
            trigger: .invoked
        )
    }

    func completionSuggestionsRequested(
        textView: TextViewController,
        cursorPosition: CursorPosition,
        trigger: CompletionTrigger
    ) async -> (windowPosition: CursorPosition, items: [CodeSuggestionEntry])? {
        guard let service, let document else { return nil }
        requeryTask?.cancel()
        requeryTask = nil

        let text = textView.textView.string
        let offset = min(cursorPosition.range.location, text.utf16.count)
        let prefix = Self.identifierPrefix(in: text, before: offset)
        rawPrefix = prefix.text
        prefixRange = prefix.range

        lastRequestID += 1
        let requestID = lastRequestID

        var triggerCharacter: String?
        var triggerKind = CompletionTriggerKind.invoked
        if case .character(let character) = trigger {
            triggerCharacter = character
            triggerKind = .triggerCharacter
            if character.count == 1, let first = character.first, first.isLetter || first.isNumber {
                try? await Task.sleep(for: Self.typingDebounce)
                guard !Task.isCancelled, requestID == lastRequestID else { return nil }
            }
        }

        let starts = PositionMap.lineStarts(in: text)
        let position = PositionMap.position(of: offset, starts: starts)

        guard let result = await service.completion(
            url: document.url,
            text: text,
            position: position,
            triggerKind: triggerKind,
            triggerCharacter: triggerCharacter
        ) else { return nil }
        guard requestID == lastRequestID else { return nil }

        isIncomplete = result.isIncomplete
        items = result.items.map { CompletionEntry(item: $0, identifier: $0.label) }
        cachedEntries = Self.ranked(items, prefix: rawPrefix)
        guard !cachedEntries.isEmpty else { return nil }

        let windowPosition = CursorPosition(range: NSRange(location: offset, length: 0))
        return (windowPosition, Array(cachedEntries.prefix(Self.maximumItems)))
    }

    func completionOnCursorMove(
        textView: TextViewController,
        cursorPosition: CursorPosition
    ) -> [CodeSuggestionEntry]? {
        guard !items.isEmpty else { return nil }
        let text = textView.textView.string
        let offset = min(cursorPosition.range.location, text.utf16.count)

        if let previous = Self.character(before: offset, in: text), previous == "." || previous == ":" {
            reset()
            return nil
        }

        let prefix = Self.identifierPrefix(in: text, before: offset)
        guard !prefix.text.isEmpty else {
            reset()
            return nil
        }
        if prefix.text == rawPrefix && prefix.range == prefixRange {
            return cachedEntries.isEmpty ? nil : Array(cachedEntries.prefix(Self.maximumItems))
        }
        let previousPrefix = rawPrefix
        rawPrefix = prefix.text
        prefixRange = prefix.range

        let ranked = Self.ranked(items, prefix: prefix.text)
        if isIncomplete, prefix.text != previousPrefix {
            scheduleRequery(textView: textView)
            if ranked.isEmpty {
                return cachedEntries.isEmpty ? nil : Array(cachedEntries.prefix(Self.maximumItems))
            }
        }
        cachedEntries = ranked
        return ranked.isEmpty ? nil : Array(ranked.prefix(Self.maximumItems))
    }

    func completionWindowApplyCompletion(
        item: CodeSuggestionEntry,
        textView: TextViewController,
        cursorPosition: CursorPosition?
    ) {
        guard let entry = item as? CompletionEntry, let documentView = textView.textView else { return }

        let text = documentView.string
        let utf16Length = text.utf16.count
        let starts = PositionMap.lineStarts(in: text)
        let caret = min(
            documentView.selectionManager.textSelections.first?.range.location ?? utf16Length,
            utf16Length
        )

        var start = prefixRange?.location ?? caret
        let prefixEnd = prefixRange.map(NSMaxRange) ?? caret
        var end = max(caret, prefixEnd)
        if let editRange = entry.textEditRange {
            let editStart = PositionMap.offset(of: editRange.start, starts: starts, length: utf16Length)
            let editEnd = PositionMap.offset(of: editRange.end, starts: starts, length: utf16Length)
            if editStart <= editEnd {
                start = min(start, editStart)
                end = max(end, editEnd)
            }
        }
        start = min(max(0, start), utf16Length)
        end = min(max(start, end), utf16Length)
        let mainRange = NSRange(location: start, length: end - start)

        var edits: [(range: NSRange, text: String)] = []
        for edit in entry.additionalTextEdits {
            let editStart = PositionMap.offset(of: edit.range.start, starts: starts, length: utf16Length)
            let editEnd = PositionMap.offset(of: edit.range.end, starts: starts, length: utf16Length)
            guard editStart <= editEnd, editEnd <= utf16Length else { continue }
            let range = NSRange(location: editStart, length: editEnd - editStart)
            guard NSIntersectionRange(range, mainRange).length == 0 else { continue }
            edits.append((range, edit.newText))
        }

        let parsed = entry.isSnippet
            ? SnippetParser.parse(entry.insertText)
            : ParsedSnippet(text: entry.insertText, placeholders: [])

        let shift = edits.reduce(0) { partial, edit in
            NSMaxRange(edit.range) <= mainRange.location
                ? partial + (edit.text as NSString).length - edit.range.length
                : partial
        }

        let undo = documentView.undoManager
        undo?.beginUndoGrouping()
        let insertions = (edits + [(range: mainRange, text: parsed.text)])
            .sorted { $0.range.location > $1.range.location }
        for insertion in insertions {
            documentView.replaceCharacters(in: insertion.range, with: insertion.text)
        }
        undo?.endUndoGrouping()

        reset()

        let base = mainRange.location + shift
        if parsed.placeholders.isEmpty {
            let caret = min(base + (parsed.text as NSString).length, documentView.string.utf16.count)
            documentView.selectionManager.setSelectedRange(NSRange(location: caret, length: 0))
        } else {
            let placeholders = parsed.placeholders.compactMap { placeholder -> SnippetPlaceholderSession.Placeholder? in
                guard placeholder.index > 0 else { return nil }
                return SnippetPlaceholderSession.Placeholder(
                    range: NSRange(location: base + placeholder.range.location, length: placeholder.range.length),
                    index: placeholder.index,
                    value: placeholder.value
                )
            }
            if placeholders.isEmpty {
                let caret = min(base + (parsed.text as NSString).length, documentView.string.utf16.count)
                documentView.selectionManager.setSelectedRange(NSRange(location: caret, length: 0))
            } else {
                textView.snippetPlaceholderSession.begin(textView: documentView, placeholders: placeholders)
            }
        }
        documentView.window?.makeFirstResponder(documentView)
    }

    func completionWindowDidClose() {
        reset()
    }

    func completionWindowDidSelect(item: CodeSuggestionEntry) {
        guard let entry = item as? CompletionEntry, entry.documentation == nil else { return }
        guard let service, document != nil else { return }
        Task {
            guard let resolved = await service.resolve(item: entry.item) else { return }
            var replacement = CompletionEntry(item: resolved, identifier: resolved.label)
            replacement.matchedRanges = entry.matchedRanges
            guard let index = cachedEntries.firstIndex(where: { $0.identifier == entry.identifier }) else { return }
            cachedEntries[index] = replacement
            guard SuggestionReloader.isVisible else { return }
            SuggestionReloader.reload(Array(cachedEntries.prefix(Self.maximumItems)), preserveSelection: true)
        }
    }

    private func reset() {
        requeryTask?.cancel()
        requeryTask = nil
        items = []
        cachedEntries = []
        prefixRange = nil
        rawPrefix = ""
        isIncomplete = false
    }

    private func scheduleRequery(textView: TextViewController) {
        requeryTask?.cancel()
        let requestID = lastRequestID
        requeryTask = Task { [weak self, weak textView] in
            try? await Task.sleep(for: Self.requeryDebounce)
            guard !Task.isCancelled, let self, let textView, self.lastRequestID == requestID else { return }
            await self.requery(textView: textView)
        }
    }

    private func requery(textView: TextViewController) async {
        guard let service, let document else { return }
        lastRequestID += 1
        let requestID = lastRequestID
        let text = textView.textView.string
        let offset = min(
            textView.textView.selectionManager.textSelections.first?.range.location ?? text.utf16.count,
            text.utf16.count
        )
        let starts = PositionMap.lineStarts(in: text)
        let position = PositionMap.position(of: offset, starts: starts)
        let prefix = Self.identifierPrefix(in: text, before: offset)

        guard let result = await service.completion(
            url: document.url,
            text: text,
            position: position,
            triggerKind: .triggerForIncompleteCompletions,
            triggerCharacter: nil
        ) else { return }
        guard requestID == lastRequestID else { return }

        isIncomplete = result.isIncomplete
        rawPrefix = prefix.text
        prefixRange = prefix.range
        items = result.items.map { CompletionEntry(item: $0, identifier: $0.label) }
        cachedEntries = Self.ranked(items, prefix: prefix.text)
        guard !cachedEntries.isEmpty, SuggestionReloader.isVisible else { return }
        SuggestionReloader.reload(Array(cachedEntries.prefix(Self.maximumItems)))
    }

    static func character(before offset: Int, in text: String) -> Character? {
        let units = Array(text.utf16)
        guard offset > 0, offset <= units.count else { return nil }
        return String(utf16CodeUnits: Array(units[(offset - 1)..<offset]), count: 1).first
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

    struct Match {
        let tier: Int
        let score: Int
        let ranges: [NSRange]
    }

    static func ranked(_ entries: [CompletionEntry], prefix: String) -> [CompletionEntry] {
        guard !prefix.isEmpty else {
            return entries
                .sorted { sortKey($0).localizedStandardCompare(sortKey($1)) == .orderedAscending }
        }

        var scored: [(entry: CompletionEntry, match: Match)] = []
        for entry in entries {
            let candidates = [entry.label, entry.item.filterText].compactMap { $0 }
            var best: Match?
            var highlightRanges: [NSRange] = []
            for candidate in candidates {
                guard let match = match(candidate: candidate, needle: prefix) else { continue }
                if best == nil || match.tier < best!.tier || (match.tier == best!.tier && match.score < best!.score) {
                    best = match
                    highlightRanges = candidate == entry.label ? match.ranges : []
                }
            }
            guard let best else { continue }
            scored.append((entry.withMatches(highlightRanges), best))
        }

        return scored
            .sorted { lhs, rhs in
                if lhs.match.tier != rhs.match.tier { return lhs.match.tier < rhs.match.tier }
                let lhsSort = sortKey(lhs.entry)
                let rhsSort = sortKey(rhs.entry)
                if lhsSort != rhsSort {
                    return lhsSort.localizedStandardCompare(rhsSort) == .orderedAscending
                }
                if lhs.match.score != rhs.match.score { return lhs.match.score < rhs.match.score }
                return lhs.entry.label.localizedStandardCompare(rhs.entry.label) == .orderedAscending
            }
            .map(\.entry)
    }

    private static func sortKey(_ entry: CompletionEntry) -> String {
        entry.item.sortText ?? entry.label
    }

    static func match(candidate: String, needle: String) -> Match? {
        let characters = Array(candidate)
        let needleCharacters = Array(needle)
        guard !needleCharacters.isEmpty else { return Match(tier: 0, score: 0, ranges: []) }

        var offsets = [0]
        offsets.reserveCapacity(characters.count + 1)
        for character in characters {
            offsets.append(offsets[offsets.count - 1] + String(character).utf16.count)
        }

        func ranges(for indices: [Int]) -> [NSRange] {
            guard let first = indices.first else { return [] }
            var result: [NSRange] = []
            var runStart = first
            var previous = first
            for index in indices.dropFirst() {
                if index == previous + 1 {
                    previous = index
                    continue
                }
                result.append(NSRange(location: offsets[runStart], length: offsets[previous + 1] - offsets[runStart]))
                runStart = index
                previous = index
            }
            result.append(NSRange(location: offsets[runStart], length: offsets[previous + 1] - offsets[runStart]))
            return result
        }

        func equal(_ lhs: Character, _ rhs: Character) -> Bool {
            lhs == rhs || String(lhs).lowercased() == String(rhs).lowercased()
        }

        if characters.count >= needleCharacters.count {
            var exact = true
            for index in needleCharacters.indices where characters[index] != needleCharacters[index] {
                exact = false
                break
            }
            if exact {
                return Match(tier: 0, score: characters.count, ranges: ranges(for: Array(needleCharacters.indices)))
            }

            var insensitive = true
            for index in needleCharacters.indices where !equal(characters[index], needleCharacters[index]) {
                insensitive = false
                break
            }
            if insensitive {
                return Match(tier: 1, score: characters.count, ranges: ranges(for: Array(needleCharacters.indices)))
            }
        }

        var humpIndices: [Int] = []
        var needleIndex = 0
        var humpPenalty = 0
        for candidateIndex in characters.indices {
            guard needleIndex < needleCharacters.count else { break }
            let character = characters[candidateIndex]
            let boundary = candidateIndex == 0
                || !characters[candidateIndex - 1].isLetter && !characters[candidateIndex - 1].isNumber
                || character.isUppercase
            if boundary, equal(character, needleCharacters[needleIndex]) {
                humpIndices.append(candidateIndex)
                needleIndex += 1
            } else if needleIndex > 0 {
                humpPenalty += 1
            }
        }
        if needleIndex == needleCharacters.count, humpIndices.count == needleCharacters.count {
            return Match(tier: 2, score: humpPenalty + characters.count, ranges: ranges(for: humpIndices))
        }

        let loweredCandidate = characters.map { Character(String($0).lowercased()) }
        let loweredNeedle = needleCharacters.map { Character(String($0).lowercased()) }

        if let range = contiguousRange(in: loweredCandidate, needle: loweredNeedle) {
            return Match(
                tier: 3,
                score: range.lowerBound + characters.count,
                ranges: ranges(for: Array(range))
            )
        }

        var indices: [Int] = []
        needleIndex = 0
        var gaps = 0
        var last = -1
        for index in loweredCandidate.indices where needleIndex < loweredNeedle.count {
            if loweredCandidate[index] == loweredNeedle[needleIndex] {
                indices.append(index)
                if last >= 0 { gaps += index - last - 1 }
                last = index
                needleIndex += 1
            }
        }
        guard needleIndex == loweredNeedle.count else { return nil }
        return Match(tier: 4, score: gaps * 4 + characters.count, ranges: ranges(for: indices))
    }

    private static func contiguousRange(in characters: [Character], needle: [Character]) -> Range<Int>? {
        guard !needle.isEmpty, characters.count >= needle.count else { return nil }
        for start in 0...(characters.count - needle.count) {
            var matches = true
            for index in needle.indices where characters[start + index] != needle[index] {
                matches = false
                break
            }
            if matches {
                return start..<(start + needle.count)
            }
        }
        return nil
    }
}
