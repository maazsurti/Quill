import Foundation
import LanguageServerProtocol

public struct CodeActionEdit: Sendable, Hashable {
    public let range: LSPRange
    public let newText: String

    public init(range: LSPRange, newText: String) {
        self.range = range
        self.newText = newText
    }
}

public struct ServerCodeAction: Sendable, Hashable {
    public let title: String
    public let isPreferred: Bool
    public let edits: [CodeActionEdit]

    public init(title: String, isPreferred: Bool, edits: [CodeActionEdit]) {
        self.title = title
        self.isPreferred = isPreferred
        self.edits = edits
    }
}

func codeActionEdits(in edit: WorkspaceEdit?, for uri: String) -> [CodeActionEdit] {
    var edits: [CodeActionEdit] = []
    if let changes = edit?.changes {
        for (target, textEdits) in changes where target == uri {
            edits.append(contentsOf: textEdits.map { CodeActionEdit(range: $0.range, newText: $0.newText) })
        }
    }
    if let documentChanges = edit?.documentChanges {
        for change in documentChanges {
            guard case .textDocumentEdit(let documentEdit) = change,
                  documentEdit.textDocument.uri == uri else { continue }
            edits.append(contentsOf: documentEdit.edits.map {
                CodeActionEdit(range: $0.range, newText: $0.newText)
            })
        }
    }
    return edits
}

func normalizedCodeActions(_ actions: [ServerCodeAction]) -> [ServerCodeAction] {
    var seen: Set<ServerCodeAction> = []
    let unique = actions.filter { seen.insert($0).inserted }
    return unique.sorted { lhs, rhs in
        if lhs.isPreferred != rhs.isPreferred { return lhs.isPreferred }
        return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
    }
}

extension LanguageServerClient {
    public func codeActions(
        uri: String,
        range: LSPRange,
        diagnostics: [ServerDiagnostic]
    ) async -> [ServerCodeAction] {
        guard supportsCodeActions() else { return [] }
        let context = CodeActionContext(
            diagnostics: diagnostics.map {
                Diagnostic(range: $0.range, severity: $0.severity, source: $0.source, message: $0.message)
            },
            only: nil,
            triggerKind: .automatic
        )
        let params = CodeActionParams(
            textDocument: TextDocumentIdentifier(uri: uri),
            range: range,
            context: context
        )
        guard let data = try? await send("textDocument/codeAction", params) else { return [] }
        let decoder = JSONDecoder()
        guard let response = try? decoder.decode(CodeActionResponse.self, from: data) else { return [] }
        var result: [ServerCodeAction] = []
        for option in response ?? [] {
            guard case .optionB(let action) = option else { continue }
            guard action.disabled?.disabled != true else { continue }
            let edits = codeActionEdits(in: action.edit, for: uri)
            guard !edits.isEmpty else { continue }
            result.append(ServerCodeAction(
                title: action.title,
                isPreferred: action.isPreferred == true,
                edits: edits
            ))
        }
        return normalizedCodeActions(result)
    }
}
