import SwiftUI
import Observation

@MainActor
@Observable
final class WorkspaceController {
    enum SidebarTab: Hashable, CaseIterable {
        case files
        case issues
        case changes
        case history

        var title: String {
            switch self {
            case .files: "Files"
            case .issues: "Issues"
            case .changes: "Changes"
            case .history: "History"
            }
        }

        var systemImage: String {
            switch self {
            case .files: "folder"
            case .issues: "exclamationmark.triangle"
            case .changes: "plusminus"
            case .history: "clock"
            }
        }

        var help: String {
            switch self {
            case .files: "Show project files"
            case .issues: "Show build issues"
            case .changes: "Show uncommitted changes"
            case .history: "Show commit history"
            }
        }
    }

    enum BottomTab: Hashable, CaseIterable {
        case console
        case terminal

        var title: String {
            switch self {
            case .console: "Console"
            case .terminal: "Terminal"
            }
        }
    }

    let projectURL: URL
    private(set) var rootURL: URL
    private(set) var container: XcodeContainer?
    var repoRoot: URL?
    var loadError: String?

    var schemes: [String] = []
    var destinations: [Destination] = []
    var selectedScheme: String?
    var selectedDestination: Destination?

    var status = "Ready"
    var diagnostics: [Diagnostic] = []
    var logLines: [LogLine] = []
    var sidebarTab: SidebarTab = .files
    var changesSelection: DiffSelection?
    var historySelection: DiffSelection?
    var isConsoleVisible = true
    var bottomTab: BottomTab = .console {
        didSet {
            if bottomTab == .terminal {
                terminalSession.start(in: rootURL)
            }
        }
    }
    let terminalSession = TerminalSession()
    var isBuilding = false
    var isRunning = false
    var documents: [OpenDocument] = []
    var activeDocumentID: URL?
    var pendingClose: OpenDocument?
    var fileTreeVersion = 0
    private(set) var isLoaded = false

    private var buildTask: Task<Void, Never>?
    private var runTask: Task<Void, Never>?
    private var launchTask: Task<Void, Never>?
    private var logTask: Task<Void, Never>?
    private var runningBundleID: String?
    private var runningDestination: Destination?

    init(projectURL: URL, container: XcodeContainer? = nil, rootURL: URL? = nil) {
        self.projectURL = projectURL
        self.container = container
        self.rootURL = rootURL ?? projectURL
        self.isLoaded = container != nil
    }

    var canStop: Bool {
        isBuilding || isRunning
    }

    var errorCount: Int {
        diagnostics.count { $0.severity == .error }
    }

    var warningCount: Int {
        diagnostics.count { $0.severity == .warning }
    }

    var activeDocument: OpenDocument? {
        guard let activeDocumentID else { return nil }
        return documents.first { $0.url == activeDocumentID }
    }

    var currentDiffSelection: DiffSelection? {
        switch sidebarTab {
        case .changes: changesSelection
        case .history: historySelection
        default: nil
        }
    }

    func load() async {
        guard !isLoaded else { return }
        isLoaded = true

        let located: XcodeContainer
        do {
            located = try ProjectLocator.locate(projectURL)
        } catch {
            let message = statusLine(from: error.localizedDescription)
            loadError = message
            status = message
            return
        }
        container = located
        rootURL = located.url.deletingLastPathComponent().standardizedFileURL
        RecentProjects.shared.record(rootURL)

        async let repositoryRoot = GitService().repositoryRoot(containing: rootURL)
        async let schemeResult = Self.loadSchemes(located)
        async let destinationResult = Self.loadDestinations()

        repoRoot = await repositoryRoot
        let schemeValue = await schemeResult
        applySchemes(schemeValue.schemes, failure: schemeValue.failure)
        applyDestinations(await destinationResult)
    }

    func refreshDestinations() async {
        let list = await Self.loadDestinations()
        destinations = list
        if let current = selectedDestination, let match = list.first(where: { $0.id == current.id }) {
            selectedDestination = match
        } else {
            selectedDestination = preferredDestination(in: list)
        }
    }

    func refreshFileTree() {
        fileTreeVersion += 1
    }

    func reloadCleanDocuments() {
        for document in documents {
            document.reloadFromDisk()
        }
    }

    func select(scheme: String) {
        selectedScheme = scheme
        UserDefaults.standard.set(scheme, forKey: schemeDefaultsKey)
    }

    func select(destination: Destination) {
        selectedDestination = destination
        UserDefaults.standard.set(destination.id, forKey: destinationDefaultsKey)
    }

    func openDocument(at url: URL, line: Int? = nil, column: Int? = nil) {
        let standardized = url.standardizedFileURL
        let document: OpenDocument
        if let existing = documents.first(where: { $0.url == standardized }) {
            document = existing
        } else {
            document = OpenDocument(url: standardized)
            documents.append(document)
        }
        activeDocumentID = document.url
        if let line {
            document.pendingSelection = OpenDocument.PendingSelection(
                token: UUID(),
                line: line,
                column: column ?? 1
            )
        }
    }

    func requestClose(_ document: OpenDocument) {
        if document.isDirty {
            pendingClose = document
        } else {
            closeImmediately(document)
        }
    }

    func closeActiveDocument() {
        guard let activeDocument else { return }
        requestClose(activeDocument)
    }

    func closeImmediately(_ document: OpenDocument) {
        documents.removeAll { $0.url == document.url }
        if activeDocumentID == document.url {
            activeDocumentID = documents.last?.url
        }
        if pendingClose?.url == document.url {
            pendingClose = nil
        }
    }

    func saveAndClose(_ document: OpenDocument) {
        do {
            try document.save()
        } catch {
            status = statusLine(from: error.localizedDescription)
        }
        closeImmediately(document)
    }

    @discardableResult
    func saveActiveDocument() -> Bool {
        guard let activeDocument else { return false }
        do {
            try activeDocument.save()
            return true
        } catch {
            status = statusLine(from: error.localizedDescription)
            return false
        }
    }

    @discardableResult
    func saveAllDocuments() -> Bool {
        for document in documents where document.isDirty {
            do {
                try document.save()
            } catch {
                status = statusLine(from: error.localizedDescription)
                return false
            }
        }
        return true
    }

    func startBuild() {
        guard !isBuilding, buildTask == nil else { return }
        buildTask = Task { [weak self] in
            guard let self else { return }
            _ = await self.performBuild()
            self.buildTask = nil
        }
    }

    func startRun() {
        if isRunning || isBuilding || runTask != nil {
            stop()
        }
        runTask = Task { [weak self] in
            guard let self else { return }
            await self.performRun()
            self.runTask = nil
        }
    }

    func showTerminal() {
        isConsoleVisible = true
        bottomTab = .terminal
        terminalSession.requestFocus()
    }

    func terminateTerminal() {
        terminalSession.terminate()
    }

    func stop() {
        buildTask?.cancel()
        runTask?.cancel()
        launchTask?.cancel()
        logTask?.cancel()
        buildTask = nil
        runTask = nil
        launchTask = nil
        logTask = nil
        isBuilding = false
        isRunning = false
        if let destination = runningDestination, destination.kind == .simulator, let bundleID = runningBundleID {
            Task { try? await RunService().terminate(bundleID: bundleID, udid: destination.id) }
        }
        runningBundleID = nil
        runningDestination = nil
        status = "Stopped"
    }

    private func performBuild() async -> Bool {
        guard let container, let scheme = selectedScheme, let destination = selectedDestination else {
            return false
        }
        guard saveAllDocuments() else { return false }

        diagnostics = []
        logLines.removeAll { $0.source == .build }
        isBuilding = true
        status = "Building \(scheme)…"
        defer { isBuilding = false }

        var seen = Set<String>()
        var failureDescription: String?

        do {
            for try await line in BuildService().build(container: container, scheme: scheme, destination: destination) {
                if Task.isCancelled { break }
                appendLog(LogLine(text: line, source: .build))
                if let diagnostic = DiagnosticParser.parse(line),
                   diagnostic.isReportable {
                    addDiagnostic(diagnostic, seen: &seen)
                }
            }
        } catch {
            failureDescription = statusLine(from: error.localizedDescription)
            if let failureDescription {
                appendLog(LogLine(text: failureDescription, source: .build))
            }
        }

        if Task.isCancelled { return false }

        let errors = errorCount
        if errors > 0 {
            status = errors == 1 ? "Build Failed: 1 error" : "Build Failed: \(errors) errors"
            return false
        }
        if let failureDescription {
            status = failureDescription
            return false
        }
        status = "Build Succeeded"
        return true
    }

    private func performRun() async {
        guard await performBuild() else { return }
        guard !Task.isCancelled else { return }
        guard let container, let scheme = selectedScheme, let destination = selectedDestination else { return }

        do {
            let product = try await BuildService().appProduct(
                container: container,
                scheme: scheme,
                destination: destination
            )
            guard !Task.isCancelled else { return }
            status = "Installing…"
            runningBundleID = product.bundleIdentifier
            runningDestination = destination

            if destination.kind == .simulator {
                try await RunService().bootIfNeeded(udid: destination.id)
                try RunService().openDeviceHub()
                try await RunService().install(app: product.appURL, udid: destination.id)
                guard !Task.isCancelled else { return }

                let launch = RunService().launch(bundleID: product.bundleIdentifier, udid: destination.id)
                let logs = RunService().logStream(udid: destination.id, executableName: product.executableName)
                isRunning = true
                status = "Running on \(destination.name)"
                launchTask = Task { [weak self] in
                    await self?.consume(launch, endsRun: true)
                }
                logTask = Task { [weak self] in
                    await self?.consume(logs, endsRun: false)
                }
            } else {
                try await RunService().install(app: product.appURL, deviceID: destination.id)
                guard !Task.isCancelled else { return }
                let launch = RunService().launch(bundleID: product.bundleIdentifier, deviceID: destination.id)
                isRunning = true
                status = "Running on \(destination.name)"
                launchTask = Task { [weak self] in
                    await self?.consume(launch, endsRun: true)
                }
            }
        } catch {
            guard !Task.isCancelled else { return }
            status = statusLine(from: error.localizedDescription)
            isRunning = false
        }
    }

    private func consume(_ stream: AsyncThrowingStream<String, Error>, endsRun: Bool) async {
        do {
            for try await line in stream {
                appendLog(LogLine(text: line, source: .app))
            }
        } catch {
        }
        guard !Task.isCancelled else { return }
        if endsRun {
            isRunning = false
            status = "Stopped"
            logTask?.cancel()
            logTask = nil
        }
    }

    private func addDiagnostic(_ diagnostic: Diagnostic, seen: inout Set<String>) {
        let key = [
            diagnostic.fileURL?.path ?? "",
            diagnostic.line.map(String.init) ?? "",
            diagnostic.column.map(String.init) ?? "",
            String(describing: diagnostic.severity),
            diagnostic.message,
        ].joined(separator: "|")
        guard seen.insert(key).inserted else { return }
        diagnostics.append(diagnostic)
    }

    private func appendLog(_ line: LogLine) {
        logLines.append(line)
        if logLines.count > 20_000 {
            logLines.removeFirst(logLines.count - 20_000)
        }
    }

    private func applySchemes(_ schemes: [String], failure: String?) {
        self.schemes = schemes
        if let failure {
            status = failure
        }
        let saved = UserDefaults.standard.string(forKey: schemeDefaultsKey)
        selectedScheme = schemes.first { $0 == saved } ?? schemes.first
    }

    private func applyDestinations(_ list: [Destination]) {
        destinations = list
        selectedDestination = preferredDestination(in: list)
    }

    private func preferredDestination(in list: [Destination]) -> Destination? {
        let savedID = UserDefaults.standard.string(forKey: destinationDefaultsKey)
        if let saved = list.first(where: { $0.id == savedID }) {
            return saved
        }
        if let booted = list.first(where: { $0.kind == .simulator && $0.isBooted }) {
            return booted
        }
        if let simulator = list.first(where: { $0.kind == .simulator }) {
            return simulator
        }
        return list.first
    }

    private var schemeDefaultsKey: String {
        "Quill.scheme.\(container?.url.standardizedFileURL.path ?? projectURL.standardizedFileURL.path)"
    }

    private var destinationDefaultsKey: String {
        "Quill.destination.\(container?.url.standardizedFileURL.path ?? projectURL.standardizedFileURL.path)"
    }

    private nonisolated static func loadSchemes(
        _ container: XcodeContainer
    ) async -> (schemes: [String], failure: String?) {
        do {
            return (try await SchemeService.schemes(for: container), nil)
        } catch {
            return ([], statusLine(from: error.localizedDescription))
        }
    }

    private nonisolated static func loadDestinations() async -> [Destination] {
        (try? await DestinationService().destinations()) ?? []
    }
}

func statusLine(from text: String) -> String {
    let line = text.split(separator: "\n").first.map(String.init) ?? text
    return line.trimmingCharacters(in: .whitespaces)
}
