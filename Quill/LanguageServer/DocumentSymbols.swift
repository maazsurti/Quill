import Foundation
import LanguageServerProtocol
import Observation

enum SymbolOutline {
    struct Item: Identifiable, Equatable {
        let id: String
        let name: String
        let detail: String?
        let kind: SymbolKind
        let level: Int
        let selectionRange: LSPRange?
        let isMark: Bool
    }

    static func items(from symbols: [DocumentSymbol]) -> [Item] {
        var result: [Item] = []
        append(symbols, level: 0, result: &result)
        return result
    }

    static func markTitle(_ name: String) -> String? {
        var text = name.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasPrefix("/") {
            text.removeFirst()
        }
        text = text.trimmingCharacters(in: .whitespaces)
        guard text.hasPrefix("MARK:") else { return nil }
        text = String(text.dropFirst("MARK:".count)).trimmingCharacters(in: .whitespaces)
        while text.hasPrefix("-") || text.hasPrefix("—") {
            text.removeFirst()
        }
        text = text.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? "MARK" : text
    }

    private static func append(_ symbols: [DocumentSymbol], level: Int, result: inout [Item]) {
        for symbol in symbols {
            let name = symbol.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            if let mark = markTitle(name) {
                result.append(Item(
                    id: "symbolOutline.row.\(level).\(result.count)",
                    name: mark,
                    detail: nil,
                    kind: symbol.kind,
                    level: level,
                    selectionRange: nil,
                    isMark: true
                ))
            } else {
                result.append(Item(
                    id: "symbolOutline.row.\(level).\(result.count)",
                    name: name,
                    detail: symbol.detail,
                    kind: symbol.kind,
                    level: level,
                    selectionRange: symbol.selectionRange,
                    isMark: false
                ))
            }
            if let children = symbol.children, !children.isEmpty {
                append(children, level: level + 1, result: &result)
            }
        }
    }
}

@MainActor
@Observable
final class SymbolOutlineStore {
    enum State: Equatable {
        case idle
        case loading
        case loaded
    }

    private(set) var items: [SymbolOutline.Item] = []
    private(set) var state: State = .idle
    private var url: URL?
    private var text: String?
    private var task: Task<Void, Never>?

    func load(for document: OpenDocument, service: LanguageServerService, force: Bool = false) {
        let target = document.url.standardizedFileURL
        let current = document.text
        if !force, url == target, text == current, state != .idle { return }
        task?.cancel()
        url = target
        text = current
        items = []
        state = .loading
        task = Task { [weak self] in
            let symbols = await service.documentSymbols(url: target)
            guard !Task.isCancelled, let self, self.url == target else { return }
            self.items = SymbolOutline.items(from: symbols ?? [])
            self.state = .loaded
        }
    }

    func reset() {
        task?.cancel()
        task = nil
        url = nil
        text = nil
        items = []
        state = .idle
    }
}
