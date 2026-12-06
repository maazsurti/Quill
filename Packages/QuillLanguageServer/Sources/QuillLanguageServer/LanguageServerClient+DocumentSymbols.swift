import Foundation
import LanguageServerProtocol

extension LanguageServerClient {
    public func documentSymbols(uri: String) async throws -> [DocumentSymbol] {
        let params = DocumentSymbolParams(textDocument: TextDocumentIdentifier(uri: uri))
        let data = try await send("textDocument/documentSymbol", params)
        guard let response = try JSONDecoder().decode(DocumentSymbolResponse.self, from: data) else {
            return []
        }
        switch response {
        case .optionA(let symbols):
            return symbols
        case .optionB(let symbols):
            return Self.tree(from: symbols)
        }
    }

    private static func tree(from symbols: [SymbolInformation]) -> [DocumentSymbol] {
        var drafts: [FlatSymbol] = []
        for symbol in symbols {
            let path = (symbol.containerName ?? "")
                .split(separator: ".")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            insert(symbol, path: path, into: &drafts)
        }
        return drafts.map { $0.documentSymbol }
    }

    private static func insert(_ symbol: SymbolInformation, path: [String], into drafts: inout [FlatSymbol]) {
        guard let name = path.first else {
            drafts.append(FlatSymbol(name: symbol.name, kind: symbol.kind, range: symbol.location.range))
            return
        }
        if let index = drafts.firstIndex(where: { $0.name == name }) {
            insert(symbol, path: Array(path.dropFirst()), into: &drafts[index].children)
        } else {
            drafts.append(FlatSymbol(name: name, kind: .namespace, range: symbol.location.range))
            insert(symbol, path: path, into: &drafts)
        }
    }

    private struct FlatSymbol {
        let name: String
        let kind: SymbolKind
        let range: LSPRange
        var children: [FlatSymbol] = []

        var documentSymbol: DocumentSymbol {
            DocumentSymbol(
                name: name,
                kind: kind,
                range: range,
                selectionRange: range,
                children: children.map { $0.documentSymbol }
            )
        }
    }
}
