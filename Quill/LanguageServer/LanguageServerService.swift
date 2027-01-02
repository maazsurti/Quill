import AppKit
import CodeEditSourceEditor
import Foundation
import LanguageServerProtocol
import Observation
import QuillLanguageServer

@MainActor
@Observable
final class LanguageServerService {
    enum State: Equatable {
        case idle
        case starting
        case ready
        case unavailable
        case failed
    }

    private(set) var state: State = .idle
    private(set) var serverGeneration = 0
    private(set) var languageDiagnostics: [URL: [Diagnostic]] = [:]
    private(set) var diagnosticsPaused = false
    private(set) var serverName: String?
    private var codeActionCache: [DiagnosticActionKey: [ServerCodeAction]] = [:]
    private var requestingCodeActions: Set<DiagnosticActionKey> = []

    private let rootURL: URL
    private var container: XcodeContainer?
    private var documentLanguage: String?
    private var client: LanguageServerClient?
    private var restartTask: Task<Void, Never>?
    private var startTask: Task<Void, Never>?
    private var restartAttempt = 0
    private var versions: [URL: Int] = [:]
    private var opened: Set<URL> = []
    private var opening: Set<URL> = []
    private var warmed: Set<URL> = []
    private var lastKnownText: [URL: String] = [:]
    private var pendingChangeTask: [URL: Task<Void, Never>] = [:]
    private let referenceDocuments = NSCache<NSString, NSString>()
    private var isStopping = false
    private var launchSequence = 0
    private(set) var incomingClient: LanguageServerClient?
    private(set) var isRelaunching = false
    private var scheme: String?
    private var destination: Destination?
    private var platform: Destination.Platform?

    init(rootURL: URL, container: XcodeContainer?) {
        self.rootURL = rootURL
        self.container = container
        referenceDocuments.totalCostLimit = 64 * 1024 * 1024
    }

    var isActive: Bool {
        state == .ready || state == .starting
    }

    func update(container: XcodeContainer) {
        guard self.container != container else { return }
        self.container = container
        guard state != .idle else { return }
        Task { await refresh(restart: true) }
    }

    func updateContext(scheme: String?, destination: Destination?) {
        let platform = destination?.platform
        let restarts = scheme != self.scheme
            || (self.platform != nil && platform != nil && platform != self.platform)
        self.destination = destination
        guard restarts else {
            self.platform = platform ?? self.platform
            return
        }
        self.scheme = scheme
        self.platform = platform
        guard state != .idle else { return }
        Task { await refresh(restart: true) }
    }

    func start(for url: URL) {
        documentLanguage = ServerSpec.languageID(for: url)
        guard state == .idle else { return }
        state = .starting
        startTask = Task { [weak self] in
            await self?.launch()
        }
    }

    func startForProject() {
        guard state == .idle else { return }
        documentLanguage = documentLanguage ?? "swift"
        state = .starting
        startTask = Task { [weak self] in
            await self?.launch()
        }
    }

    func shutdown() {
        isStopping = true
        startTask?.cancel()
        restartTask?.cancel()
        restartTask = nil
        let client = self.client
        let incoming = incomingClient
        self.client = nil
        incomingClient = nil
        opened.removeAll()
        state = .idle
        Task {
            await client?.shutdown()
            client?.stop()
            await incoming?.shutdown()
            incoming?.stop()
        }
    }

    func didOpen(document: OpenDocument) {
        start(for: document.url)
        if lastKnownText[document.url] == nil {
            lastKnownText[document.url] = document.text
            versions[document.url] = 1
        }
        Task { [weak self] in await self?.warmUp(document: document) }
        guard let client, client.isInitialized else { return }
        Task { await sync(document: document, client: client) }
    }

    private func warmUp(document: OpenDocument) async {
        guard warmed.insert(document.url).inserted else { return }
        guard await waitUntilReady(), let client, client.isInitialized else { return }
        guard await waitUntilOpen(url: document.url, client: client, timeout: .seconds(10)) else { return }
        let symbols = await documentSymbols(url: document.url)
        guard !Task.isCancelled else { return }
        let position: Position
        if let symbol = symbols?.first {
            position = symbol.selectionRange.start
        } else {
            let text = document.text as NSString
            var offset = 0
            while offset < text.length {
                let character = text.character(at: offset)
                if (character >= 65 && character <= 90) || (character >= 97 && character <= 122) || character == 95 {
                    break
                }
                offset += 1
            }
            guard offset < text.length else { return }
            position = PositionMap.position(of: offset, starts: PositionMap.lineStarts(in: document.text))
        }
        let deadline = ContinuousClock.now + .seconds(8)
        while ContinuousClock.now < deadline, !Task.isCancelled {
            let found = await definitions(url: document.url, position: position)
            if !found.isEmpty { break }
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    func didChange(document: OpenDocument) {
        clearCodeActions(for: document.url)
        let text = document.text
        guard lastKnownText[document.url] != nil, lastKnownText[document.url] != text else { return }
        lastKnownText[document.url] = text
        guard let client, client.isInitialized, opened.contains(document.url) else { return }
        enqueueChange(url: document.url, text: text)
    }

    private func enqueueChange(url: URL, text: String) {
        let target = client
        let version = (versions[url] ?? 0) + 1
        versions[url] = version
        let previous = pendingChangeTask[url]
        pendingChangeTask[url] = Task {
            await previous?.value
            try? await target?.change(uri: url.absoluteString, version: version, text: text)
        }
    }

    func didSave(document: OpenDocument) {
        guard let client, client.isInitialized, opened.contains(document.url) else { return }
        Task { try? await client.save(uri: document.url.absoluteString) }
    }

    func didClose(document: OpenDocument) {
        clearCodeActions(for: document.url)
        lastKnownText[document.url] = nil
        versions[document.url] = nil
        guard let client, client.isInitialized, opened.remove(document.url) != nil else { return }
        Task { try? await client.close(uri: document.url.absoluteString) }
    }

    func clearDiagnostics() {
        let hadDiagnostics = !languageDiagnostics.isEmpty
        languageDiagnostics.removeAll()
        if !codeActionCache.isEmpty {
            codeActionCache.removeAll()
            NotificationCenter.default.post(name: .quillCodeActionsChanged, object: self)
        }
        if hadDiagnostics {
            NotificationCenter.default.post(name: .languageServerDiagnosticsChanged, object: self)
        }
    }

    func pauseDiagnostics() {
        diagnosticsPaused = true
        clearDiagnostics()
    }

    func resumeDiagnostics() {
        diagnosticsPaused = false
    }

    func refreshWorkspace() {
        guard state != .idle else { return }
        Task { await refresh(restart: true) }
    }

    func refresh(restart: Bool) async {
        guard restart else { return }
        if client?.isInitialized != true {
            state = .starting
        }
        await launch()
    }

    func completion(
        url: URL,
        text: String? = nil,
        position: Position,
        triggerKind: CompletionTriggerKind,
        triggerCharacter: String?
    ) async -> CompletionResult? {
        guard let client, client.isInitialized, opened.contains(url) else { return nil }
        await pendingChangeTask[url]?.value
        guard self.client === client else {
            return await completion(
                url: url,
                text: text,
                position: position,
                triggerKind: triggerKind,
                triggerCharacter: triggerCharacter
            )
        }
        if let text, lastKnownText[url] != text {
            lastKnownText[url] = text
            let version = (versions[url] ?? 0) + 1
            versions[url] = version
            try? await client.change(uri: url.absoluteString, version: version, text: text)
        }
        guard self.client === client else {
            return await completion(
                url: url,
                text: text,
                position: position,
                triggerKind: triggerKind,
                triggerCharacter: triggerCharacter
            )
        }
        return try? await client.completion(
            uri: url.absoluteString,
            position: position,
            triggerKind: triggerKind,
            triggerCharacter: triggerCharacter
        )
    }

    func resolve(item: CompletionItem) async -> CompletionItem? {
        guard let client, client.isInitialized else { return item }
        return try? await client.resolve(item: item)
    }

    func hover(url: URL, position: Position) async -> Hover? {
        guard let client, client.isInitialized else { return nil }
        guard await waitUntilOpen(url: url, client: client, timeout: .seconds(10)) else { return nil }
        return try? await client.hover(uri: url.absoluteString, position: position)
    }

    func hoverWhenReady(url: URL, position: Position, timeout: Duration = .seconds(60)) async -> Hover? {
        let deadline = ContinuousClock.now + timeout
        guard await waitUntilReady(timeout: timeout), !Task.isCancelled else { return nil }
        for attempt in 0..<5 {
            guard !Task.isCancelled else { return nil }
            if let hover = await hover(url: url, position: position),
               !QuickHelp.markdown(from: hover).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return hover
            }
            guard attempt < 4, ContinuousClock.now < deadline else { break }
            try? await Task.sleep(for: .milliseconds(400))
        }
        return nil
    }

    func waitUntilOpen(url: URL, client: LanguageServerClient, timeout: Duration) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            guard !Task.isCancelled else { return false }
            guard self.client === client, client.isInitialized else { return false }
            if opened.contains(url) { return true }
            if opening.contains(url) {
                do {
                    try await Task.sleep(for: .milliseconds(50))
                } catch {
                    return false
                }
                continue
            }
            guard let text = lastKnownText[url] else {
                do {
                    try await Task.sleep(for: .milliseconds(50))
                } catch {
                    return false
                }
                continue
            }
            let version = (versions[url] ?? 0) + 1
            versions[url] = version
            opening.insert(url)
            do {
                try await client.open(
                    uri: url.absoluteString,
                    languageID: ServerSpec.languageID(for: url),
                    version: version,
                    text: text
                )
            } catch {
                opening.remove(url)
                return false
            }
            guard self.client === client else {
                opening.remove(url)
                return false
            }
            guard lastKnownText[url] != nil else {
                try? await client.close(uri: url.absoluteString)
                opening.remove(url)
                return false
            }
            opening.remove(url)
            opened.insert(url)
            if let latest = lastKnownText[url], latest != text {
                enqueueChange(url: url, text: latest)
            }
            return true
        }
        return self.client === client && opened.contains(url)
    }

    func waitUntilReady(timeout: Duration = .seconds(120)) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        var restarts = 0
        while ContinuousClock.now < deadline {
            guard !Task.isCancelled else { return false }
            if state == .ready, client?.isInitialized == true { return true }
            if state == .unavailable || state == .failed {
                guard restarts < 2 else { return false }
                restarts += 1
                await refresh(restart: true)
            }
            do {
                try await Task.sleep(for: .milliseconds(50))
            } catch {
                return false
            }
        }
        return state == .ready && !Task.isCancelled
    }

    func documentSymbols(url: URL, timeout: Duration = .seconds(20)) async -> [DocumentSymbol]? {
        guard await waitUntilReady(timeout: timeout), let client, client.isInitialized else { return nil }
        let deadline = ContinuousClock.now + .seconds(2)
        while !opened.contains(url), ContinuousClock.now < deadline, !Task.isCancelled {
            do {
                try await Task.sleep(for: .milliseconds(50))
            } catch {
                return nil
            }
        }
        guard opened.contains(url), self.client === client, !Task.isCancelled else { return nil }
        return try? await client.documentSymbols(uri: url.absoluteString)
    }

    func definitions(url: URL, position: Position) async -> [LocationLink] {
        guard await waitUntilReady(), !Task.isCancelled,
              let client, client.isInitialized else { return [] }
        guard await waitUntilOpen(url: url, client: client, timeout: .seconds(10)) else { return [] }
        let direct = (try? await client.definitions(uri: url.absoluteString, position: position)) ?? []
        guard direct.isEmpty, !Task.isCancelled else { return direct }
        return await tupleElementDefinitions(url: url, position: position, client: client) ?? []
    }

    private func tupleElementDefinitions(url: URL, position: Position, client: LanguageServerClient) async -> [LocationLink]? {
        guard !Task.isCancelled, let text = lastKnownText[url] else { return nil }
        let lines = (text as NSString).components(separatedBy: "\n")
        guard position.line >= 0, position.line < lines.count else { return nil }
        let line = lines[position.line] as NSString
        guard let range = PositionMap.identifierRange(in: line, at: position.character)
            ?? PositionMap.identifierRange(in: line, at: position.character - 1),
            range.location > 1,
            line.substring(with: NSRange(location: range.location - 1, length: 1)) == ".",
            let previousRange = PositionMap.identifierRange(in: line, at: range.location - 2),
            NSMaxRange(previousRange) == range.location - 1 else { return nil }
        let token = line.substring(with: range)
        let previous = line.substring(with: previousRange)
        guard previous != token, !Task.isCancelled else { return nil }
        let previousPosition = Position(line: position.line, character: previousRange.location)
        let previousDefinitions = (try? await client.definitions(uri: url.absoluteString, position: previousPosition)) ?? []
        guard !previousDefinitions.isEmpty, !Task.isCancelled,
              let hover = try? await client.hover(uri: url.absoluteString, position: previousPosition),
              Self.tupleLabels(in: QuickHelp.markdown(from: hover)).contains(token) else { return nil }
        return previousDefinitions
    }

    private static func tupleLabels(in markdown: String) -> [String] {
        guard let open = markdown.range(of: ": (") else { return [] }
        var labels: [String] = []
        var depth = 1
        var element = ""
        func flush() {
            let trimmed = element.trimmingCharacters(in: .whitespacesAndNewlines)
            element = ""
            guard let colon = trimmed.firstIndex(of: ":") else { return }
            let label = trimmed[..<colon].trimmingCharacters(in: .whitespacesAndNewlines)
            if label.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }), !label.isEmpty {
                labels.append(String(label))
            }
        }
        for character in markdown[open.upperBound...] {
            switch character {
            case "(":
                depth += 1
                element.append(character)
            case ")":
                depth -= 1
                if depth == 0 {
                    flush()
                    return labels
                }
                element.append(character)
            case "," where depth == 1:
                flush()
            default:
                element.append(character)
            }
        }
        return labels
    }

    func referenceDocument(uri: String) async -> String? {
        let key = URL(string: uri)?.path ?? uri
        if let cached = referenceDocuments.object(forKey: key as NSString) {
            return cached as String
        }
        guard await waitUntilReady(), !Task.isCancelled, let client, client.isInitialized else { return nil }
        guard let content = try? await client.referenceDocument(uri: uri) else { return nil }
        referenceDocuments.setObject(content as NSString, forKey: key as NSString, cost: content.utf8.count)
        return content
    }

    func references(url: URL, position: Position) async -> [Location]? {
        guard await waitUntilReady(), let client, client.isInitialized else { return nil }
        guard await waitUntilOpen(url: url, client: client, timeout: .seconds(10)) else { return nil }
        return try? await client.references(
            uri: url.absoluteString,
            position: position,
            includeDeclaration: true
        )
    }

    func documentHighlights(url: URL, position: Position) async -> [Location]? {
        guard await waitUntilReady(), let client, client.isInitialized else { return nil }
        guard await waitUntilOpen(url: url, client: client, timeout: .seconds(10)) else { return nil }
        return try? await client.documentHighlights(
            uri: url.absoluteString,
            position: position
        )
    }

    func codeActions(for diagnostic: Diagnostic) -> [ServerCodeAction] {
        codeActionCache[DiagnosticActionKey(diagnostic)] ?? []
    }

    func requestCodeActions(for diagnostics: [Diagnostic]) {
        for diagnostic in diagnostics where diagnostic.severity != .note {
            guard diagnostic.fileURL != nil, diagnostic.line != nil else { continue }
            Task { await self.requestCodeActions(for: diagnostic) }
        }
    }

    private func clearCodeActions(for url: URL) {
        let standardized = url.standardizedFileURL
        for key in codeActionCache.keys where key.fileURL?.standardizedFileURL == standardized {
            codeActionCache[key] = nil
        }
    }

    private func requestCodeActions(for diagnostic: Diagnostic) async {
        guard let client, client.isInitialized,
              let url = diagnostic.fileURL?.standardizedFileURL,
              opened.contains(url),
              let line = diagnostic.line else { return }
        let key = DiagnosticActionKey(diagnostic)
        guard codeActionCache[key] == nil, requestingCodeActions.insert(key).inserted else { return }
        defer { requestingCodeActions.remove(key) }
        let start = Position(line: max(0, line - 1), character: max(0, (diagnostic.column ?? 1) - 1))
        let end = Position(
            line: max(0, (diagnostic.endLine ?? line) - 1),
            character: max(0, (diagnostic.endColumn ?? (diagnostic.column ?? 1)) - 1)
        )
        let range = LSPRange(start: start, end: end)
        let source = ServerDiagnostic(
            range: range,
            severity: Self.lspSeverity(diagnostic.severity),
            message: diagnostic.message,
            source: diagnostic.target
        )
        let actions = await client.codeActions(uri: url.absoluteString, range: range, diagnostics: [source])
        guard self.client === client else { return }
        guard codeActionCache[key] != actions else { return }
        codeActionCache[key] = actions
        NotificationCenter.default.post(name: .quillCodeActionsChanged, object: self)
    }

    private func sync(document: OpenDocument, client: LanguageServerClient) async {
        var target = client
        while !Task.isCancelled {
            guard self.client === target else {
                guard let current = self.client, current.isInitialized else { return }
                target = current
                continue
            }
            guard lastKnownText[document.url] != nil else { return }
            let isOpen = await waitUntilOpen(url: document.url, client: target, timeout: .seconds(10))
            guard !Task.isCancelled else { return }
            guard self.client === target else {
                guard let current = self.client, current.isInitialized else { return }
                target = current
                continue
            }
            guard isOpen else { return }
            didChange(document: document)
            return
        }
    }

    private func launch() async {
        guard !isStopping else { return }
        launchSequence += 1
        let sequence = launchSequence
        incomingClient = nil
        if client?.isInitialized == true {
            isRelaunching = true
        }
        defer {
            if sequence == launchSequence {
                isRelaunching = false
            }
        }
        guard let match = LanguageServerLocator.spec(forURL: rootURL, language: documentLanguage) else {
            if client?.isInitialized != true {
                state = .unavailable
            }
            return
        }
        let executable = match.executable

        let workspace = await prepareWorkspace(executable: executable)
        guard !isStopping, sequence == launchSequence else { return }
        guard let workspace else {
            if client?.isInitialized != true {
                state = .unavailable
            }
            return
        }

        let logURL = workspace.cache.appendingPathComponent("server.log")
        do {
            let incoming = try LanguageServerClient(
                executable: workspace.executable,
                arguments: workspace.arguments,
                rootURL: workspace.root,
                logURL: logURL
            )
            try incoming.start(
                onDiagnostics: { [weak self, weak incoming] uri, diagnostics in
                    guard let incoming else { return }
                    Task { @MainActor in
                        self?.apply(diagnostics: diagnostics, uri: uri, from: incoming)
                    }
                },
                onExit: { [weak self, weak incoming] in
                    guard let incoming else { return }
                    Task { @MainActor in
                        self?.handleExit(from: incoming)
                    }
                }
            )
            incomingClient = incoming
            serverName = workspace.name
            do {
                try await incoming.initialize(clientName: "Quill", capabilities: Self.capabilities)
            } catch {
                incoming.stop()
                if incomingClient === incoming {
                    incomingClient = nil
                }
                if self.client?.isInitialized != true {
                    state = .failed
                }
                return
            }
            guard !isStopping, sequence == launchSequence else {
                incoming.stop()
                if incomingClient === incoming {
                    incomingClient = nil
                }
                return
            }
            let texts = lastKnownText
            var openedOnIncoming: Set<URL> = []
            do {
                for document in texts {
                    try await incoming.open(
                        uri: document.key.absoluteString,
                        languageID: ServerSpec.languageID(for: document.key),
                        version: 1,
                        text: document.value
                    )
                    openedOnIncoming.insert(document.key)
                }
            } catch {
                incoming.stop()
                if incomingClient === incoming {
                    incomingClient = nil
                }
                if self.client?.isInitialized != true, !isStopping, sequence == launchSequence {
                    state = .failed
                }
                return
            }
            guard !isStopping, sequence == launchSequence else {
                incoming.stop()
                if incomingClient === incoming {
                    incomingClient = nil
                }
                return
            }
            adopt(incoming, texts: texts, openedOnIncoming: openedOnIncoming)
        } catch {
            if incomingClient != nil {
                incomingClient?.stop()
                incomingClient = nil
            }
            if client?.isInitialized != true {
                state = .failed
            }
        }
    }

    private func adopt(_ incoming: LanguageServerClient, texts: [URL: String], openedOnIncoming: Set<URL>) {
        let outgoing = client
        client = incoming
        incomingClient = nil
        opened = Set(openedOnIncoming.filter { lastKnownText[$0] != nil })
        for url in opened {
            versions[url] = 1
        }
        for url in texts.keys where lastKnownText[url] == nil {
            Task { try? await incoming.close(uri: url.absoluteString) }
        }
        for url in lastKnownText.keys where texts[url] == nil {
            Task { [weak self] in
                guard let self else { return }
                _ = await self.waitUntilOpen(url: url, client: incoming, timeout: .seconds(10))
            }
        }
        for (url, snapshot) in texts {
            guard let latest = lastKnownText[url], latest != snapshot else { continue }
            lastKnownText[url] = latest
            enqueueChange(url: url, text: latest)
        }
        warmed.removeAll()
        referenceDocuments.removeAllObjects()
        restartAttempt = 0
        state = .ready
        serverGeneration += 1
        Task { [weak self] in
            await self?.retire(outgoing)
        }
    }

    private func retire(_ client: LanguageServerClient?) async {
        guard let client else { return }
        let deadline = ContinuousClock.now + .seconds(15)
        while client.hasPendingRequests, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
        await client.shutdown()
        client.stop()
    }

    private func apply(diagnostics: [ServerDiagnostic], uri: String, from: LanguageServerClient) {
        guard from === client || from === incomingClient else { return }
        if diagnosticsPaused {
            return
        }
        guard let url = URL(string: uri)?.standardizedFileURL else { return }
        var codeActionsChanged = false
        if diagnostics.isEmpty {
            languageDiagnostics[url] = nil
        } else {
            let mapped = diagnostics.map { diagnostic -> Diagnostic in
                let mapped = Diagnostic(
                    fileURL: url,
                    line: diagnostic.range.start.line + 1,
                    column: diagnostic.range.start.character + 1,
                    endLine: diagnostic.range.end.line + 1,
                    endColumn: diagnostic.range.end.character + 1,
                    severity: Self.severity(diagnostic.severity),
                    message: diagnostic.message,
                    target: diagnostic.source
                )
                if !diagnostic.codeActions.isEmpty {
                    let key = DiagnosticActionKey(mapped)
                    if codeActionCache[key] != diagnostic.codeActions {
                        codeActionCache[key] = diagnostic.codeActions
                        codeActionsChanged = true
                    }
                }
                return mapped
            }
            languageDiagnostics[url] = mapped
        }
        NotificationCenter.default.post(name: .languageServerDiagnosticsChanged, object: self)
        if codeActionsChanged {
            NotificationCenter.default.post(name: .quillCodeActionsChanged, object: self)
        }
        for diagnostic in languageDiagnostics[url] ?? [] {
            Task { await self.requestCodeActions(for: diagnostic) }
        }
    }

    private func handleExit(from exited: LanguageServerClient) {
        guard exited === client, !isStopping else { return }
        client = nil
        opened.removeAll()
        state = .starting
        serverGeneration += 1
        restartAttempt += 1
        if incomingClient != nil {
            return
        }
        let delay = min(30, pow(2, Double(max(0, restartAttempt - 1))))
        restartTask?.cancel()
        restartTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            await self?.launch()
        }
    }

    private func prepareWorkspace(executable: URL) async -> (root: URL, arguments: [String], cache: URL, executable: URL, name: String)? {
        guard executable.path == Self.sourceKitPath else {
            let arguments: [String]
            switch executable.lastPathComponent {
            case "typescript-language-server", "pyright-langserver", "yaml-language-server",
                 "vscode-json-language-server":
                arguments = ["--stdio"]
            default:
                arguments = []
            }
            return (rootURL, arguments, Self.cacheDirectory(suffix: "custom"), executable, executable.lastPathComponent)
        }
        if FileManager.default.fileExists(atPath: rootURL.appendingPathComponent("compile_commands.json").path) {
            return (rootURL, ["--default-workspace-type", "compilationDatabase"], Self.cacheDirectory(suffix: "compdb"), executable, "sourcekit-lsp")
        }
        if BuildSettingsProvider.swiftPackage(at: rootURL) {
            return (rootURL, [], Self.cacheDirectory(suffix: "spm"), executable, "sourcekit-lsp")
        }
        guard let container else {
            return (rootURL, [], Self.cacheDirectory(suffix: "generic"), executable, "sourcekit-lsp")
        }
        let cache = Self.cacheDirectory(suffix: container.name)
        try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        if let scheme,
           let entries = await BuildSettingsProvider.compileCommands(
               container: container,
               scheme: scheme,
               destination: destination,
               derivedDataPath: BuildService().derivedDataPath(for: container)
           ),
           (try? BuildSettingsProvider.write(entries, to: cache)) != nil {
            return (cache, ["--default-workspace-type", "compilationDatabase"], cache, executable, "sourcekit-lsp")
        }
        if FileManager.default.fileExists(atPath: cache.appendingPathComponent("compile_commands.json").path) {
            return (cache, ["--default-workspace-type", "compilationDatabase"], cache, executable, "sourcekit-lsp")
        }
        return (rootURL, [], cache, executable, "sourcekit-lsp")
    }

    static var sourceKitPath: String { LanguageServerLocator.sourceKitPath }

    static func cacheDirectory(suffix: String) -> URL {
        let safe = suffix.replacingOccurrences(of: "/", with: "-")
        return BuildService.applicationSupportDirectory
            .appendingPathComponent("LanguageServer", isDirectory: true)
            .appendingPathComponent(safe, isDirectory: true)
    }

    static let capabilities: ClientCapabilities = {
        ClientCapabilities(
            workspace: nil,
            textDocument: TextDocumentClientCapabilities(
                synchronization: TextDocumentSyncClientCapabilities(dynamicRegistration: false, willSave: true, willSaveWaitUntil: false, didSave: true),
                completion: CompletionClientCapabilities(
                    dynamicRegistration: false,
                    completionItem: CompletionClientCapabilities.CompletionItem(
                        snippetSupport: true,
                        commitCharactersSupport: false,
                        documentationFormat: [.markdown, .plaintext],
                        deprecatedSupport: true,
                        preselectSupport: true,
                        insertReplaceSupport: true,
                        resolveSupport: CompletionClientCapabilities.CompletionItem.ResolveSupport(
                            properties: ["documentation", "detail"]
                        ),
                        labelDetailsSupport: true
                    )
                ),
                hover: HoverClientCapabilities(dynamicRegistration: false, contentFormat: [.markdown, .plaintext]),
                documentSymbol: DocumentSymbolClientCapabilities(
                    dynamicRegistration: false,
                    hierarchicalDocumentSymbolSupport: true
                ),
                publishDiagnostics: nil
            ),
            window: nil,
            general: nil,
            experimental: (try? JSONDecoder().decode(
                LSPAny.self,
                from: Data(#"{"workspace/getReferenceDocument":{"supported":true},"sourcekit/workspace/getReferenceDocument":{"supported":true}}"#.utf8)
            ))
        )
    }()

    private static func severity(_ severity: DiagnosticSeverity) -> Diagnostic.Severity {
        switch severity {
        case .error: .error
        case .warning: .warning
        default: .note
        }
    }

    private static func lspSeverity(_ severity: Diagnostic.Severity) -> DiagnosticSeverity {
        switch severity {
        case .error: .error
        case .warning: .warning
        case .note: .information
        }
    }
}

struct DiagnosticActionKey: Hashable {
    let fileURL: URL?
    let line: Int?
    let message: String

    init(_ diagnostic: Diagnostic) {
        fileURL = diagnostic.fileURL?.standardizedFileURL
        line = diagnostic.line
        message = Self.normalizedMessage(diagnostic.message)
    }

    private static func normalizedMessage(_ message: String) -> String {
        message.split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
            .lowercased()
    }
}

extension Notification.Name {
    static let languageServerDiagnosticsChanged = Notification.Name("Quill.languageServerDiagnosticsChanged")
    static let quillCodeActionsChanged = Notification.Name("Quill.codeActionsChanged")
}
