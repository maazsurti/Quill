import Foundation
import LanguageServerProtocol
import Synchronization

public struct ServerDiagnostic: Sendable, Hashable {
    public let range: LSPRange
    public let severity: DiagnosticSeverity
    public let message: String
    public let source: String?
    public let codeActions: [ServerCodeAction]

    public init(
        range: LSPRange,
        severity: DiagnosticSeverity,
        message: String,
        source: String?,
        codeActions: [ServerCodeAction] = []
    ) {
        self.range = range
        self.severity = severity
        self.message = message
        self.source = source
        self.codeActions = codeActions
    }
}

public struct CompletionResult: Sendable {
    public let items: [CompletionItem]
    public let isIncomplete: Bool

    public init(items: [CompletionItem], isIncomplete: Bool) {
        self.items = items
        self.isIncomplete = isIncomplete
    }
}

public final class LanguageServerClient: Sendable {
    public typealias DiagnosticsHandler = @Sendable (String, [ServerDiagnostic]) -> Void
    public typealias ExitHandler = @Sendable () -> Void

    private struct State {
        var initialized = false
        var opened: Set<String> = []
        var codeActions = false
    }

    private let connection: RPCConnection
    private let decoder = JSONDecoder()
    private let encoder = JSONEncoder()
    private let state = Mutex(State())
    private let diagnosticsHandler: Mutex<DiagnosticsHandler?> = Mutex(nil)
    private let exitHandler: Mutex<ExitHandler?> = Mutex(nil)

    public let rootURL: URL

    public init(executable: URL, arguments: [String], rootURL: URL, logURL: URL?) throws {
        self.rootURL = rootURL
        self.connection = try RPCConnection(
            executable: executable,
            arguments: arguments,
            directory: rootURL,
            logURL: logURL
        )
    }

    public var isRunning: Bool { connection.isRunning }

    public var hasPendingRequests: Bool { connection.pendingRequestCount > 0 }

    public func start(onDiagnostics: @escaping DiagnosticsHandler, onExit: @escaping ExitHandler) throws {
        diagnosticsHandler.withLock { $0 = onDiagnostics }
        exitHandler.withLock { $0 = onExit }
        try connection.start(
            notificationHandler: { [weak self] method, data in
                self?.handleNotification(method: method, data: data)
            },
            terminationHandler: { [weak self] in
                guard let self else { return }
                let handler = self.exitHandler.withLock { $0 }
                handler?()
            }
        )
    }

    public func stop() {
        connection.stop()
    }

    public func initialize(clientName: String, capabilities: ClientCapabilities) async throws {
        let params = InitializeParams(
            processId: Int(ProcessInfo.processInfo.processIdentifier),
            clientInfo: .init(name: clientName, version: nil),
            locale: "en",
            rootPath: rootURL.path,
            rootUri: rootURL.absoluteString,
            initializationOptions: nil,
            capabilities: capabilities,
            trace: nil,
            workspaceFolders: [WorkspaceFolder(uri: rootURL.absoluteString, name: rootURL.lastPathComponent)]
        )
        let response = try await connection.request("initialize", params: try encoder.encode(params))
        if let object = try? JSONSerialization.jsonObject(with: response) as? [String: Any],
           let capabilities = object["capabilities"] as? [String: Any],
           let provider = capabilities["codeActionProvider"] {
            let enabled: Bool
            if let flag = provider as? Bool { enabled = flag }
            else if provider is [String: Any] { enabled = true }
            else { enabled = false }
            state.withLock { $0.codeActions = enabled }
        }
        await connection.notify("initialized", params: [:])
        state.withLock { $0.initialized = true }
    }

    public var isInitialized: Bool {
        state.withLock { $0.initialized }
    }

    public func open(uri: String, languageID: String, version: Int, text: String) async throws {
        let params = DidOpenTextDocumentParams(
            textDocument: TextDocumentItem(uri: uri, languageId: languageID, version: version, text: text)
        )
        try await notify("textDocument/didOpen", params)
        state.withLock { _ = $0.opened.insert(uri) }
    }

    public func change(uri: String, version: Int, text: String) async throws {
        let params = DidChangeTextDocumentParams(
            uri: uri,
            version: version,
            contentChange: TextDocumentContentChangeEvent(range: nil, rangeLength: nil, text: text)
        )
        try await notify("textDocument/didChange", params)
    }

    public func save(uri: String) async throws {
        let params = DidSaveTextDocumentParams(textDocument: TextDocumentIdentifier(uri: uri))
        try await notify("textDocument/didSave", params)
    }

    public func close(uri: String) async throws {
        let params = DidCloseTextDocumentParams(textDocument: TextDocumentIdentifier(uri: uri))
        try await notify("textDocument/didClose", params)
        state.withLock { _ = $0.opened.remove(uri) }
    }

    public func completion(
        uri: String,
        position: Position,
        triggerKind: CompletionTriggerKind,
        triggerCharacter: String?
    ) async throws -> CompletionResult {
        let params = CompletionParams(
            uri: uri,
            position: position,
            triggerKind: triggerKind,
            triggerCharacter: triggerCharacter
        )
        let data = try await send("textDocument/completion", params)
        guard let response = try decoder.decode(CompletionResponse.self, from: data) else {
            return CompletionResult(items: [], isIncomplete: false)
        }
        return CompletionResult(items: response.items, isIncomplete: response.isIncomplete)
    }

    public func resolve(item: CompletionItem) async throws -> CompletionItem {
        let result = try await connection.request("completionItem/resolve", params: try encoder.encode(item))
        return try decoder.decode(CompletionItem.self, from: result)
    }

    public func hover(uri: String, position: Position) async throws -> Hover? {
        let params = TextDocumentPositionParams(
            textDocument: TextDocumentIdentifier(uri: uri),
            position: position
        )
        let data = try await send("textDocument/hover", params)
        return try decoder.decode(HoverResponse.self, from: data)
    }

    public func referenceDocument(uri: String) async throws -> String? {
        let params = ["uri": uri]
        if let data = try? await send("sourcekit/workspace/getReferenceDocument", params),
           let result = try? decoder.decode(ReferenceDocumentResult.self, from: data) {
            return result.content
        }
        guard let fallback = try? await send("workspace/getReferenceDocument", params) else { return nil }
        return try? decoder.decode(ReferenceDocumentResult.self, from: fallback).content
    }

    public func definitions(uri: String, position: Position) async throws -> [LocationLink] {
        let params = TextDocumentPositionParams(
            textDocument: TextDocumentIdentifier(uri: uri),
            position: position
        )
        let data = try await send("textDocument/definition", params)
        guard let response = try decoder.decode(DefinitionResponse.self, from: data) else { return [] }
        switch response {
        case .optionA(let location):
            return [LocationLink(
                targetUri: location.uri,
                targetRange: location.range,
                targetSelectionRange: location.range
            )]
        case .optionB(let locations):
            return locations.map {
                LocationLink(targetUri: $0.uri, targetRange: $0.range, targetSelectionRange: $0.range)
            }
        case .optionC(let links):
            return links
        }
    }

    public func references(uri: String, position: Position, includeDeclaration: Bool) async throws -> [Location] {
        let params = ReferenceParams(
            textDocument: TextDocumentIdentifier(uri: uri),
            position: position,
            includeDeclaration: includeDeclaration
        )
        let data = try await send("textDocument/references", params)
        return try decoder.decode(ReferenceResponse.self, from: data) ?? []
    }

    public func documentHighlights(uri: String, position: Position) async throws -> [Location] {
        let params = TextDocumentPositionParams(
            textDocument: TextDocumentIdentifier(uri: uri),
            position: position
        )
        let data = try await send("textDocument/documentHighlight", params)
        let decoded = try decoder.decode([DocumentHighlightResult]?.self, from: data) ?? []
        return decoded.map { Location(uri: uri, range: $0.range) }
    }

    public func shutdown() async {
        guard isInitialized else { return }
        _ = try? await connection.request("shutdown", params: nil)
        await connection.notify("exit")
        state.withLock { $0.initialized = false }
    }

    func supportsCodeActions() -> Bool {
        state.withLock { $0.codeActions }
    }

    func send<T: Encodable>(_ method: String, _ params: T) async throws -> Data {
        try await connection.request(method, params: try encoder.encode(params))
    }

    private func notify<T: Encodable>(_ method: String, _ params: T) async throws {
        try await connection.sendNotification(method, params: try encoder.encode(params))
    }

    private func handleNotification(method: String, data: Data) {
        guard method == "textDocument/publishDiagnostics" else { return }
        guard let payload = try? decoder.decode(PublishedDiagnostics.self, from: data) else { return }
        let converted = payload.diagnostics.map { diagnostic -> ServerDiagnostic in
            var actions: [ServerCodeAction] = []
            for info in diagnostic.relatedInformation ?? [] {
                for action in info.codeActions ?? [] {
                    let edits = codeActionEdits(in: action.edit, for: payload.uri)
                    guard !edits.isEmpty else { continue }
                    actions.append(ServerCodeAction(
                        title: action.title,
                        isPreferred: action.isPreferred == true,
                        edits: edits
                    ))
                }
            }
            return ServerDiagnostic(
                range: diagnostic.range,
                severity: diagnostic.severity ?? .warning,
                message: diagnostic.message,
                source: diagnostic.source,
                codeActions: normalizedCodeActions(actions)
            )
        }
        let handler = diagnosticsHandler.withLock { $0 }
        handler?(payload.uri, converted)
    }
}


private struct ReferenceDocumentResult: Decodable {
    let content: String
}

private struct DocumentHighlightResult: Decodable {
    let range: LSPRange
}

private struct PublishedDiagnostics: Decodable {
    let uri: String
    let diagnostics: [PublishedDiagnostic]
}

private struct PublishedDiagnostic: Decodable {
    let range: LSPRange
    let severity: DiagnosticSeverity?
    let source: String?
    let message: String
    let relatedInformation: [RelatedInformation]?

    struct RelatedInformation: Decodable {
        let codeActions: [EmbeddedCodeAction]?
    }

    struct EmbeddedCodeAction: Decodable {
        let title: String
        let kind: String?
        let isPreferred: Bool?
        let edit: WorkspaceEdit?
    }
}
