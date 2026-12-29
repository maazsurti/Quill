import SwiftUI
import AppKit

private enum WelcomeRunPhase {
    case preparing
    case launching
    case running
}

private struct WelcomeRunFailure {
    let summary: String
    let logText: String
}

struct WelcomeView: View {
    static let leftPaneWidth: CGFloat = 480
    static let rightPaneMinWidth: CGFloat = 340
    static let minimumWidth: CGFloat = leftPaneWidth + rightPaneMinWidth
    static let minimumHeight: CGFloat = 400

    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    private var chrome: ChromeText { ChromeText(fontSize: ChromeText.clamp(chromeFontSize)) }
    let onNewProject: () -> Void
    let onOpen: (URL) -> Void
    var snapshotSelectorHover = false

    @AppStorage(AppIconStyle.storageKey) private var iconStyle: AppIconStyle = .rose
    @Environment(\.colorScheme) private var colorScheme
    @State private var recents = RecentProjects.shared
    @State private var selection: URL?
    @State private var missingProjectMessage: String?
    @State private var runController: WorkspaceController?
    @State private var runURL: URL?
    @State private var runFailureByURL: [URL: WelcomeRunFailure] = [:]
    @State private var runTask: Task<Void, Never>?
    @State private var sawActiveRun = false
    @State private var succeededPolls = 0
    @State private var destinationRefresh = 0
    @FocusState private var isListFocused: Bool

    var body: some View {
        HStack(spacing: 0) {
            leftPane
            rightPane
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .accessibilityIdentifier("welcome.screen")
        .background(WindowSizer(
            size: NSSize(width: Self.minimumWidth, height: 460),
            minimumSize: NSSize(width: Self.minimumWidth, height: Self.minimumHeight),
            hidesTitleBar: true
        ))
        .onDisappear {
            runTask?.cancel()
            runTask = nil
            guard let controller = runController else { return }
            if RunningAppsStore.shared.entries.contains(where: { $0.owner === controller }) { return }
            controller.stopIfActive()
        }
    }

    private var leftPane: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 128, height: 128)
                .shadow(color: .black.opacity(0.24), radius: 16, y: 6)
                .background(glow)

            Text("Quill")
                .font(chrome.font(34, weight: .bold))
                .padding(.top, 10)

            Text(versionText)
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.top, 2)
                .padding(.bottom, 28)

            VStack(spacing: 8) {
                actionRow(
                    symbol: "plus.square",
                    title: "Create New Project…",
                    caption: "Start a new iOS app",
                    action: onNewProject,
                    identifier: "welcome.newProject"
                )
                actionRow(
                    symbol: "folder",
                    title: "Open Existing Project…",
                    caption: "Open an Xcode project or package",
                    action: openPanel,
                    identifier: "welcome.open"
                )
            }
        }
        .frame(minWidth: Self.leftPaneWidth, maxWidth: .infinity)
        .frame(maxHeight: .infinity)
        .background(leftBackground)
        .clipped()
    }

    private var rightPane: some View {
        Group {
            if recents.urls.isEmpty {
                VStack {
                    Spacer()
                    Text("No Recent Projects")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        if let missingProjectMessage {
                            Text(missingProjectMessage)
                                .font(.caption)
                                .foregroundStyle(.red)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 8)
                                .accessibilityIdentifier("welcome.openMissing")
                        }
                        ForEach(recents.urls, id: \.self) { url in
                            RecentProjectRow(
                                url: url,
                                isSelected: selection == url,
                                runPhase: runPhase(for: url),
                                playDisabled: runController != nil,
                                failure: runFailureByURL[url],
                                destinationRefresh: destinationRefresh,
                                onSelect: { select(url) },
                                onOpen: { open(url) },
                                onRemove: { remove(url) },
                                onPlay: { play(url) },
                                onStop: { stopRun() },
                                onClearError: { runFailureByURL[url] = nil },
                                snapshotSelectorHover: snapshotSelectorHover
                            )
                        }
                    }
                }
                .scrollIndicators(.automatic)
            }
        }
        .padding(.top, 16)
        .padding(.horizontal, 8)
        .padding(.bottom, 10)
        .frame(minWidth: Self.rightPaneMinWidth, maxWidth: .infinity)
        .frame(maxHeight: .infinity)
        .focusable()
        .focused($isListFocused)
        .focusEffectDisabled()
        .onMoveCommand { direction in
            switch direction {
            case .up: move(-1)
            case .down: move(1)
            default: break
            }
        }
        .onKeyPress(.return) {
            guard let selection else { return .ignored }
            open(selection)
            return .handled
        }
        .onAppear {
            destinationRefresh += 1
            if selection == nil { selection = recents.urls.first }
            isListFocused = true
        }
        .onChange(of: recents.urls) { _, urls in
            self.destinationRefresh += 1
            if let selection, !urls.contains(selection) {
                self.selection = urls.first
            }
        }
        .onChange(of: selection) { _, _ in
            missingProjectMessage = nil
        }
        .onChange(of: runController?.activityState) { _, _ in
            guard let controller = runController else { return }
            evaluateRun(controller: controller)
        }
    }

    private var leftBackground: Color {
        Color(nsColor: .windowBackgroundColor)
    }

    private var glow: some View {
        RadialGradient(
            colors: [iconStyle.tint.opacity(colorScheme == .dark ? 0.28 : 0.18), .clear],
            center: .center,
            startRadius: 0,
            endRadius: 260
        )
        .frame(width: 520, height: 520)
        .allowsHitTesting(false)
    }

    private var versionText: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        guard version.isEmpty == false else { return "Version unavailable" }
        if build.isEmpty {
            return "Version \(version)"
        }
        return "Version \(version) (\(build))"
    }

    private func actionRow(symbol: String, title: String, caption: String, action: @escaping () -> Void, identifier: String) -> some View {
        ActionRow(symbol: symbol, title: title, caption: caption, tint: iconStyle.tint, action: action, identifier: identifier)
    }

    private func openPanel() {
        guard let url = ProjectPanel.chooseProject() else { return }
        onOpen(url)
    }

    private func select(_ url: URL) {
        selection = url
        isListFocused = true
    }

    private func open(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else {
            missingProjectMessage = "That project can't be found."
            return
        }
        missingProjectMessage = nil
        if let controller = runController, runURL?.standardizedFileURL == url.standardizedFileURL {
            runController = nil
            runURL = nil
            runTask = nil
            sawActiveRun = false
            succeededPolls = 0
            ExternalOpener.shared.open(url, reusing: controller)
            return
        }
        onOpen(url)
    }

    private func remove(_ url: URL) {
        if runURL == url {
            stopRun()
        }
        runFailureByURL[url] = nil
        recents.remove(url)
    }

    private func play(_ url: URL) {
        guard runController == nil else { return }
        guard FileManager.default.fileExists(atPath: url.path) else {
            missingProjectMessage = "That project can't be found."
            return
        }
        select(url)
        runFailureByURL[url] = nil
        let controller = WorkspaceController(projectURL: url)
        runController = controller
        runURL = url
        sawActiveRun = false
        succeededPolls = 0
        runTask = Task { @MainActor in
            await runProject(url, controller: controller)
        }
    }

    private func stopRun() {
        guard let controller = runController else { return }
        controller.stop()
        if controller.isLoadingProject == false {
            finishRun(errorText: nil)
        }
    }

    private func runProject(_ url: URL, controller: WorkspaceController) async {
        await controller.load(recordRecent: false)
        guard !Task.isCancelled else { return }
        let isStillWelcomeOwned = runController === controller
        if controller.activityState == .stopped {
            if isStillWelcomeOwned { finishRun(errorText: nil) }
            return
        }
        if let loadError = controller.loadError {
            if isStillWelcomeOwned { finishRun(errorText: statusLine(from: loadError)) }
            return
        }
        guard controller.selectedScheme != nil, controller.selectedDestination != nil else {
            if isStillWelcomeOwned {
                finishRun(errorText: nil)
                open(url)
            }
            return
        }
        if controller.activityState == .failed {
            if isStillWelcomeOwned { finishRun(errorText: statusLine(from: controller.status)) }
            return
        }
        controller.startRun()
        if isStillWelcomeOwned {
            await pollRun(controller: controller)
        }
    }

    private func pollRun(controller: WorkspaceController) async {
        while !Task.isCancelled, runController === controller {
            evaluateRun(controller: controller)
            guard runController === controller else { return }
            try? await Task.sleep(for: .milliseconds(300))
        }
    }

    private func evaluateRun(controller: WorkspaceController) {
        guard runController === controller else { return }
        switch controller.activityState {
        case .building, .testing, .cleaning, .packageAction, .loadingPackages, .running:
            sawActiveRun = true
            succeededPolls = 0
        case .succeeded:
            sawActiveRun = true
            if controller.isRunning {
                succeededPolls = 0
            } else {
                succeededPolls += 1
                if succeededPolls >= 4 {
                    finishRun(errorText: nil)
                }
            }
        case .failed:
            finishRun(errorText: statusLine(from: controller.status))
        case .stopped:
            if controller.isLoadingProject == false {
                finishRun(errorText: nil)
            }
        case .idle, .loadingProject:
            if sawActiveRun, !controller.isBuilding, !controller.isRunning, !controller.isLoadingProject {
                finishRun(errorText: terminalIdleError(controller.status))
            }
        }
    }

    private func terminalIdleError(_ status: String) -> String? {
        let line = statusLine(from: status)
        guard !line.isEmpty else { return nil }
        if line.hasPrefix("Ready") || line.hasPrefix("Finished running") || line.hasPrefix("Stopped") || line.hasPrefix("Build Succeeded") {
            return nil
        }
        return line
    }

    private func finishRun(errorText: String?) {
        guard let controller = runController, let url = runURL else { return }
        if let errorText, !errorText.isEmpty {
            let rootError = controller.diagnostics
                .first(where: { $0.severity == .error && WorkspaceController.isRootIssue($0) })?
                .message
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let summary = (rootError?.isEmpty == false ? rootError : nil) ?? errorText
            let rawLog = controller.logLines.map(\.text).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            let logText = rawLog.isEmpty ? summary : rawLog
            runFailureByURL[url] = WelcomeRunFailure(summary: summary, logText: logText)
        }
        runController = nil
        runURL = nil
        sawActiveRun = false
        succeededPolls = 0
        destinationRefresh += 1
        controller.stopIfActive()
        controller.languageServer.shutdown()
        runTask?.cancel()
        runTask = nil
    }

    private func runPhase(for url: URL) -> WelcomeRunPhase? {
        guard runURL == url, let controller = runController else { return nil }
        if controller.activityState == .running || controller.isRunning {
            return controller.hasLaunchedProcess ? .running : .launching
        }
        switch controller.activityState {
        case .succeeded:
            return .launching
        default:
            return .preparing
        }
    }

    private func move(_ offset: Int) {
        let urls = recents.urls
        guard !urls.isEmpty else { return }
        guard let selection, let index = urls.firstIndex(of: selection) else {
            self.selection = urls.first
            return
        }
        let next = min(max(index + offset, 0), urls.count - 1)
        self.selection = urls[next]
    }
}

private struct ActionRow: View {
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    private var chrome: ChromeText { ChromeText(fontSize: ChromeText.clamp(chromeFontSize)) }
    let symbol: String
    let title: String
    let caption: String
    let tint: Color
    let action: () -> Void
    let identifier: String

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(.quaternary)
                    .frame(width: chrome.scaled(32), height: chrome.scaled(32))
                    .overlay {
                        Image(systemName: symbol)
                            .font(chrome.font(15, weight: .medium))
                            .foregroundStyle(tint)
                    }

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                    Text(caption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }
            .padding(8)
            .frame(width: 300, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .background(
                isHovering ? Color.primary.opacity(0.06) : Color.clear,
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onHover { isHovering = $0 }
        .accessibilityIdentifier(identifier)
    }
}

private struct RecentProjectRow: View {
    let url: URL
    let isSelected: Bool
    let runPhase: WelcomeRunPhase?
    let playDisabled: Bool
    let failure: WelcomeRunFailure?
    let destinationRefresh: Int
    let onSelect: () -> Void
    let onOpen: () -> Void
    let onRemove: () -> Void
    let onPlay: () -> Void
    let onStop: () -> Void
    let onClearError: () -> Void
    let snapshotSelectorHover: Bool

    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    private var chrome: ChromeText { ChromeText(fontSize: ChromeText.clamp(chromeFontSize)) }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false
    @State private var destinations: [Destination] = []
    @State private var destinationSelection: Destination?
    @State private var destinationContainer: XcodeContainer?
    @State private var isSelectorHovering = false
    @State private var rowWidth: CGFloat = 0
    @State private var isLogPopoverPresented = false

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .frame(width: 32, height: 32)
                .opacity(exists ? 1 : 0.5)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(url.lastPathComponent)
                        .font(.body)
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if !exists {
                        Text("Not found")
                            .font(.caption)
                            .foregroundStyle(isSelected ? Color.white.opacity(0.85) : Color.secondary)
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                .help(url.path)

                if let failure {
                    Text(failure.summary)
                        .font(.caption)
                        .foregroundStyle(isSelected ? Color.white : Color.red)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(failure.summary)
                } else {
                    Text(abbreviatedPath)
                        .font(.caption)
                        .foregroundStyle(isSelected ? Color.white.opacity(0.75) : Color.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer(minLength: 0)

            if exists {
                controls
                    .accessibilityElement(children: .contain)
            }
        }
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onChange(of: proxy.size.width, initial: true) { _, width in
                        rowWidth = width
                    }
            }
        }
        .padding(.vertical, 3)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(background)
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onTapGesture {
            onSelect()
        }
        .simultaneousGesture(
            TapGesture(count: 2)
                .onEnded {
                    onOpen()
                }
        )
        .onHover { hovering in
            isHovering = hovering
            if hovering == false {
                isSelectorHovering = false
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: selectorExpanded)
        .onAppear {
            loadDestination()
            if snapshotSelectorHover {
                isSelectorHovering = true
            }
        }
        .onChange(of: url) { _, _ in loadDestination() }
        .onChange(of: destinationRefresh) { _, _ in loadDestination() }
        .help(url.path)
        .accessibilityLabel(accessibilityLabelText)
        .accessibilityAddTraits(.isButton)
        .contextMenu {
            Button("Open", action: onOpen)
                .disabled(!exists)
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
            Divider()
            Button("Remove from Recents", action: onRemove)
        }
    }

    @ViewBuilder
    private var controls: some View {
        GlassEffectContainer(spacing: 4) {
            switch runPhase {
            case .preparing, .launching, .running:
                HStack(spacing: 6) {
                    destinationSelector
                    stopButton
                }
            case nil:
                HStack(spacing: 6) {
                    if let failure {
                        logButton(failure: failure)
                    }
                    destinationSelector
                    playButton
                }
            }
        }
        .layoutPriority(1)
    }

    private func logButton(failure: WelcomeRunFailure) -> some View {
        Button {
            isLogPopoverPresented.toggle()
        } label: {
            Image(systemName: "doc.text")
                .font(chrome.font(12, weight: .medium))
                .frame(width: chrome.scaled(28), height: chrome.scaled(28))
                .glassEffect(.regular.interactive(), in: .circle)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help("Show build log for \(url.lastPathComponent)")
        .accessibilityLabel("Show build log for \(url.lastPathComponent)")
        .accessibilityIdentifier("welcome.log.\(url.lastPathComponent)")
        .popover(isPresented: $isLogPopoverPresented, arrowEdge: .bottom) {
            WelcomeBuildLogPopover(
                projectName: url.lastPathComponent,
                failure: failure,
                onOpenProject: {
                    isLogPopoverPresented = false
                    onOpen()
                }
            )
        }
    }

    private var playButton: some View {
        Button(action: onPlay) {
            Image(systemName: "play.fill")
                .font(chrome.font(12, weight: .medium))
                .frame(width: chrome.scaled(28), height: chrome.scaled(28))
                .glassEffect(.regular.interactive(), in: .circle)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .opacity(playDisabled ? 0.45 : 1)
        .disabled(playDisabled)
        .help("Run \(url.lastPathComponent) in Simulator")
        .accessibilityLabel("Run \(url.lastPathComponent) in Simulator")
        .accessibilityIdentifier("welcome.run.\(url.lastPathComponent)")
    }

    private var stopButton: some View {
        Button(action: onStop) {
            Image(systemName: "square.fill")
                .font(chrome.font(10, weight: .medium))
                .frame(width: chrome.scaled(28), height: chrome.scaled(28))
                .glassEffect(.regular.interactive(), in: .circle)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help("Stop \(url.lastPathComponent) in Simulator")
        .accessibilityLabel("Stop \(url.lastPathComponent) in Simulator")
        .accessibilityIdentifier("welcome.stop.\(url.lastPathComponent)")
    }

    private var selectorDisabled: Bool {
        playDisabled || runPhase != nil
    }

    private var selectorExpanded: Bool {
        guard selectorDisabled == false, destinationSelection != nil else { return false }
        return isSelectorHovering
    }

    private var playAreaWidth: CGFloat {
        chrome.scaled(28)
    }

    private var isSpinning: Bool {
        runPhase == .preparing || runPhase == .launching
    }

    private var selectorWidth: CGFloat {
        let collapsedWidth = chrome.scaled(28)
        guard selectorExpanded else { return collapsedWidth }
        let logButtonReserve = (runPhase == nil && failure != nil) ? chrome.scaled(28) + 6 : 0
        let availableWidth = rowWidth - 32 - 30 - 6 - playAreaWidth - logButtonReserve - 60
        return min(chrome.scaled(168), max(collapsedWidth, availableWidth))
    }

    private var selectorForeground: Color {
        if isSelected { return .white }
        return destinationSelection == nil ? .secondary : .primary
    }

    private var selectorDestinations: [Destination] {
        let simulators = destinations.filter { $0.kind == .simulator }
        let devices = destinations.filter { $0.kind == .device }
        let macDestinations = destinations.filter { $0.kind == .macOS }
        let ordered = simulators + devices + macDestinations
        if !ordered.isEmpty { return ordered }
        if let destinationSelection { return [destinationSelection] }
        return []
    }

    private var selectorAccessibilityText: String {
        if let destinationSelection {
            return "Simulator: \(destinationSelection.name)"
        }
        return "Simulator: not chosen"
    }

    private var destinationSelector: some View {
        ZStack {
            if selectorDestinations.isEmpty {
                Button(action: onOpen) {
                    selectorLabel
                }
                .buttonStyle(.plain)
                .glassEffect(.regular, in: .capsule)
                .disabled(selectorDisabled)
                .accessibilityLabel(selectorAccessibilityText)
                .accessibilityIdentifier("welcome.destination.\(url.lastPathComponent)")
            } else {
                Menu {
                    selectorMenuContent
                } label: {
                    selectorLabel
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .glassEffect(.regular, in: .capsule)
                .disabled(selectorDisabled)
                .accessibilityLabel(selectorAccessibilityText)
                .accessibilityIdentifier("welcome.destination.\(url.lastPathComponent)")
            }
        }
        .overlay {
            HoverTrackingView { isSelectorHovering = $0 }
                .allowsHitTesting(false)
        }
        .contentShape(Capsule())
        .onChange(of: selectorDisabled) { _, disabled in
            if disabled {
                isSelectorHovering = false
            }
        }
    }

    @ViewBuilder
    private var selectorMenuContent: some View {
        ForEach(selectorDestinations) { destination in
            Button {
                chooseDestination(destination)
            } label: {
                if destination.id == destinationSelection?.id {
                    Label(menuTitle(for: destination), systemImage: "checkmark")
                } else {
                    Text(menuTitle(for: destination))
                }
            }
        }
    }

    private var selectorLabel: some View {
        HStack(spacing: 4) {
            if isSpinning {
                ProgressView()
                    .controlSize(.small)
                    .tint(isSelected ? Color.white : Color.primary)
                    .frame(width: chrome.scaled(16), height: chrome.scaled(16))
            } else {
                Image(systemName: symbol(for: destinationSelection))
                    .font(chrome.font(12, weight: .medium))
            }
            if selectorExpanded, let destinationSelection {
                Text(destinationSelection.name)
                    .font(chrome.font(12))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .transition(.asymmetric(insertion: .opacity, removal: .identity))
                Image(systemName: "chevron.down")
                    .font(chrome.font(10, weight: .semibold))
                    .transition(.asymmetric(insertion: .opacity, removal: .identity))
            }
        }
        .padding(.horizontal, selectorExpanded ? chrome.scaled(8) : 0)
        .foregroundStyle(selectorForeground)
        .frame(width: selectorWidth, height: chrome.scaled(28))
        .clipShape(Capsule())
        .contentShape(Capsule())
        .opacity(selectorDisabled && isSpinning == false ? 0.45 : 1)
        .accessibilityHidden(true)
    }

    private func symbol(for destination: Destination?) -> String {
        guard let destination else { return "iphone" }
        switch destination.platform {
        case .macOS:
            return "desktopcomputer"
        case .watchOS:
            return "applewatch"
        case .tvOS:
            return "appletv"
        case .visionOS:
            return "visionpro"
        case .iOS:
            return destination.name.lowercased().contains("ipad") ? "ipad" : "iphone"
        }
    }

    private func menuTitle(for destination: Destination) -> String {
        guard destination.osVersion.isEmpty == false else { return destination.name }
        return "\(destination.name) · \(destination.osVersion)"
    }

    private func loadDestination() {
        destinationContainer = try? ProjectLocator.locate(url)
        let cache = destinationContainer.flatMap { ProjectCacheService.load(for: $0) }
        let cached = cache?.destinations.compactMap(\.destination) ?? []
        destinations = cached
        destinationSelection = resolvedSelection(cache: cache, cached: cached)
    }

    private func resolvedSelection(cache: ProjectCache?, cached: [Destination]) -> Destination? {
        if !cached.isEmpty {
            if let id = cache?.selectedDestinationID,
               let match = cached.first(where: { $0.id == id }) {
                return match
            }
            return preferredDestination(in: cached)
        }
        return savedUserDefaultsDestination()
    }

    private func preferredDestination(in list: [Destination]) -> Destination? {
        if let id = UserDefaults.standard.string(forKey: destinationIDKey),
           let match = list.first(where: { $0.id == id }) {
            return match
        }
        if let booted = list.first(where: { $0.kind == .simulator && $0.isBooted }) {
            return booted
        }
        if let simulator = list.first(where: { $0.kind == .simulator }) {
            return simulator
        }
        return list.first
    }

    private func savedUserDefaultsDestination() -> Destination? {
        if let data = UserDefaults.standard.data(forKey: destinationDataKey),
           let cached = try? JSONDecoder().decode(CachedDestination.self, from: data),
           let destination = cached.destination {
            return destination
        }
        guard let id = UserDefaults.standard.string(forKey: destinationIDKey) else { return nil }
        return ProjectCacheService.placeholderDestination(id: id)
    }

    private func chooseDestination(_ destination: Destination) {
        destinationSelection = destination
        UserDefaults.standard.set(destination.id, forKey: destinationIDKey)
        if let data = try? JSONEncoder().encode(CachedDestination(destination)) {
            UserDefaults.standard.set(data, forKey: destinationDataKey)
        }
        if let destinationContainer {
            var cache = ProjectCacheService.load(for: destinationContainer) ?? ProjectCache()
            if cache.destinations.contains(where: { $0.id == destination.id }) == false {
                cache.destinations.append(CachedDestination(destination))
            }
            cache.selectedDestinationID = destination.id
            ProjectCacheService.save(cache, for: destinationContainer)
            destinations = cache.destinations.compactMap(\.destination)
        }
        onClearError()
        isSelectorHovering = false
    }

    private var destinationIDKey: String {
        "Quill.destination.\((destinationContainer?.url ?? url).standardizedFileURL.path)"
    }

    private var destinationDataKey: String {
        "Quill.destinationData.\((destinationContainer?.url ?? url).standardizedFileURL.path)"
    }

    private var exists: Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    private var accessibilityLabelText: String {
        exists ? url.lastPathComponent : "\(url.lastPathComponent), not found"
    }

    private var background: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(isSelected ? Color.accentColor : (isHovering ? Color.primary.opacity(0.06) : Color.clear))
    }

    private var abbreviatedPath: String {
        let path = url.path
        let home = NSHomeDirectory()
        if path == home { return "~" }
        if path.hasPrefix(home + "/") {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }
}

private struct HoverTrackingView: NSViewRepresentable {
    let onHover: (Bool) -> Void

    func makeNSView(context: Context) -> HoverTrackingNSView {
        let view = HoverTrackingNSView()
        view.onHover = onHover
        return view
    }

    func updateNSView(_ view: HoverTrackingNSView, context: Context) {
        view.onHover = onHover
    }
}

private final class HoverTrackingNSView: NSView {
    var onHover: (Bool) -> Void = { _ in }
    private var trackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea, trackingAreas.contains(trackingArea) {
            return
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        trackingArea = area
        addTrackingArea(area)
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onHover(true)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onHover(false)
    }
}

private struct WelcomeBuildLogPopover: View {
    let projectName: String
    let failure: WelcomeRunFailure
    let onOpenProject: () -> Void
    @State private var didCopy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "xmark.octagon.fill")
                    .foregroundStyle(.red)
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(projectName) Build Failed")
                        .font(.headline)
                    Text(failure.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .textSelection(.enabled)
                }
                Spacer(minLength: 8)
                Button(didCopy ? "Copied" : "Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(failure.logText, forType: .string)
                    didCopy = true
                }
                .controlSize(.small)
                .accessibilityIdentifier("welcome.log.copy")
                Button("Open Project", action: onOpenProject)
                    .controlSize(.small)
                    .accessibilityIdentifier("welcome.log.open")
            }

            Divider()

            ScrollView([.vertical, .horizontal]) {
                Text(failure.logText)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
            )
            .accessibilityIdentifier("welcome.log.text")
        }
        .padding(12)
        .frame(width: 520, height: 340)
        .accessibilityIdentifier("welcome.log.popover")
    }
}
