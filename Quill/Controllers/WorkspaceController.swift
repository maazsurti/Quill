import AppKit
import LanguageServerProtocol
import SwiftUI
import Observation
import os

private let loadLogger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "app.quill.Quill", category: "load")

@MainActor
@Observable
final class WorkspaceController {
    enum SidebarTab: Hashable, CaseIterable {
        case files
        case issues
        case changes
        case history

        static let navigatorOrder: [SidebarTab] = [.files, .changes, .issues, .history]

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

    enum InspectorTab: Hashable, CaseIterable {
        case symbols
        case references
        case file

        static let order: [InspectorTab] = [.symbols, .references, .file]

        var title: String {
            switch self {
            case .symbols: "Symbols"
            case .references: "References"
            case .file: "File"
            }
        }

        var systemImage: String {
            switch self {
            case .symbols: "list.bullet.indent"
            case .references: "text.magnifyingglass"
            case .file: "doc.text.magnifyingglass"
            }
        }

        var help: String {
            switch self {
            case .symbols: "Show symbols in the current file"
            case .references: "Show symbol references"
            case .file: "Show file details"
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

    enum ActivityState: Equatable {
        case idle
        case loadingProject
        case building
        case testing
        case cleaning
        case running
        case loadingPackages
        case packageAction
        case succeeded
        case failed
        case stopped
    }

    let projectURL: URL
    private(set) var rootURL: URL
    private(set) var container: XcodeContainer?
    var repoRoot: URL?
    var loadError: String?

    var schemes: [String] = []
    var schemeKinds: [String: SchemeKind] = [:]
    var hiddenSchemes: Set<String> = []
    private(set) var schemeAppIcons: [String: NSImage] = [:]
    private var appIconTask: Task<Void, Never>?
    var destinations: [Destination] = []
    var selectedScheme: String? {
        didSet {
            guard selectedScheme != oldValue else { return }
            finderIndex.update(container: container, scheme: selectedScheme)
        }
    }
    var selectedDestination: Destination?

    var status = "Ready" {
        didSet {
            guard status != oldValue else { return }
            switch activityState {
            case .loadingProject, .building, .testing, .cleaning, .running, .packageAction, .loadingPackages:
                break
            case .idle, .succeeded, .failed, .stopped:
                activityState = .idle
            }
        }
    }
    private(set) var activityState: ActivityState = .idle
    private(set) var hasDiagnosticsVerdict = false
    var schemeSheet: SchemeSheet?
    var signingRequest = 0
    var buildDiagnostics: [Diagnostic] = []

    var diagnostics: [Diagnostic] {
        let server = languageServer.languageDiagnostics.values.flatMap { $0 }
        guard !server.isEmpty else { return IssueMerger.deduplicated(buildDiagnostics) }
        return IssueMerger.deduplicated(buildDiagnostics + server)
    }
    var logLines: [LogLine] = []
    var sidebarTab: SidebarTab = .files
    var inspectorTab: InspectorTab = .file {
        didSet {
            if inspectorTab == .references, isInspectorVisible, references.phase == .idle {
                findReferencesAtCaretIfAvailable()
            }
        }
    }
    var slicePreviewImage: NSImage?
    var slicePreviewSummary: String?
    var isSlicing = false
    var isAutoSliceEnabled = false
    var autoSliceTask: Task<Void, Never>?
    let inspector = InspectorState()
    var changesSelection: DiffSelection?
    var historySelection: DiffSelection?
    var isConsoleVisible = true
    var consoleHeight: CGFloat = 200
    var isNavigatorVisible = true
    var isInspectorVisible = false
    var inspectorWidth: CGFloat = 280
    var windowWidth: CGFloat = 1280
    var detailWidth: CGFloat = 0
    var runGroupHoverOverride: Bool?
    var isStatusCompact: Bool {
        if detailWidth > 0 { return detailWidth < 800 }
        return windowWidth > 0 && windowWidth < 1080
    }
    var isPreviewVisible = false
    var previewWidth: CGFloat = 340
    var previewZoomScale: CGFloat = 1.0
    let simulatorStream = SimulatorStreamService()
    var goToLineRequest = 0
    var toggleCommentRequest = 0
    var quickHelpRequest = 0
    var jumpToDefinitionRequest = 0
    var showIssueDetailRequest = 0
    var blameRequest = 0
    var showAuthors = false
    var findReferencesRequest = 0
    var fontStepRequest = 0
    var bottomTab: BottomTab = .console {
        didSet {
            if bottomTab == .terminal {
                terminalSession.start(in: rootURL)
            }
        }
    }
    private(set) var buildTasksCompleted = 0
    private(set) var buildTasksPlanned: Int?
    let terminalSession = TerminalSession()
    let languageServer: LanguageServerService
    let symbolOutline = SymbolOutlineStore()
    let jumpBar = JumpBarModel()
    let references: ReferencesModel
    let quickHelp = QuickHelpModel()
    var isBuilding = false
    var isTesting = false
    var isRunning = false
    var isRunQueued = false
    var documents: [OpenDocument] = [] {
        didSet {
            persistOpenTabs()
        }
    }
    var navigator = NavigatorActions()
    var activeDocumentID: URL? {
        didSet {
            closeFinderForDocumentActivation()
            guard activeDocumentID != oldValue else { return }
            persistOpenTabs()
            references.activeDocumentDidChange(to: activeDocumentID)
            quickHelp.clear()
            navigationDidChangeActiveDocument()
            if let document = activeDocument,
               document.pendingSelection == nil,
               let snapshot = rememberedPositions[document.url] {
                document.pendingRestore = OpenDocument.PendingRestore(
                    token: UUID(),
                    selection: snapshot.selection,
                    scroll: snapshot.scroll
                )
            }
            if let document = activeDocument, document.isTextDocument {
                symbolOutline.load(for: document, service: languageServer)
                jumpBar.configureWorkspace(
                    rootURL: rootURL,
                    projectName: container?.name ?? projectURL.deletingPathExtension().lastPathComponent,
                    containerURL: container?.url,
                    isPackage: container?.kind == .swiftPackage
                )
                jumpBar.activate(document: document, service: languageServer)
            } else {
                symbolOutline.reset()
                jumpBar.reset()
            }
        }
    }
    var pinnedDocumentIDs: Set<URL> = []
    var navigation = NavigationHistory()
    var isNavigating = false
    let editorProbe = EditorProbe()
    var rememberedPositions: [URL: EditorSnapshot] = [:]
    var pendingClose: OpenDocument?
    var pendingCloseOthers: [OpenDocument]?
    private(set) var closedDocumentIDs: [URL] = []
    private(set) var revealRequest: FileTreeReveal?
    private(set) var lastFontStep: FontStep = .bigger
    var fileTreeVersion = 0
    private(set) var packageDependencies: [PackageDependency] = []
    private(set) var localPackagePaths: Set<URL> = []
    private(set) var binaryFrameworkPaths: Set<URL> = []
    private(set) var isPackageActionRunning = false
    private(set) var packageRecoverySuggestion: PackageRecoverySuggestion?
    var addPackageSheet: AddPackageSheet?
    private var packageLoadTask: Task<Void, Never>?
    private var packageActionTask: Task<Void, Never>?
    private var packageActionHandle: ProcessHandle?
    private let packageProgress = PackageResolutionProgress()
    private var packageRowStates: [String: PackageRowState] = [:]
    private(set) var finder: FileFinderModel?
    var finderFilterScope: FinderFilterScope = .workspace
    private let finderIndex = FinderIndexStore()
    private var lastFinderQuery = ""
    private(set) var isFinderPresented = false
    private(set) var finderFocusRequest = 0
    private(set) var isLoaded = false
    private(set) var isLoadingProject = true
    private(set) var hasRestoredTabs = false
    private(set) var isCleaning = false

    private var buildTask: Task<Void, Never>?
    private var autoBuildTask: Task<Void, Never>?
    private var filesChangedSinceBuild = false
    private var projectWatcher: FinderFolderWatcher?
    private var testTask: Task<Void, Never>?
    private var cleanTask: Task<Void, Never>?
    private var runTask: Task<Void, Never>?
    private var launchTask: Task<Void, Never>?
    private var logTask: Task<Void, Never>?
    private var destinationTask: Task<Void, Never>?
    private var authoritativeTask: Task<Void, Never>?
    private var iconSeedTask: Task<Void, Never>?
    private var hasStartedOperation = false
    private var buildHandle: ProcessHandle?
    private var testHandle: ProcessHandle?
    private var cleanHandle: ProcessHandle?
    private var launchHandle: ProcessHandle?
    private var logHandle: ProcessHandle?
    private var stopRequested = false
    private var operationStart: ContinuousClock.Instant?
    private var loadStarted: ContinuousClock.Instant?
    private(set) var isLoadingSchemes = false
    private(set) var isLoadingDestinations = false
    private var projectCache: ProjectCache?
    private var runningDevicePID: Int32?
    private var terminationHandles: [ProcessHandle] = []
    private var runningBundleID: String?
    private var runningDestination: Destination?
    private var runningScheme: String?
    private var runningEntryID: UUID?
    private var didLogReady = false

    init(projectURL: URL, container: XcodeContainer? = nil, rootURL: URL? = nil) {
        let located = container ?? (try? ProjectLocator.locate(projectURL))
        let resolvedRoot = located?.rootURL.standardizedFileURL ?? rootURL ?? projectURL
        self.projectURL = projectURL
        self.container = located
        self.rootURL = resolvedRoot
        self.isLoaded = container != nil
        self.isLoadingProject = container == nil
        self.activityState = container == nil ? .loadingProject : .idle
        let languageServer = LanguageServerService(
            rootURL: located?.rootURL ?? rootURL ?? projectURL,
            container: located
        )
        self.languageServer = languageServer
        self.references = ReferencesModel(service: languageServer, rootURL: resolvedRoot)
        _ = NotificationCenter.default.addObserver(
            forName: .languageServerDiagnosticsChanged,
            object: languageServer,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.hasDiagnosticsVerdict = true
            }
        }
        navigator.controller = self
        Self.liveControllers.add(self)
        loadStarted = .now
        if container == nil, let located {
            primeFromDisk(located)
        }
    }

    static let liveControllers = NSHashTable<WorkspaceController>.weakObjects()

    static func terminateLiveRuns() {
        for controller in liveControllers.allObjects {
            controller.stop()
        }
    }

    var hasLaunchedProcess: Bool { launchHandle != nil }

    var projectRunKey: String {
        (container?.url ?? projectURL).standardizedFileURL.path.lowercased()
    }

    var matchingRunningApps: [RunningAppsStore.Entry] {
        RunningAppsStore.shared.entries(forProjectKey: projectRunKey)
    }

    var hasRunningApp: Bool { !matchingRunningApps.isEmpty }

    var runningAppSummary: String? {
        guard let entry = matchingRunningApps.last else { return nil }
        return "Running \(entry.scheme) on \(entry.destination.name)"
    }

    var canStop: Bool {
        isBuilding || isTesting || isRunning || isCleaning || hasRunningApp
    }

    var isBusy: Bool {
        isBuilding || isTesting || isRunning || isCleaning
    }

    var isLoadingPackages: Bool {
        packageDependencies.contains(where: \.isLoading)
    }

    var errorCount: Int {
        diagnostics.count { Self.isRootIssue($0) && $0.severity == .error }
    }

    var warningCount: Int {
        diagnostics.count { Self.isRootIssue($0) && $0.severity == .warning }
    }

    nonisolated static func isRootIssue(_ diagnostic: Diagnostic) -> Bool {
        diagnostic.parentID == nil && diagnostic.severity != .note
    }

    var displayedActivityState: ActivityState {
        if isLoadingPackages {
            switch activityState {
            case .idle, .succeeded, .failed, .stopped:
                return .loadingPackages
            case .loadingProject, .building, .testing, .cleaning, .running, .packageAction, .loadingPackages:
                break
            }
        }
        if hasRunningApp, !isBuilding, !isTesting, !isCleaning, !isLoadingProject,
           !isPackageActionRunning, !isLoadingPackages,
           [.idle, .running, .succeeded, .failed, .stopped].contains(activityState) {
            return .running
        }
        return activityState
    }

    var activeDocument: OpenDocument? {
        guard let activeDocumentID else { return nil }
        return documents.first { $0.url == activeDocumentID }
    }

    var restorableActiveDocument: OpenDocument? {
        guard isLoadingProject, loadError == nil, currentDiffSelection == nil,
              let document = activeDocument, document.url.isFileURL,
              Self.isRestorable(document), isInsideRoot(document.url),
              FileManager.default.fileExists(atPath: document.url.path)
        else { return nil }
        return document
    }

    private static func isRestorable(_ document: OpenDocument) -> Bool {
        document.isReadable || document.isAssetCatalog || document.isPDF || document.isImage || document.isVideo
    }

    private func isInsideRoot(_ url: URL) -> Bool {
        let rootPath = rootURL.standardizedFileURL.resolvingSymlinksInPath().path
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        return path.hasPrefix(rootPath + "/")
    }

    var currentDiffSelection: DiffSelection? {
        switch sidebarTab {
        case .changes: changesSelection
        case .history: historySelection
        default: nil
        }
    }

    func load(recordRecent: Bool = true) async {
        defer {
            isLoadingProject = false
            if activityState == .loadingProject {
                activityState = .idle
            }
        }
        guard !isLoaded else {
            hasRestoredTabs = true
            return
        }
        isLoadingProject = true
        activityState = .loadingProject
        isLoaded = true
        if loadStarted == nil { loadStarted = .now }
        logLoad("start")

        let located: XcodeContainer
        do {
            located = try ProjectLocator.locate(projectURL)
        } catch {
            let message = statusLine(from: error.localizedDescription)
            loadError = message
            status = message
            hasDiagnosticsVerdict = true
            startProjectWatcher()
            return
        }
        if container == nil {
            container = located
            rootURL = located.rootURL.standardizedFileURL
            primeFromDisk(located)
        }
        logLoad(firstSchemeLog)
        languageServer.update(container: located)
        rootURL = located.rootURL.standardizedFileURL
        if recordRecent { RecentProjects.shared.record(rootURL) }
        restoreOpenTabs()
        restorePins()
        hasRestoredTabs = true

        isLoadingSchemes = schemes.isEmpty
        isLoadingDestinations = destinations.isEmpty
        let prefetchedIcon: Task<SchemeAppIcon, Never>? = schemeAppIcons.isEmpty && !schemes.isEmpty
            && schemeKinds[selectedScheme ?? ""]?.isMacOS != true
            ? Task.detached(priority: .userInitiated) {
                SchemeAppIcon(image: SchemeAppIconService.assetIcon(for: located, platform: .iOS))
            }
            : nil
        if schemeKinds.isEmpty, !schemes.isEmpty {
            let names = schemes + Array(hiddenSchemes)
            let kindsStarted = ContinuousClock.now
            let kinds = await SchemeIconService.kinds(for: located, schemeNames: names)
            let kindsMS = Self.milliseconds(kindsStarted.duration(to: .now))
            guard self.container == located else {
                hasDiagnosticsVerdict = true
                return
            }
            schemeKinds = kinds
            logLoad("scheme kinds \(kinds.count) \(kindsMS)ms")
            persistCache()
        }

        if destinations.isEmpty, let scheme = selectedScheme {
            let platform = destinationPlatform(for: scheme)
            let quick = await DestinationService().quickDestinations(platform: platform)
            if !quick.isEmpty, !Task.isCancelled, self.container == located {
                destinations = quick
                selectedDestination = preferredDestination(in: quick)
                isLoadingDestinations = false
                logLoad("destinations quick \(quick.count) \(selectedDestination?.name ?? "none")")
                logReadyIfNeeded()
            }
        }
        refreshLanguageServerContext()
        Task { [weak self] in
            let root = await GitService().repositoryRoot(containing: located.rootURL)
            guard let self, self.container == located, !Task.isCancelled else { return }
            self.repoRoot = root
        }
        if iconSchemes.contains(where: { schemeAppIcons[$0] == nil && schemeKinds[$0]?.isApp == true }) {
            iconSeedTask?.cancel()
            iconSeedTask = Task { [weak self] in
                guard let self, !Task.isCancelled, self.container == located else { return }
                await self.seedIconImmediately(located, prefetched: prefetchedIcon)
            }
        }
        logLoad("ui ready \(selectedScheme ?? "none") destination \(selectedDestination?.name ?? "none")")
        logReadyIfNeeded()
        HighlightWarmup.start(projectURL: rootURL)
        refreshPackageDependencies()
        startProjectWatcher()
        authoritativeTask?.cancel()
        authoritativeTask = Task { [weak self] in
            await self?.refreshAuthoritativeSchemes(for: located)
        }
    }

    private func refreshAuthoritativeSchemes(for located: XcodeContainer) async {
        async let schemeResult = Self.loadSchemes(located)

        let schemeValue = await schemeResult
        guard !Task.isCancelled, self.container == located else { return }
        let previousScheme = selectedScheme
        applySchemes(schemeValue.schemes, hidden: schemeValue.hidden, failure: schemeValue.failure)
        isLoadingSchemes = false
        logLoad("first scheme \(selectedScheme ?? "none") authoritative")
        if selectedScheme != previousScheme {
            destinationTask?.cancel()
            destinationTask = Task { [weak self] in
                await self?.reloadDestinations()
            }
        }
        let kinds = await SchemeIconService.kinds(
            for: located,
            schemeNames: schemes + Array(hiddenSchemes)
        )
        guard !Task.isCancelled, self.container == located else { return }
        schemeKinds = kinds
        persistCache()
        refreshAppIcons()
        if let task = destinationTask {
            await task.value
        } else {
            await reloadDestinations()
        }
        guard !Task.isCancelled, self.container == located else { return }
        isLoadingDestinations = false
        logLoad("destinations \(destinations.count)")
        if selectedScheme != previousScheme {
            refreshLanguageServerContext()
        }
        guard !Task.isCancelled, !hasStartedOperation else { return }
        startBuild()
    }

    private func startProjectWatcher() {
        projectWatcher?.stop()
        projectWatcher = FinderFolderWatcher(root: rootURL) { [weak self] paths in
            self?.projectFilesDidChange(paths)
        }
    }

    private func projectFilesDidChange(_ paths: [String]) {
        let rootPath = rootURL.standardizedFileURL.resolvingSymlinksInPath().path
        let openDocuments = documents.map {
            (path: $0.url.standardizedFileURL.resolvingSymlinksInPath().path, document: $0)
        }
        let documentsByPath = Dictionary(
            openDocuments.map { ($0.path, $0.document) },
            uniquingKeysWith: { first, _ in first }
        )
        var hasRelevantPath = false
        var openDocumentChanged = false
        for path in paths {
            let resolved = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
            guard resolved.hasPrefix(rootPath + "/") else { continue }
            let relative = String(resolved.dropFirst(rootPath.count + 1))
            if ProjectFileFilter.isExcludedFromWatch(relativePath: relative) { continue }
            if let document = documentsByPath[resolved] {
                openDocumentChanged = document.reloadFromDisk() || openDocumentChanged
                continue
            }
            let affected = openDocuments.filter { $0.path.hasPrefix(resolved + "/") }
            if !affected.isEmpty {
                for entry in affected {
                    openDocumentChanged = entry.document.reloadFromDisk() || openDocumentChanged
                }
                continue
            }
            hasRelevantPath = true
        }
        guard hasRelevantPath || openDocumentChanged else { return }
        if hasRelevantPath {
            fileTreeVersion += 1
        }
        scheduleAutoBuild()
    }

    func scheduleAutoBuild() {
        guard container != nil else { return }
        filesChangedSinceBuild = true
        autoBuildTask?.cancel()
        autoBuildTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled, let self else { return }
            self.buildIfFilesChanged()
        }
    }

    private func buildIfFilesChanged() {
        guard filesChangedSinceBuild, container != nil,
              selectedScheme != nil, selectedDestination != nil else { return }
        guard !isBuilding, !isTesting, !isCleaning else {
            scheduleAutoBuild()
            return
        }
        startBuild(isAutoBuild: true)
    }

    func refreshDestinations() async {
        await reloadDestinations()
    }

    private func apply(cache: ProjectCache, container: XcodeContainer) {
        hiddenSchemes = Set(cache.hiddenSchemes)
        schemes = cache.schemes
        schemeKinds = cache.schemeKinds.mapValues { ProjectCacheService.kind(for: $0) }
        let saved = UserDefaults.standard.string(forKey: schemeDefaultsKey)
        selectedScheme = cache.selectedScheme.flatMap { schemes.contains($0) ? $0 : nil }
            ?? schemes.first { $0 == saved }
            ?? schemes.first
        if !cache.destinations.isEmpty {
            destinations = cache.destinations.compactMap(\.destination)
            if let id = cache.selectedDestinationID,
               let match = destinations.first(where: { $0.id == id }) {
                selectedDestination = match
            } else {
                selectedDestination = preferredDestination(in: destinations)
            }
        }
        for (scheme, name) in cache.iconFiles {
            if let image = ProjectCacheService.icon(named: name, for: container) {
                schemeAppIcons[scheme] = image
            }
        }
    }

    private var firstSchemeLog: String {
        let scheme = selectedScheme ?? "none"
        let icon = selectedScheme.map { schemeAppIcons[$0] != nil } ?? false
        let source = projectCache != nil ? "cached" : "seeded"
        return "first scheme \(scheme) \(source) icon \(icon)"
    }

    private var iconSchemes: [String] {
        var names = schemes
        if let selectedScheme, !names.contains(selectedScheme) { names.append(selectedScheme) }
        return names
    }

    private func primeFromDisk(_ container: XcodeContainer) {
        restoreSavedDestination()
        if let cached = ProjectCacheService.load(for: container) {
            projectCache = cached
            apply(cache: cached, container: container)
        } else {
            seedFromDisk(container)
        }
        isLoadingSchemes = schemes.isEmpty
        isLoadingDestinations = destinations.isEmpty
        logReadyIfNeeded()
    }

    private func seedFromDisk(_ container: XcodeContainer) {
        let disk = SchemeFileService.diskSchemeFiles(for: container).map(\.name)
        var names = disk
        let started = ContinuousClock.now
        if names.isEmpty {
            names = SchemeFileService.autogeneratedSchemeNames(for: container)
        }
        let parseMS = Self.milliseconds(started.duration(to: .now))
        let ordered = SchemeOrderService.applyOnDisk(names, for: container)
        hiddenSchemes = ordered.hidden
        schemes = ordered.schemes
        let projectName = container.url.deletingPathExtension().lastPathComponent
        selectedScheme = preferredScheme(in: ordered.schemes, diskSchemes: disk, projectName: projectName)
        logLoad("autoschemes \(names.count - disk.count) parse \(parseMS)ms")
    }

    private func preferredScheme(in visible: [String], diskSchemes: [String], projectName: String?) -> String? {
        guard !visible.isEmpty else { return nil }
        let saved = UserDefaults.standard.string(forKey: schemeDefaultsKey)
        if let saved, visible.contains(saved) { return saved }
        if let projectName, visible.contains(projectName) { return projectName }
        if let projectName {
            let normalized = Self.normalizedSchemeName(projectName)
            if let match = visible.first(where: { Self.normalizedSchemeName($0) == normalized }) {
                return match
            }
        }
        if let match = visible.first(where: { diskSchemes.contains($0) }) {
            return match
        }
        return visible.first { schemeKinds[$0]?.isApp == true } ?? visible.first
    }

    private static func normalizedSchemeName(_ name: String) -> String {
        name.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    private func destinationPlatform(for scheme: String) -> Destination.Platform? {
        guard case let .application(platform)? = schemeKinds[scheme] else { return nil }
        switch platform {
        case .iOS: return .iOS
        case .macOS: return .macOS
        case .tvOS: return .tvOS
        case .visionOS: return .visionOS
        case .watchOS: return .watchOS
        }
    }

    private func seedIcon(_ container: XcodeContainer) {
        let pending = iconSchemes.filter { schemeAppIcons[$0] == nil && schemeKinds[$0]?.isApp == true }
        guard !pending.isEmpty else { return }
        let macOS = pending.filter { schemeKinds[$0]?.isMacOS == true }
        let iOS = pending.filter { schemeKinds[$0]?.isMacOS != true }
        seedIcons(iOS, platform: .iOS, container: container)
        seedIcons(macOS, platform: .macOS, container: container)
    }

    private func seedIconImmediately(
        _ container: XcodeContainer,
        prefetched: Task<SchemeAppIcon, Never>? = nil
    ) async {
        let pending = iconSchemes.filter { schemeAppIcons[$0] == nil && schemeKinds[$0]?.isApp == true }
        guard !pending.isEmpty else { return }
        let groups: [(platform: Destination.Platform, schemes: [String])] = [
            (.iOS, pending.filter { schemeKinds[$0]?.isMacOS != true }),
            (.macOS, pending.filter { schemeKinds[$0]?.isMacOS == true })
        ]
        for group in groups where !group.schemes.isEmpty {
            let prefetchedImage: NSImage?
            let source: String
            if group.platform == .iOS, let prefetched {
                prefetchedImage = await prefetched.value.image
                source = "prefetched"
            } else {
                prefetchedImage = await Task.detached(priority: .userInitiated) {
                    SchemeAppIconService.assetIcon(for: container, platform: group.platform)
                }.value
                source = "disk"
            }
            guard let image = prefetchedImage, !Task.isCancelled, self.container == container else { continue }
            for scheme in group.schemes {
                schemeAppIcons[scheme] = image
                logLoad("app icon \(scheme) \(source)")
            }
            persistCache()
            logReadyIfNeeded()
            writeIcons(image, schemes: group.schemes, container: container)
        }
    }

    private func writeIcons(_ image: NSImage, schemes: [String], container: XcodeContainer) {
        let payload = SchemeAppIcon(image: image)
        Task { [weak self] in
            let names = await Task.detached(priority: .utility) {
                guard let image = payload.image else { return [:] as [String: String] }
                var result: [String: String] = [:]
                for scheme in schemes {
                    if let name = ProjectCacheService.writeIcon(image, scheme: scheme, for: container) {
                        result[scheme] = name
                    }
                }
                return result
            }.value
            guard let self, !Task.isCancelled, self.container == container else { return }
            var cache = self.projectCache ?? ProjectCache()
            cache.iconFiles.merge(names) { _, new in new }
            self.projectCache = cache
            self.persistCache()
        }
    }

    private func seedIcons(_ schemes: [String], platform: Destination.Platform, container: XcodeContainer) {
        guard !schemes.isEmpty else { return }
        Task { [weak self] in
            let result = await Task.detached(priority: .utility) {
                SchemeAppIcon(image: SchemeAppIconService.assetIcon(for: container, platform: platform))
            }.value
            guard let self, !Task.isCancelled, self.container == container, let image = result.image else {
                return
            }
            var cache = self.projectCache ?? ProjectCache()
            for scheme in schemes {
                self.schemeAppIcons[scheme] = image
                if let name = ProjectCacheService.writeIcon(image, scheme: scheme, for: container) {
                    cache.iconFiles[scheme] = name
                }
                self.logLoad("app icon \(scheme) disk")
            }
            self.projectCache = cache
            self.persistCache()
        }
    }

    private func restoreSavedDestination() {
        if let data = UserDefaults.standard.data(forKey: destinationDataDefaultsKey),
           let cached = try? JSONDecoder().decode(CachedDestination.self, from: data),
           let destination = cached.destination {
            selectedDestination = destination
            return
        }
        guard let id = UserDefaults.standard.string(forKey: destinationDefaultsKey) else { return }
        selectedDestination = ProjectCacheService.placeholderDestination(id: id)
    }

    func persistCache() {
        guard let container else { return }
        var cache = projectCache ?? ProjectCache()
        cache.schemes = schemes
        cache.hiddenSchemes = Array(hiddenSchemes)
        cache.schemeKinds = Dictionary(uniqueKeysWithValues: schemeKinds.map {
            ($0.key, ProjectCacheService.kindKey(for: $0.value))
        })
        cache.selectedScheme = selectedScheme
        cache.destinations = destinations.map { CachedDestination($0) }
        cache.selectedDestinationID = selectedDestination?.id
        projectCache = cache
        ProjectCacheService.save(cache, for: container)
    }

    func requestSigning() {
        signingRequest += 1
    }

    func signingDidChange() {
        destinationTask?.cancel()
        destinationTask = Task { await self.reloadDestinations() }
    }

    func refreshFileTree(includePackages: Bool = true) {
        fileTreeVersion += 1
        if includePackages {
            refreshPackageDependencies()
        }
    }

    func swipeNavigator(_ direction: Int) {
        let order = SidebarTab.navigatorOrder
        guard let index = order.firstIndex(of: sidebarTab) else { return }
        let next = index + direction
        guard order.indices.contains(next) else { return }
        sidebarTab = order[next]
    }

    func selectNavigatorTab(at index: Int) {
        let order = SidebarTab.navigatorOrder
        guard order.indices.contains(index) else { return }
        sidebarTab = order[index]
    }

    func dragNavigator(from start: Int, to end: Int) {
        let order = SidebarTab.navigatorOrder
        guard order.indices.contains(start), order.indices.contains(end) else { return }
        let step = start <= end ? 1 : -1
        var index = start
        while true {
            selectNavigatorTab(at: index)
            if index == end { break }
            index += step
        }
    }

    func refreshPackageDependencies() {
        guard let container else { return }
        let isInitialLoad = self.packageDependencies.isEmpty
        packageLoadTask?.cancel()
        packageLoadTask = Task { [weak self] in
            let derivedDataPath = BuildService().derivedDataPath(for: container)
            let binaryFrameworks = await Task.detached(priority: .userInitiated) {
                BinaryFrameworkLoader.load(container: container)
            }.value
            guard let self, !Task.isCancelled, self.container == container else { return }
            self.binaryFrameworkPaths = binaryFrameworks.paths

            if isInitialLoad {
                let placeholders = await Task.detached(priority: .userInitiated) {
                    PackageDependencyLoader.placeholders(container: container, derivedDataPath: derivedDataPath)
                }.value
                guard !Task.isCancelled, self.container == container else { return }
                self.packageDependencies = self.applyingPackageRowStates(
                    to: self.merged(placeholders, frameworks: binaryFrameworks.dependencies)
                )
                self.fileTreeVersion += 1
            }

            let result = await PackageDependencyLoader.load(
                container: container,
                derivedDataPath: derivedDataPath
            )
            guard !Task.isCancelled, self.container == container else { return }
            if isInitialLoad {
                self.packageDependencies = self.applyingPackageRowStates(
                    to: self.merged(result.dependencies, frameworks: binaryFrameworks.dependencies)
                )
                let resultPackagesChanged = self.localPackagePaths != result.localPackages
                self.localPackagePaths = result.localPackages
                if resultPackagesChanged {
                    self.fileTreeVersion += 1
                }
            }

            let expanded = await PackageDependencyLoader.expandLocalPackages(in: result, container: container)
            guard !Task.isCancelled, self.container == container else { return }
            let nextDependencies = self.applyingPackageRowStates(
                to: self.merged(expanded.dependencies, frameworks: binaryFrameworks.dependencies)
            )
            if self.packageDependencies != nextDependencies {
                self.packageDependencies = nextDependencies
            }
            let expandedPackagesChanged = self.localPackagePaths != expanded.localPackages
            self.localPackagePaths = expanded.localPackages
            if expandedPackagesChanged {
                self.fileTreeVersion += 1
            }
        }
    }

    private func merged(_ dependencies: [PackageDependency], frameworks: [PackageDependency]) -> [PackageDependency] {
        guard !frameworks.isEmpty else { return dependencies }
        let known = Set(dependencies.map { $0.identity.lowercased() })
        return dependencies + frameworks.filter { !known.contains($0.identity.lowercased()) }
    }

    private enum PackageRowState {
        case fetching
        case resolved(version: String)
        case failed(message: String)
    }

    private func applyingPackageRowStates(to dependencies: [PackageDependency]) -> [PackageDependency] {
        guard !packageRowStates.isEmpty else { return dependencies }
        return dependencies.map { dependency in
            guard let state = packageRowStates[dependency.identity.lowercased()] else { return dependency }
            switch state {
            case .fetching:
                return PackageDependency(
                    identity: dependency.identity,
                    name: dependency.name,
                    version: dependency.version,
                    checkoutURL: dependency.checkoutURL,
                    isLocal: dependency.isLocal,
                    isLoading: true
                )
            case .resolved(let version):
                return PackageDependency(
                    identity: dependency.identity,
                    name: dependency.name,
                    version: version,
                    checkoutURL: dependency.checkoutURL,
                    isLocal: dependency.isLocal,
                    isLoading: false
                )
            case .failed(let message):
                return PackageDependency(
                    identity: dependency.identity,
                    name: dependency.name,
                    version: "",
                    checkoutURL: nil,
                    isLocal: dependency.isLocal,
                    isLoading: false,
                    failure: message
                )
            }
        }
    }

    private func beginPackageProgress() async {
        packageRowStates = [:]
        await packageProgress.begin(identities: packageDependencies.map(\.identity))
    }

    private func trackPackageLines(_ lines: [String]) async {
        guard !lines.isEmpty else { return }
        let updates = await packageProgress.consume(lines)
        guard !updates.isEmpty else { return }
        var changed = false
        for update in updates {
            let identity = update.identity.lowercased()
            switch update.state {
            case .fetching:
                packageRowStates[identity] = .fetching
            case .resolved(let version):
                packageRowStates[identity] = .resolved(version: version)
            case .failed(let message):
                packageRowStates[identity] = .failed(message: message)
            }
            if packageDependencies.contains(where: { $0.identity.lowercased() == identity }) {
                changed = true
            }
        }
        guard changed else { return }
        packageDependencies = applyingPackageRowStates(to: packageDependencies)
    }

    private func settlePackageProgress() {
        packageRowStates = packageRowStates.filter { _, state in
            if case .failed = state { return true }
            return false
        }
    }

    func presentAddPackage() {
        guard let container, !isPackageActionRunning else { return }
        addPackageSheet = AddPackageSheet(targets: PackageDependencyLoader.packageTargets(container: container))
    }

    func addPackage(url: String, rule: PackageRule, value: String, target: PackageTarget) async -> String? {
        guard let container, !isPackageActionRunning else {
            return "Package activity is already running."
        }
        isPackageActionRunning = true
        activityState = .packageAction
        let started = ContinuousClock.now
        status = "Adding Package…"
        defer {
            isPackageActionRunning = false
            if activityState == .packageAction, !isBuilding, !isTesting, !isCleaning, !isRunning {
                activityState = .idle
            }
        }
        let outcome = await PackageOperations.add(
            container: container,
            url: url,
            rule: rule,
            value: value,
            target: target
        )
        appendPackageLines(outcome.lines)
        guard outcome.succeeded else {
            let message = statusLine(from: outcome.lines.last ?? "The package was not added.")
            appendLog(LogLine(text: "error: \(message)", source: .app))
            status = "Package Not Added"
            return message
        }
        status = Self.finishedStatus("Package Added", started: started)
        refreshPackageDependencies()
        return nil
    }

    func dismissPackageRecoverySuggestion() {
        packageRecoverySuggestion = nil
    }

    func applyPackageRecoverySuggestion() {
        guard let suggestion = packageRecoverySuggestion else { return }
        packageRecoverySuggestion = nil
        switch suggestion.kind {
        case .resetCaches:
            resetPackageCaches()
        case .resolvePackages:
            resolvePackageVersions()
        }
    }

    func resetPackageCaches() {
        guard let container, !isPackageActionRunning else { return }
        guard !isBuilding, !isTesting, !isCleaning, buildTask == nil, testTask == nil, cleanTask == nil else {
            status = "Wait for current build to finish"
            return
        }
        packageRecoverySuggestion = nil
        isPackageActionRunning = true
        activityState = .packageAction
        status = "Resetting Package Caches…"
        operationStart = .now
        packageActionTask = Task { [weak self] in
            guard let self else { return }
            let derivedDataPath = BuildService().derivedDataPath(for: container)
            if let error = await PackageOperations.resetCaches(derivedDataPath: derivedDataPath) {
                self.appendLog(LogLine(text: "error: \(error)", source: .app))
                self.status = "Reset Failed"
            } else {
                self.appendLog(LogLine(text: "Removed \(PackageOperations.sourcePackagesPath(derivedDataPath: derivedDataPath).path)", source: .app))
                await self.runPackageResolution(container: container, derivedDataPath: derivedDataPath, successStatus: "Package Caches Reset")
            }
            self.finishPackageAction()
        }
    }

    func resolvePackageVersions() {
        guard let container, !isPackageActionRunning else { return }
        guard !isBuilding, !isTesting, !isCleaning, buildTask == nil, testTask == nil, cleanTask == nil else {
            status = "Wait for current build to finish"
            return
        }
        packageRecoverySuggestion = nil
        isPackageActionRunning = true
        activityState = .packageAction
        status = "Resolving Package Versions…"
        operationStart = .now
        packageActionTask = Task { [weak self] in
            guard let self else { return }
            await self.runPackageResolution(
                container: container,
                derivedDataPath: BuildService().derivedDataPath(for: container),
                successStatus: "Package Versions Resolved"
            )
            self.finishPackageAction()
        }
    }

    func updatePackageVersions() {
        guard let container, !isPackageActionRunning else { return }
        guard !isBuilding, !isTesting, !isCleaning, buildTask == nil, testTask == nil, cleanTask == nil else {
            status = "Wait for current build to finish"
            return
        }
        packageRecoverySuggestion = nil
        isPackageActionRunning = true
        activityState = .packageAction
        status = "Updating Package Versions…"
        operationStart = .now
        packageActionTask = Task { [weak self] in
            guard let self else { return }
            let resolvedURL = PackageOperations.resolvedFileURL(container: container)
            let backup = resolvedURL.flatMap { try? Data(contentsOf: $0) }
            if let resolvedURL {
                try? FileManager.default.removeItem(at: resolvedURL)
            }
            _ = await PackageOperations.resetCaches(
                derivedDataPath: BuildService().derivedDataPath(for: container)
            )
            let resolved = await self.runPackageResolution(
                container: container,
                derivedDataPath: BuildService().derivedDataPath(for: container),
                successStatus: "Package Versions Updated"
            )
            if !resolved, let resolvedURL, let backup {
                try? backup.write(to: resolvedURL, options: .atomic)
                self.appendLog(LogLine(text: "Restored the previous Package.resolved file.", source: .app))
            }
            self.finishPackageAction()
        }
    }

    private func runPackageResolution(
        container: XcodeContainer,
        derivedDataPath: URL,
        successStatus: String
    ) async -> Bool {
        let started = ContinuousClock.now
        languageServer.pauseDiagnostics()
        buildDiagnostics = buildDiagnostics.filter { !$0.message.localizedCaseInsensitiveContains("no such module") }
        let command = PackageOperations.resolveCommand(
            container: container,
            scheme: selectedScheme,
            derivedDataPath: derivedDataPath
        )
        appendLog(LogLine(text: command.description, source: .app))
        await beginPackageProgress()
        let (stream, handle) = ProcessService().stream(command)
        packageActionHandle = handle
        var tail: [String] = []
        var exitStatus = Int32(-1)
        for await event in stream {
            switch event {
            case .lines(let batch):
                tail.append(contentsOf: batch)
                if tail.count > 40 {
                    tail.removeFirst(tail.count - 40)
                }
                appendPackageLines(batch)
                await trackPackageLines(batch)
            case .exit(let code):
                exitStatus = code
            }
        }
        packageActionHandle = nil
        settlePackageProgress()
        guard exitStatus == 0 else {
            let message = statusLine(from: ProcessError.nonZeroExit(code: exitStatus, lastLines: tail).localizedDescription)
            appendLog(LogLine(text: "error: \(message)", source: .app))
            packageRecoverySuggestion = PackageIssueAdvisor.suggest(diagnostics: buildDiagnostics, outputLines: tail)
            status = "Package Resolution Failed"
            return false
        }
        packageRecoverySuggestion = nil
        if BuildSettingsProvider.hasBuiltProducts(derivedDataPath: derivedDataPath) {
            languageServer.resumeDiagnostics()
            languageServer.refreshWorkspace()
            status = Self.finishedStatus(successStatus, started: started)
        } else {
            status = Self.finishedStatus("\(successStatus) — build to refresh module index", started: started)
        }
        return true
    }

    private func appendPackageLines(_ lines: [String]) {
        appendLogs(lines.filter { !$0.isEmpty }.map { LogLine(text: $0, source: .app) })
    }

    private func finishPackageAction() {
        isPackageActionRunning = false
        packageActionTask = nil
        packageActionHandle = nil
        operationStart = nil
        if activityState == .packageAction, !isBuilding, !isTesting, !isCleaning, !isRunning {
            activityState = .idle
        }
        settlePackageProgress()
        refreshPackageDependencies()
    }

    func reloadCleanDocuments() {
        var changed = false
        for document in documents {
            changed = document.reloadFromDisk() || changed
        }
        if changed {
            scheduleAutoBuild()
        }
    }

    func select(scheme: String) {
        guard scheme != selectedScheme else { return }
        if let previous = selectedScheme, hiddenSchemes.contains(previous) {
            schemes.removeAll { $0 == previous }
        }
        selectedScheme = scheme
        UserDefaults.standard.set(scheme, forKey: schemeDefaultsKey)
        destinationTask?.cancel()
        destinationTask = Task {
            await self.reloadDestinations()
            self.refreshLanguageServerContext()
        }
    }

    func select(destination: Destination) {
        selectedDestination = destination
        UserDefaults.standard.set(destination.id, forKey: destinationDefaultsKey)
        if let data = try? JSONEncoder().encode(CachedDestination(destination)) {
            UserDefaults.standard.set(data, forKey: destinationDataDefaultsKey)
        }
        refreshLanguageServerContext()
    }

    func refreshLanguageServerContext() {
        languageServer.updateContext(scheme: selectedScheme, destination: selectedDestination)
        if selectedScheme != nil {
            languageServer.startForProject()
        }
    }

    func openFinder() {
        guard !isLoadingProject else { return }
        if isFinderPresented {
            finderFocusRequest += 1
            return
        }
        finderIndex.prepare(
            root: rootURL,
            dependencies: packageDependencies,
            container: container,
            scheme: selectedScheme
        )
        let model = FileFinderModel(index: finderIndex)
        model.scope = finderFilterScope
        model.load(
            openFiles: documents.compactMap { document in
                return FinderFile(
                    url: document.url,
                    name: document.name,
                    relativePath: FileTree.relativePath(from: rootURL, to: document.url)
                )
            },
            activeFileURL: activeDocument?.url
        )
        model.query = lastFinderQuery
        finder = model
        isFinderPresented = true
    }

    func dismissFinder() {
        guard isFinderPresented else { return }
        lastFinderQuery = finder?.query ?? lastFinderQuery
        isFinderPresented = false
        finder = nil
    }

    private func closeFinderForDocumentActivation() {
        guard isFinderPresented else { return }
        lastFinderQuery = finder?.query ?? lastFinderQuery
        isFinderPresented = false
        finder = nil
    }

    func openFinderSelection() {
        guard let file = finder?.selectedFile else { return }
        lastFinderQuery = finder?.query ?? lastFinderQuery
        isFinderPresented = false
        finder = nil
        openDocument(at: file.url)
    }

    func openDocument(
        at url: URL,
        line: Int? = nil,
        column: Int? = nil,
        length: Int = 0,
        endLine: Int? = nil,
        endColumn: Int? = nil,
        text: String? = nil,
        flash: Bool = false
    ) {
        let standardized = url.isFileURL ? url.standardizedFileURL : url
        let document: OpenDocument
        if let existing = documents.first(where: { $0.url == standardized }) {
            document = existing
        } else if let text {
            document = OpenDocument(url: standardized, readOnly: true, text: text)
            documents.append(document)
        } else if standardized.isFileURL {
            document = OpenDocument(url: standardized)
            documents.append(document)
        } else {
            return
        }
        if let line {
            document.pendingRestore = nil
            document.pendingSelection = OpenDocument.PendingSelection(
                token: UUID(),
                line: line,
                column: column ?? 1,
                length: length,
                endLine: endLine,
                endColumn: endColumn,
                flash: flash
            )
        }
        activeDocumentID = document.url
        if standardized.isFileURL, document.isTextDocument {
            languageServer.didOpen(document: document)
        }
    }

    var unpinnedDocuments: [OpenDocument] {
        documents.filter { !pinnedDocumentIDs.contains($0.url) }
    }

    func isPinned(_ document: OpenDocument) -> Bool {
        pinnedDocumentIDs.contains(document.url)
    }

    func pin(_ document: OpenDocument) {
        guard !isPinned(document), let current = documents.firstIndex(where: { $0.url == document.url })
        else { return }
        let pinnedCount = documents.count { pinnedDocumentIDs.contains($0.url) }
        documents.remove(at: current)
        pinnedDocumentIDs.insert(document.url)
        documents.insert(document, at: min(pinnedCount, documents.count))
        persistPins()
    }

    func unpin(_ document: OpenDocument) {
        guard isPinned(document), let current = documents.firstIndex(where: { $0.url == document.url })
        else { return }
        documents.remove(at: current)
        pinnedDocumentIDs.remove(document.url)
        let pinnedCount = documents.count { pinnedDocumentIDs.contains($0.url) }
        documents.insert(document, at: min(pinnedCount, documents.count))
        persistPins()
    }

    func togglePin(_ document: OpenDocument) {
        if isPinned(document) {
            unpin(document)
        } else {
            pin(document)
        }
    }

    func revealInProjectNavigator(_ document: OpenDocument) {
        sidebarTab = .files
        isNavigatorVisible = true
        revealRequest = FileTreeReveal(url: document.url.standardizedFileURL, token: UUID())
    }

    func reopenClosedTab() {
        while let url = closedDocumentIDs.popLast() {
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            openDocument(at: url)
            return
        }
    }

    var canReopenClosedTab: Bool {
        closedDocumentIDs.contains { FileManager.default.fileExists(atPath: $0.path) }
    }

    var canCloseOtherTabs: Bool {
        activeDocument.map { !otherClosableDocuments(than: $0).isEmpty } ?? false
    }

    var canCloseTabsToRight: Bool {
        activeDocument.map { !closableDocuments(toRightOf: $0).isEmpty } ?? false
    }

    var canCloseAllTabs: Bool {
        !unpinnedDocuments.isEmpty
    }

    var pinMenuTitle: String {
        guard let activeDocument else { return "Pin Tab" }
        return isPinned(activeDocument) ? "Unpin Tab" : "Pin Tab"
    }

    func otherClosableDocuments(than document: OpenDocument) -> [OpenDocument] {
        documents.filter { $0.url != document.url && !pinnedDocumentIDs.contains($0.url) }
    }

    func closableDocuments(toRightOf document: OpenDocument) -> [OpenDocument] {
        guard let index = documents.firstIndex(where: { $0.url == document.url }) else { return [] }
        return Array(documents[(index + 1)...]).filter { !pinnedDocumentIDs.contains($0.url) }
    }

    func requestClose(_ document: OpenDocument) {
        if document.isDirty {
            pendingClose = document
        } else {
            closeImmediately(document)
        }
    }

    func closeActiveTab() -> Bool {
        if isFinderPresented {
            dismissFinder()
            return true
        }
        guard activeDocument != nil else { return false }
        closeActiveDocument()
        return true
    }

    func closeActiveDocument() {
        guard let activeDocument else { return }
        requestClose(activeDocument)
    }

    func closeOtherDocuments() {
        guard let document = activeDocument else { return }
        closeOtherDocuments(than: document)
    }

    func closeOtherDocuments(than document: OpenDocument) {
        close(others: otherClosableDocuments(than: document))
    }

    func closeDocuments(toRightOf document: OpenDocument) {
        close(others: closableDocuments(toRightOf: document))
    }

    func closeAllDocuments() {
        close(others: unpinnedDocuments)
    }

    func navigationDidChangeActiveDocument() {
        guard !isNavigating else { return }
        captureEditorState()
        guard let activeDocumentID else {
            navigation.clear()
            return
        }
        recordVisit(for: activeDocumentID)
    }

    private func close(others: [OpenDocument]) {
        guard !others.isEmpty else { return }
        guard let dirty = others.first(where: \.isDirty) else {
            for document in others {
                closeImmediately(document)
            }
            return
        }
        pendingClose = dirty
        pendingCloseOthers = others
    }

    func closeImmediately(_ document: OpenDocument) {
        if documents.contains(where: { $0.url == document.url }) {
            closedDocumentIDs.append(document.url)
            if closedDocumentIDs.count > 20 {
                closedDocumentIDs.removeFirst(closedDocumentIDs.count - 20)
            }
        }
        documents.removeAll { $0.url == document.url }
        if references.searchedDocumentURL?.standardizedFileURL == document.url.standardizedFileURL {
            references.clear()
        }
        if pinnedDocumentIDs.remove(document.url) != nil {
            persistPins()
        }
        if activeDocumentID == document.url {
            activeDocumentID = documents.last?.url
        }
        if pendingClose?.url == document.url {
            pendingClose = nil
        }
    }

    func discardAndClose(_ document: OpenDocument) {
        closeImmediately(document)
        continueClosingOthers(after: document)
    }

    func cancelClosing() {
        pendingClose = nil
        pendingCloseOthers = nil
    }

    func continueClosingOthers(after document: OpenDocument) {
        guard let remaining = pendingCloseOthers, !remaining.isEmpty else {
            pendingCloseOthers = nil
            return
        }
        let rest = remaining.filter { $0.url != document.url }
        if rest.isEmpty {
            pendingCloseOthers = nil
            pendingClose = nil
            return
        }
        if let next = rest.first(where: \.isDirty) {
            pendingCloseOthers = rest
            pendingClose = next
        } else {
            for other in rest {
                closeImmediately(other)
            }
            pendingCloseOthers = nil
            pendingClose = nil
        }
    }

    func saveAndClose(_ document: OpenDocument) {
        do {
            try document.save()
        } catch {
            status = statusLine(from: error.localizedDescription)
            cancelClosing()
            return
        }
        closeImmediately(document)
        continueClosingOthers(after: document)
    }

    @discardableResult
    func saveActiveDocument() -> Bool {
        guard let activeDocument else { return false }
        do {
            try activeDocument.save()
            languageServer.didSave(document: activeDocument)
            blameRequest += 1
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
                languageServer.didSave(document: document)
                blameRequest += 1
            } catch {
                status = statusLine(from: error.localizedDescription)
                return false
            }
        }
        return true
    }

    func startBuild(isAutoBuild: Bool = false) {
        hasStartedOperation = true
        guard !isPackageActionRunning else {
            status = "Package operation in progress"
            return
        }
        guard !isBuilding, !isTesting, !isCleaning, buildTask == nil, cleanTask == nil else {
            if isTesting || testTask != nil {
                status = "Already testing"
            } else if isCleaning || cleanTask != nil {
                status = "Already cleaning"
            } else {
                status = "Already building"
            }
            return
        }
        stopRequested = false
        operationStart = .now
        buildTask = Task { [weak self] in
            guard let self else { return }
            let built = await self.performBuild(isAutoBuild: isAutoBuild)
            self.buildTask = nil
            guard built, self.isRunQueued else {
                if !built { self.isRunQueued = false }
                return
            }
            self.isRunQueued = false
            await self.performLaunch()
        }
    }

    func startRun() {
        hasStartedOperation = true
        guard !isPackageActionRunning else {
            status = "Package operation in progress"
            return
        }
        stopExternalRunsForCurrentProject()
        if isBuilding || buildTask != nil {
            isRunQueued = true
            return
        }
        if isRunning || isTesting || isCleaning || runTask != nil {
            stop()
        }
        stopRequested = false
        operationStart = .now
        runTask = Task { [weak self] in
            guard let self else { return }
            await self.performRun()
            self.runTask = nil
        }
    }

    func startRunWithoutBuilding() {
        hasStartedOperation = true
        stopExternalRunsForCurrentProject()
        if isRunning || runTask != nil {
            stop()
        }
        guard !isBuilding, !isTesting, !isCleaning, runTask == nil else {
            if isTesting || testTask != nil {
                status = "Already testing"
            } else if isCleaning || cleanTask != nil {
                status = "Already cleaning"
            } else if isBuilding || buildTask != nil {
                status = "Already building"
            }
            return
        }
        stopRequested = false
        operationStart = .now
        runTask = Task { [weak self] in
            guard let self else { return }
            await self.performLaunch()
            self.runTask = nil
        }
    }

    func startTest() {
        hasStartedOperation = true
        guard !isPackageActionRunning else {
            status = "Package operation in progress"
            return
        }
        guard !isBuilding, !isTesting, !isCleaning,
              buildTask == nil, testTask == nil, cleanTask == nil else {
            if isBuilding || buildTask != nil {
                status = "Already building"
            } else if isCleaning || cleanTask != nil {
                status = "Already cleaning"
            } else {
                status = "Already testing"
            }
            return
        }
        stopRequested = false
        operationStart = .now
        testTask = Task { [weak self] in
            guard let self else { return }
            await self.performTest()
            self.testTask = nil
        }
    }

    func showTerminal() {
        isConsoleVisible = true
        bottomTab = .terminal
        terminalSession.requestFocus()
    }

    func showConsole() {
        isConsoleVisible = true
        bottomTab = .console
    }

    func clearConsole() {
        logLines.removeAll()
    }

    func select(sidebar tab: SidebarTab) {
        sidebarTab = tab
        isNavigatorVisible = true
    }

    func toggleInspector() {
        isInspectorVisible.toggle()
        if isInspectorVisible, inspectorTab == .references, references.phase == .idle {
            findReferencesAtCaretIfAvailable()
        }
    }

    func toggleNavigator() {
        if NSApp.sendAction(#selector(NSSplitViewController.toggleSidebar(_:)), to: nil, from: nil) {
            return
        }
        isNavigatorVisible.toggle()
    }

    func toggleConsole() {
        isConsoleVisible.toggle()
    }

    func cycleTab(forward: Bool) {
        guard documents.count > 1 else { return }
        let index = documents.firstIndex { $0.url == activeDocumentID } ?? 0
        let next = forward
            ? (index + 1) % documents.count
            : (index - 1 + documents.count) % documents.count
        activeDocumentID = documents[next].url
    }

    func selectTab(at index: Int) {
        guard documents.indices.contains(index) else { return }
        activeDocumentID = documents[index].url
    }

    func moveDocument(from source: Int, to destination: Int) {
        guard documents.indices.contains(source),
              documents.indices.contains(destination),
              source != destination else { return }
        let document = documents.remove(at: source)
        documents.insert(document, at: destination)
    }

    func moveDocument(_ document: OpenDocument, toEnd: Bool) {
        guard let source = documents.firstIndex(where: { $0.url == document.url }) else { return }
        moveDocument(from: source, to: toEnd ? documents.count - 1 : 0)
    }

    func requestGoToLine() {
        guard activeDocument != nil else { return }
        goToLineRequest += 1
    }

    func requestToggleComment() {
        guard activeDocument != nil else { return }
        toggleCommentRequest += 1
    }

    func requestQuickHelp() {
        guard activeDocument != nil else { return }
        inspectorTab = .file
        isInspectorVisible = true
        quickHelpRequest += 1
    }


    func chooseDocumentItem(_ item: SymbolOutline.Item) {
        guard !item.isMark,
              let range = item.selectionRange,
              let document = activeDocument else { return }
        let text = document.text as NSString
        guard let start = EditorDiagnostics.offset(
            line: range.start.line + 1,
            column: range.start.character + 1,
            in: text
        ),
        let end = EditorDiagnostics.offset(
            line: range.end.line + 1,
            column: range.end.character + 1,
            in: text
        ) else { return }
        let selection = NSRange(location: min(start, end), length: abs(end - start))
        if !editorProbe.select(selection, in: document.url) {
            document.pendingRestore = OpenDocument.PendingRestore(
                token: UUID(),
                selection: selection,
                scroll: nil
            )
        }
    }

    func requestJumpToDefinition() {
        guard activeDocument?.isReadable == true else { return }
        jumpToDefinitionRequest += 1
    }

    func showIssueDetail() {
        guard activeDocument?.isReadable == true else { return }
        showIssueDetailRequest += 1
    }

    func toggleAuthors() {
        showAuthors.toggle()
    }

    func showCommit(_ id: String) {
        guard let repo = repoRoot else { return }
        Task { [weak self] in
            guard let commit = await GitService().commit(repo: repo, id: id) else { return }
            guard let self else { return }
            self.sidebarTab = .history
            self.isNavigatorVisible = true
            self.historySelection = .commit(commit)
        }
    }

    func createRepository() async -> String? {
        guard repoRoot == nil else { return nil }
        let service = GitService()
        do {
            try await service.initializeRepository(at: rootURL)
        } catch {
            return gitErrorFirstLine(error)
        }
        let repositoryRoot = await service.repositoryRoot(containing: rootURL) ?? rootURL
        var failure: String?
        do {
            let changes = try await service.status(repo: repositoryRoot)
            if !changes.isEmpty {
                try await service.commit(repo: repositoryRoot, message: "Initial Commit")
            }
        } catch {
            let text = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            let detail = text.split(separator: "\n").map(String.init)
                .first { !$0.hasPrefix("git exited with code") } ?? text
            failure = "Repository created, but the initial commit failed: \(detail)"
        }
        repoRoot = repositoryRoot
        return failure
    }

    func requestFindReferences() {
        guard activeDocument?.isReadable == true else { return }
        inspectorTab = .references
        isInspectorVisible = true
        findReferencesRequest += 1
    }

    func findReferencesAtCaretIfAvailable() {
        guard let document = activeDocument, document.isReadable else { return }
        guard let snapshot = editorProbe.snapshot(),
              snapshot.url == document.url,
              let offset = snapshot.selection?.location,
              offset != NSNotFound else { return }
        let symbol = DefinitionController.word(in: document.text, at: offset)
        guard !symbol.isEmpty else { return }
        let position = PositionMap.position(of: offset, starts: PositionMap.lineStarts(in: document.text))
        findReferences(document: document, position: position, symbol: symbol)
    }

    func findReferences(document: OpenDocument, position: Position, symbol: String) {
        references.search(
            documentURL: document.url,
            position: position,
            symbol: symbol,
            texts: openDocumentTexts()
        )
    }

    func openDocumentTexts() -> [URL: String] {
        var texts: [URL: String] = [:]
        for document in documents where document.isReadable {
            texts[document.url.standardizedFileURL] = document.text
        }
        return texts
    }

    func documentTextDidChange(_ document: OpenDocument) {
        let url = document.url
        references.documentDidChange(url: url) { [weak self] in
            self?.openDocumentTexts() ?? [:]
        }
        scheduleAutoBuild()
        scheduleAutoSliceIfNeeded(for: document)
    }

    func requestFontStep(_ step: FontStep) {
        fontStepRequest += 1
        lastFontStep = step
    }

    func startClean() {
        hasStartedOperation = true
        guard !isPackageActionRunning else {
            status = "Package operation in progress"
            return
        }
        guard !isBuilding, !isTesting, !isCleaning, buildTask == nil, cleanTask == nil else { return }
        stopRequested = false
        operationStart = .now
        cleanTask = Task { [weak self] in
            guard let self else { return }
            await self.performClean()
            self.cleanTask = nil
        }
    }

    func terminateTerminal() {
        terminalSession.terminate()
    }

    func stopOwnWork() {
        stopRequested = true
        isRunQueued = false
        buildTask?.cancel()
        testTask?.cancel()
        cleanTask?.cancel()
        runTask?.cancel()
        launchTask?.cancel()
        logTask?.cancel()
        buildTask = nil
        testTask = nil
        cleanTask = nil
        runTask = nil
        launchTask = nil
        logTask = nil
        buildHandle?.cancel(gracePeriod: StopGracePeriod.interval)
        testHandle?.cancel(gracePeriod: StopGracePeriod.interval)
        packageActionHandle?.cancel(gracePeriod: StopGracePeriod.interval)
        packageActionTask?.cancel()
        packageActionTask = nil
        packageActionHandle = nil
        cleanHandle?.cancel(gracePeriod: StopGracePeriod.interval)
        if runningDestination?.kind == .macOS {
            launchHandle?.terminateTree()
        } else {
            launchHandle?.cancel(gracePeriod: StopGracePeriod.interval)
        }
        logHandle?.cancel(gracePeriod: StopGracePeriod.interval)
        buildHandle = nil
        testHandle = nil
        cleanHandle = nil
        launchHandle = nil
        logHandle = nil
        isBuilding = false
        isTesting = false
        isCleaning = false
        isRunning = false
        if let destination = runningDestination, let bundleID = runningBundleID {
            switch destination.kind {
            case .simulator:
                spawnTerminate(ProcessCommand("simctl", ["terminate", destination.id, bundleID]))
            case .device:
                if let pid = runningDevicePID {
                    spawnTerminate(ProcessCommand("devicectl", [
                        "device", "process", "terminate",
                        "--device", destination.id, "--pid", String(pid), "--kill"
                    ]))
                }
            case .macOS:
                break
            }
        }
        runningDevicePID = nil
        runningBundleID = nil
        runningDestination = nil
        runningScheme = nil
        if let runningEntryID {
            RunningAppsStore.shared.remove(id: runningEntryID)
        }
        runningEntryID = nil
        let started = operationStart
        operationStart = nil
        status = Self.finishedStatus(
            selectedScheme.map { "Stopped \($0)" } ?? "Stopped",
            started: started
        )
        activityState = .stopped
    }

    func stop() {
        stopOwnWork()
        let entries = matchingRunningApps
        for entry in entries {
            RunningAppsStore.shared.stop(entry)
        }
    }

    private func stopExternalRunsForCurrentProject() {
        guard !isRunning else { return }
        let entries = matchingRunningApps
        for entry in entries {
            RunningAppsStore.shared.stop(entry)
        }
    }

    func stopIfActive() {
        authoritativeTask?.cancel()
        authoritativeTask = nil
        iconSeedTask?.cancel()
        iconSeedTask = nil
        guard isBuilding || isTesting || isRunning || isCleaning
                || buildHandle != nil || testHandle != nil || launchHandle != nil
                || logHandle != nil || cleanHandle != nil
        else { return }
        stopOwnWork()
    }

    private func performBuild(isAutoBuild: Bool = false) async -> Bool {
        guard let container, let scheme = selectedScheme, let destination = selectedDestination else {
            hasDiagnosticsVerdict = true
            return false
        }
        guard saveAllDocuments() else { return false }
        filesChangedSinceBuild = false
        let started = ContinuousClock.now

        isBuilding = true
        activityState = .building
        packageRecoverySuggestion = nil
        languageServer.resumeDiagnostics()
        buildTasksCompleted = 0
        buildTasksPlanned = plannedTaskCount(scheme: scheme, destination: destination)
        status = "Preparing \(scheme)…"
        await beginPackageProgress()
        defer {
            isBuilding = false
            buildHandle = nil
            operationStart = nil
            settlePackageProgress()
            refreshPackageDependencies()
            if filesChangedSinceBuild {
                scheduleAutoBuild()
            }
        }

        let resultBundle = BuildPaths.makeResultBundle()
        let keyFile = buildKeyFile()
        defer { keyFile?.remove() }
        let (stream, handle) = BuildService(buildKey: keyFile.map {
            BuildKey(url: $0.url, keyID: $0.keyID, issuerID: $0.issuerID)
        }).build(
            container: container,
            scheme: scheme,
            destination: destination,
            resultBundle: resultBundle
        )
        buildHandle = handle

        let parser = BuildOutputParser()
        var tail: [String] = []
        var exitStatus = Int32(-1)

        for await event in stream {
            if Task.isCancelled { break }
            switch event {
            case .lines(let batch):
                for line in batch {
                    tail.append(line)
                    if tail.count > 40 {
                        tail.removeFirst(tail.count - 40)
                    }
                    parser.consume(line)
                }
                await trackPackageLines(batch)
                let reported = reportable(parser.issues)
                let merged = IssueMerger.deduplicated(buildDiagnostics + reported)
                if merged != buildDiagnostics {
                    buildDiagnostics = merged
                }
                buildTasksCompleted = parser.completedTaskCount
                if let planned = buildTasksPlanned, buildTasksCompleted > planned {
                    buildTasksPlanned = nil
                }
                if let phase = parser.currentPhase {
                    setProgressStatus(phase)
                }
            case .exit(let code):
                exitStatus = code
            }
        }

        if stopRequested || Task.isCancelled { return false }

        if let bundleIssues = await BuildService().buildIssues(resultBundle: resultBundle) {
            buildDiagnostics = reportable(IssueMerger.merge(live: parser.issues, bundle: bundleIssues))
        } else {
            buildDiagnostics = reportable(parser.issues)
        }
        BuildPaths.removeOldResultBundles(keeping: resultBundle)

        if errorCount > 0 {
            packageRecoverySuggestion = PackageIssueAdvisor.suggest(diagnostics: buildDiagnostics, outputLines: tail)
            status = Self.finishedStatus("Build Failed", started: started)
            activityState = .failed
            hasDiagnosticsVerdict = true
            if !isAutoBuild {
                revealIssues()
            }
            return false
        }
        if exitStatus != 0 {
            packageRecoverySuggestion = PackageIssueAdvisor.suggest(diagnostics: buildDiagnostics, outputLines: tail)
            let failureDescription = xcodebuildError(in: tail) ?? statusLine(
                from: ProcessError.nonZeroExit(code: exitStatus, lastLines: tail).localizedDescription
            )
            status = "Build Failed · \(failureDescription)"
            activityState = .failed
            hasDiagnosticsVerdict = true
            if !isAutoBuild {
                revealIssues()
            }
            return false
        }
        packageRecoverySuggestion = nil
        storePlannedTaskCount(buildTasksCompleted, scheme: scheme, destination: destination)
        refreshAppIcons(force: true)
        languageServer.refreshWorkspace()
        status = Self.finishedStatus("Build Succeeded", started: started)
        activityState = .succeeded
        hasDiagnosticsVerdict = true
        return true
    }

    private func performClean() async {
        guard let container, let scheme = selectedScheme, let destination = selectedDestination else {
            return
        }

        isCleaning = true
        activityState = .cleaning
        buildDiagnostics = []
        languageServer.pauseDiagnostics()
        hasDiagnosticsVerdict = true
        let started = ContinuousClock.now
        status = "Cleaning \(scheme)…"
        defer {
            isCleaning = false
            cleanHandle = nil
            operationStart = nil
        }

        let (stream, handle) = BuildService().clean(
            container: container,
            scheme: scheme,
            destination: destination
        )
        cleanHandle = handle

        let parser = BuildOutputParser()
        var tail: [String] = []
        var exitStatus = Int32(-1)

        for await event in stream {
            if Task.isCancelled { break }
            switch event {
            case .lines(let batch):
                for line in batch {
                    tail.append(line)
                    if tail.count > 40 {
                        tail.removeFirst(tail.count - 40)
                    }
                    parser.consume(line)
                }
                if let phase = parser.currentPhase {
                    setProgressStatus(phase)
                }
            case .exit(let code):
                exitStatus = code
            }
        }

        if stopRequested || Task.isCancelled { return }
        if exitStatus != 0 {
            let failureDescription = statusLine(
                from: ProcessError.nonZeroExit(code: exitStatus, lastLines: tail).localizedDescription
            )
            status = failureDescription
            activityState = .failed
            return
        }
        status = Self.finishedStatus("Clean Succeeded", started: started)
        activityState = .succeeded
    }

    private func performRun() async {
        guard await performBuild() else {
            isRunQueued = false
            return
        }
        isRunQueued = false
        guard !stopRequested, !Task.isCancelled else { return }
        await performLaunch()
    }

    private func performLaunch() async {
        guard let container, let scheme = selectedScheme, let destination = selectedDestination else { return }

        do {
            let product = try await BuildService().appProduct(
                container: container,
                scheme: scheme,
                destination: destination
            )
            guard !stopRequested, !Task.isCancelled else { return }
            guard FileManager.default.fileExists(atPath: product.appURL.path) else {
                status = "No build found. Build the scheme first."
                activityState = .idle
                return
            }
            status = "Running \(scheme) on \(destination.name)"
            isRunning = true
            activityState = .running
            runningBundleID = product.bundleIdentifier
            runningDestination = destination
            runningScheme = scheme
            let entryID = RunningAppsStore.shared.register(
                projectKey: projectRunKey,
                projectName: self.container?.name ?? rootURL.lastPathComponent,
                scheme: scheme,
                destination: destination,
                bundleID: product.bundleIdentifier,
                owner: self
            )
            runningEntryID = entryID

            let launchOptions = SchemeFileService.launchOptions(
                for: scheme,
                kinds: schemeKinds,
                in: container
            )

            if destination.kind == .macOS {
                let (launch, launchProcess) = RunService().launchMac(
                    app: product.appURL,
                    executableName: product.executableName,
                    arguments: launchOptions.arguments,
                    environment: launchOptions.environmentVariables,
                    workingDirectory: launchOptions.workingDirectory
                )
                launchHandle = launchProcess
                RunningAppsStore.shared.updatePID(launchProcess.processIdentifier, for: entryID)
                status = "Running on \(destination.name)"
                launchTask = Task { [weak self] in
                    let pid = launchProcess.processIdentifier
                    await RunService.activate(processIdentifier: pid)
                    await self?.consume(launch, endsRun: true)
                }
            } else if destination.kind == .simulator {
                try await RunService().bootIfNeeded(udid: destination.id)
                await RunService().openDeviceHub()
                try await RunService().install(app: product.appURL, udid: destination.id)
                guard !stopRequested, !Task.isCancelled else { return }

                let (launch, launchProcess) = RunService().launch(
                    bundleID: product.bundleIdentifier,
                    udid: destination.id,
                    arguments: launchOptions.arguments,
                    environment: launchOptions.environmentVariables
                )
                let (logs, logProcess) = RunService().logStream(
                    udid: destination.id,
                    executableName: product.executableName,
                    appName: product.appURL.lastPathComponent
                )
                launchHandle = launchProcess
                logHandle = logProcess
                launchTask = Task { [weak self] in
                    await self?.consume(launch, endsRun: true)
                }
                logTask = Task { [weak self] in
                    await self?.consume(logs, endsRun: false)
                }
            } else {
                try await RunService().install(app: product.appURL, deviceID: destination.id)
                guard !stopRequested, !Task.isCancelled else { return }
                let (launch, launchProcess) = RunService().launch(
                    bundleID: product.bundleIdentifier,
                    deviceID: destination.id,
                    arguments: launchOptions.arguments,
                    environment: launchOptions.environmentVariables
                )
                launchHandle = launchProcess
                launchTask = Task { [weak self] in
                    guard let self else { return }
                    await self.consume(launch, endsRun: false) { line in
                        guard self.runningDevicePID == nil, let pid = Self.devicePID(from: line) else { return }
                        self.runningDevicePID = pid
                        RunningAppsStore.shared.updatePID(pid, for: entryID)
                    }
                }
            }
        } catch {
            guard !Task.isCancelled else { return }
            if let runningEntryID {
                RunningAppsStore.shared.remove(id: runningEntryID)
            }
            runningEntryID = nil
            runningDevicePID = nil
            runningBundleID = nil
            runningDestination = nil
            runningScheme = nil
            status = statusLine(from: error.localizedDescription)
            isRunning = false
            activityState = .idle
        }
    }

    private func performTest() async {
        guard let container, let scheme = selectedScheme, let destination = selectedDestination else {
            return
        }
        guard saveAllDocuments() else { return }

        isTesting = true
        activityState = .testing
        let started = ContinuousClock.now
        status = "Testing \(scheme)…"
        await beginPackageProgress()
        defer {
            isTesting = false
            testHandle = nil
            operationStart = nil
            settlePackageProgress()
        }

        let resultBundle = BuildPaths.makeResultBundle()
        let (stream, handle) = BuildService().test(
            container: container,
            scheme: scheme,
            destination: destination,
            resultBundle: resultBundle
        )
        testHandle = handle

        let parser = BuildOutputParser()
        var tail: [String] = []
        var exitStatus = Int32(-1)

        for await event in stream {
            if Task.isCancelled { break }
            switch event {
            case .lines(let batch):
                for line in batch {
                    tail.append(line)
                    if tail.count > 40 {
                        tail.removeFirst(tail.count - 40)
                    }
                    parser.consume(line)
                }
                await trackPackageLines(batch)
                let reported = reportable(parser.issues)
                let merged = IssueMerger.deduplicated(buildDiagnostics + reported)
                if merged != buildDiagnostics {
                    buildDiagnostics = merged
                }
                if let phase = parser.currentPhase {
                    setProgressStatus(phase)
                }
            case .exit(let code):
                exitStatus = code
            }
        }

        if stopRequested || Task.isCancelled { return }

        if let bundleIssues = await BuildService().buildIssues(resultBundle: resultBundle) {
            buildDiagnostics = reportable(IssueMerger.merge(live: parser.issues, bundle: bundleIssues))
        } else {
            buildDiagnostics = reportable(parser.issues)
        }
        let summary = await BuildService().testSummary(resultBundle: resultBundle)
        let testIssues = summary?.convertToPlain(avoiding: buildDiagnostics) ?? []
        buildDiagnostics = reportable(buildDiagnostics + testIssues)
        BuildPaths.removeOldResultBundles(keeping: resultBundle)

        if exitStatus == 0 {
            status = Self.finishedStatus("Tests Succeeded", started: started)
            activityState = .succeeded
            hasDiagnosticsVerdict = true
            return
        }
        if let failures = summary?.failedTests, failures > 0 {
            let base = failures == 1 ? "Tests Failed (1)" : "Tests Failed (\(failures))"
            status = Self.finishedStatus(base, started: started)
            activityState = .failed
            hasDiagnosticsVerdict = true
            return
        }
        let failureDescription = xcodebuildError(in: tail) ?? statusLine(
            from: ProcessError.nonZeroExit(code: exitStatus, lastLines: tail).localizedDescription
        )
        status = failureDescription
        activityState = .failed
        hasDiagnosticsVerdict = true
    }

    private func xcodebuildError(in lines: [String]) -> String? {
        lines.last { $0.hasPrefix("xcodebuild: error: ") }
            .map { String($0.dropFirst("xcodebuild: error: ".count)) }
    }

    private func spawnTerminate(_ command: ProcessCommand) {
        let (_, handle) = ProcessService().stream(command)
        terminationHandles.append(handle)
    }

    private static func devicePID(from line: String) -> Int32? {
        let pattern = "(?i)pid\\D*(\\d+)"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let range = Range(match.range(at: 1), in: line)
        else { return nil }
        return Int32(line[range])
    }

    private func consume(
        _ stream: AsyncStream<ProcessOutput>,
        endsRun: Bool,
        onLine: ((String) -> Void)? = nil
    ) async {
        for await event in stream {
            guard !stopRequested, !Task.isCancelled else { break }
            guard case .lines(let lines) = event else { continue }
            appendLogs(lines.map { LogLine(text: $0, source: .app) })
            if let onLine {
                lines.forEach(onLine)
            }
        }
        guard !stopRequested, !Task.isCancelled else { return }
        if endsRun {
            isRunning = false
            if let runningEntryID {
                RunningAppsStore.shared.remove(id: runningEntryID)
            }
            runningEntryID = nil
            if let runningScheme, let runningDestination {
                status = "Finished running \(runningScheme) on \(runningDestination.name)"
            } else {
                status = "Stopped"
            }
            activityState = .stopped
            runningScheme = nil
            runningDestination = nil
            runningBundleID = nil
            launchHandle = nil
            logTask?.cancel()
            logTask = nil
            logHandle?.cancel(gracePeriod: StopGracePeriod.interval)
            logHandle = nil
        }
    }

    private func setProgressStatus(_ value: String) {
        status = value
    }

    private static func finishedStatus(_ base: String, started: ContinuousClock.Instant?) -> String {
        guard let started else { return base }
        let elapsed = started.duration(to: .now)
        let duration: String
        if elapsed >= .seconds(60) {
            let formatted = elapsed.formatted(.units(allowed: [.minutes, .seconds], width: .narrow))
            if let space = formatted.firstIndex(of: " "), formatted[formatted.index(after: space)] != "0" {
                var padded = formatted
                padded.insert("0", at: formatted.index(after: space))
                duration = padded
            } else {
                duration = formatted
            }
        } else {
            duration = elapsed.formatted(
                .units(allowed: [.seconds], width: .narrow, fractionalPart: .show(length: 1))
            )
        }
        return "\(base) in \(duration)"
    }

    private func plannedTaskCount(scheme: String, destination: Destination) -> Int? {
        let stored = UserDefaults.standard.integer(forKey: taskCountDefaultsKey(scheme: scheme, destination: destination))
        return stored > 0 ? stored : nil
    }

    private func storePlannedTaskCount(_ count: Int, scheme: String, destination: Destination) {
        guard count > 0 else { return }
        let key = taskCountDefaultsKey(scheme: scheme, destination: destination)
        guard count > UserDefaults.standard.integer(forKey: key) else { return }
        UserDefaults.standard.set(count, forKey: key)
    }

    private func taskCountDefaultsKey(scheme: String, destination: Destination) -> String {
        "Quill.buildTasks.\(rootURL.standardizedFileURL.path)|\(scheme)|\(destination.id)"
    }

    func revealIssues() {
        select(sidebar: .issues)
    }

    private func buildKeyFile() -> BuildKeyFile? {
        let store = AppStoreConnectKeyStore.shared
        guard let key = store.defaultKey, let pem = store.secret(for: key) else { return nil }
        return try? BuildKeyFile.create(keyID: key.keyID, issuerID: key.issuerID, pem: pem)
    }

    private func logReadyIfNeeded() {
        guard !didLogReady, let scheme = selectedScheme, let destination = selectedDestination else { return }
        if schemeKinds[scheme]?.isApp == true, schemeAppIcons[scheme] == nil { return }
        didLogReady = true
        logLoad("ready \(scheme) destination \(destination.name) icon \(schemeAppIcons[scheme] != nil)")
    }

    private func logLoad(_ event: String) {
        guard let started = loadStarted else { return }
        let ms = Self.milliseconds(started.duration(to: .now))
        loadLogger.log("\(event, privacy: .public) \(ms, privacy: .public)ms")
    }

    private static func milliseconds(_ duration: Duration) -> Int {
        let parts = duration.components
        return Int(parts.seconds) * 1000 + Int(parts.attoseconds / 1_000_000_000_000_000)
    }

    private func reportable(_ issues: [Diagnostic]) -> [Diagnostic] {
        issues.filter(\.isReportable)
    }

    private func appendLog(_ line: LogLine) {
        appendLogs([line])
    }

    private func appendLogs(_ newLines: [LogLine]) {
        guard newLines.isEmpty == false else { return }
        logLines.append(contentsOf: newLines)
        if logLines.count > 20_000 {
            logLines.removeFirst(logLines.count - 20_000)
        }
    }

    private func applySchemes(_ schemes: [String], hidden: Set<String>, failure: String?) {
        if let failure {
            status = failure
        }
        guard !schemes.isEmpty else { return }
        hiddenSchemes = hidden
        var visible = schemes
        if let current = selectedScheme, hidden.contains(current), !visible.contains(current) {
            visible.append(current)
        }
        self.schemes = visible
        if let current = selectedScheme, visible.contains(current) {
            persistCache()
            return
        }
        let disk = container.map { SchemeFileService.diskSchemeFiles(for: $0).map(\.name) } ?? []
        let projectName = container?.url.deletingPathExtension().lastPathComponent
        selectedScheme = preferredScheme(in: visible, diskSchemes: disk, projectName: projectName)
        persistCache()
    }

    private func reloadDestinations() async {
        defer { isLoadingDestinations = false }
        guard let container, let scheme = selectedScheme else {
            destinations = []
            selectedDestination = nil
            return
        }
        let list = await DestinationService().destinations(for: container, scheme: scheme)
        guard !Task.isCancelled else { return }
        destinations = list
        if let current = selectedDestination, let match = list.first(where: { $0.id == current.id }) {
            selectedDestination = match
        } else {
            selectedDestination = preferredDestination(in: list)
        }
        languageServer.updateContext(scheme: selectedScheme, destination: selectedDestination)
        persistCache()
        refreshAppIcons()
        logReadyIfNeeded()
    }

    func refreshAppIcons(force: Bool = false) {
        appIconTask?.cancel()
        let appSchemes = iconSchemes.filter { schemeKinds[$0]?.isApp == true }
        guard let container, !appSchemes.isEmpty else {
            appIconTask = nil
            return
        }
        if !force {
            appIconTask = nil
            seedIcon(container)
            return
        }
        let pending = appSchemes.filter { force || schemeAppIcons[$0] == nil }
        guard !pending.isEmpty else {
            appIconTask = nil
            return
        }
        guard let destination = selectedDestination else {
            seedIcon(container)
            appIconTask = nil
            return
        }
        appIconTask = Task { [weak self] in
            await withTaskGroup(of: (String, NSImage?).self) { group in
                for scheme in pending {
                    group.addTask {
                        let result = await Task.detached(priority: .utility) {
                            await SchemeAppIconService.icon(
                                container: container,
                                scheme: scheme,
                                destination: destination,
                                refresh: force
                            )
                        }.value
                        return (scheme, result.image)
                    }
                }
                for await (scheme, image) in group {
                    guard !Task.isCancelled, let self, let image else { continue }
                    if self.schemeAppIcons[scheme] !== image {
                        self.schemeAppIcons[scheme] = image
                        var cache = self.projectCache ?? ProjectCache()
                        if let name = ProjectCacheService.writeIcon(image, scheme: scheme, for: container) {
                            cache.iconFiles[scheme] = name
                        }
                        self.projectCache = cache
                        self.persistCache()
                        self.logLoad("app icon \(scheme)")
                        self.logReadyIfNeeded()
                    }
                }
            }
        }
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

    var pinsDefaultsKey: String {
        "Quill.pins.\(rootURL.standardizedFileURL.path)"
    }

    func restorePins(defaults: UserDefaults = .standard) {
        let stored = defaults.stringArray(forKey: pinsDefaultsKey) ?? []
        for path in stored {
            let url = URL(fileURLWithPath: path).standardizedFileURL
            guard FileManager.default.fileExists(atPath: url.path),
                  !documents.contains(where: { $0.url == url }) else { continue }
            pinnedDocumentIDs.insert(url)
            documents.append(OpenDocument(url: url))
        }
    }

    func restoreOpenTabs(defaults: UserDefaults = .standard) {
        let storedActive = defaults.string(forKey: activeTabDefaultsKey)
            .map { URL(fileURLWithPath: $0).standardizedFileURL }
        let stored = defaults.stringArray(forKey: openTabsDefaultsKey) ?? []
        for path in stored {
            let url = URL(fileURLWithPath: path).standardizedFileURL
            guard isInsideRoot(url),
                  FileManager.default.fileExists(atPath: url.path),
                  !documents.contains(where: { $0.url == url }) else { continue }
            documents.append(OpenDocument(url: url))
        }
        guard activeDocumentID == nil else { return }
        let candidates = documents.filter(Self.isRestorable)
        let chosen = storedActive.flatMap { url in candidates.first { $0.url == url } } ?? candidates.last
        if let chosen {
            activeDocumentID = chosen.url
        }
    }

    func persistOpenTabs(defaults: UserDefaults = .standard) {
        defaults.set(documents.map(\.url.path), forKey: openTabsDefaultsKey)
        if let activeDocumentID {
            defaults.set(activeDocumentID.path, forKey: activeTabDefaultsKey)
        } else {
            defaults.removeObject(forKey: activeTabDefaultsKey)
        }
    }

    private var openTabsDefaultsKey: String {
        "Quill.openTabs.\(rootURL.standardizedFileURL.path)"
    }

    private var activeTabDefaultsKey: String {
        "Quill.activeTab.\(rootURL.standardizedFileURL.path)"
    }

    func persistPins(defaults: UserDefaults = .standard) {
        let paths = documents.map(\.url)
            .filter { pinnedDocumentIDs.contains($0) }
            .map(\.path)
        defaults.set(paths, forKey: pinsDefaultsKey)
    }

    private var schemeDefaultsKey: String {
        "Quill.scheme.\(container?.url.standardizedFileURL.path ?? projectURL.standardizedFileURL.path)"
    }

    private var destinationDefaultsKey: String {
        "Quill.destination.\(container?.url.standardizedFileURL.path ?? projectURL.standardizedFileURL.path)"
    }

    private var destinationDataDefaultsKey: String {
        "Quill.destinationData.\(container?.url.standardizedFileURL.path ?? projectURL.standardizedFileURL.path)"
    }

    private nonisolated static func loadSchemes(
        _ container: XcodeContainer
    ) async -> (schemes: [String], hidden: Set<String>, failure: String?) {
        do {
            let listed = try await SchemeService.schemes(for: container)
            let ordered = SchemeOrderService.apply(listed, for: container)
            return (ordered.schemes, ordered.hidden, nil)
        } catch {
            return ([], [], statusLine(from: error.localizedDescription))
        }
    }
}

private enum StopGracePeriod {
    static let interval: TimeInterval = 2
}

enum FontStep: Sendable {
    case bigger
    case smaller
    case reset
}

func statusLine(from text: String) -> String {
    let line = text.split(separator: "\n").first.map(String.init) ?? text
    return line.trimmingCharacters(in: .whitespaces)
}
