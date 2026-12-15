import SwiftUI
import AppKit

private enum WelcomeRunPhase {
    case preparing
    case launching
    case running
}

struct WelcomeView: View {
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    private var chrome: ChromeText { ChromeText(fontSize: ChromeText.clamp(chromeFontSize)) }
    let onNewProject: () -> Void
    let onOpen: (URL) -> Void

    @AppStorage(AppIconStyle.storageKey) private var iconStyle: AppIconStyle = .rose
    @Environment(\.colorScheme) private var colorScheme
    @State private var recents = RecentProjects.shared
    @State private var selection: URL?
    @State private var missingProjectMessage: String?
    @State private var runController: WorkspaceController?
    @State private var runURL: URL?
    @State private var runErrorByURL: [URL: String] = [:]
    @State private var runTask: Task<Void, Never>?
    @State private var sawActiveRun = false
    @State private var succeededPolls = 0
    @FocusState private var isListFocused: Bool

    var body: some View {
        HStack(spacing: 0) {
            leftPane
            rightPane
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .accessibilityIdentifier("welcome.screen")
        .background(WindowSizer(size: NSSize(width: 760, height: 460), hidesTitleBar: true))
        .onDisappear { runController?.stop() }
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
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                                errorText: runErrorByURL[url],
                                onSelect: { select(url) },
                                onOpen: { open(url) },
                                onRemove: { remove(url) },
                                onPlay: { play(url) },
                                onStop: { stopRun() }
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
        .frame(width: 280)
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
            if selection == nil { selection = recents.urls.first }
            isListFocused = true
        }
        .onChange(of: recents.urls) { _, urls in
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
        onOpen(url)
    }

    private func remove(_ url: URL) {
        if runURL == url {
            stopRun()
        }
        runErrorByURL[url] = nil
        recents.remove(url)
    }

    private func play(_ url: URL) {
        guard runController == nil else { return }
        guard FileManager.default.fileExists(atPath: url.path) else {
            missingProjectMessage = "That project can't be found."
            return
        }
        select(url)
        runErrorByURL[url] = nil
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
        await controller.load()
        guard runController === controller, !Task.isCancelled else { return }
        if controller.activityState == .stopped {
            finishRun(errorText: nil)
            return
        }
        if let loadError = controller.loadError {
            finishRun(errorText: statusLine(from: loadError))
            return
        }
        guard controller.selectedScheme != nil, controller.selectedDestination != nil else {
            finishRun(errorText: nil)
            open(url)
            return
        }
        if controller.activityState == .failed {
            finishRun(errorText: statusLine(from: controller.status))
            return
        }
        controller.startRun()
        await pollRun(controller: controller)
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
            runErrorByURL[url] = errorText
        }
        runController = nil
        runURL = nil
        sawActiveRun = false
        succeededPolls = 0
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
    let errorText: String?
    let onSelect: () -> Void
    let onOpen: () -> Void
    let onRemove: () -> Void
    let onPlay: () -> Void
    let onStop: () -> Void

    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    private var chrome: ChromeText { ChromeText(fontSize: ChromeText.clamp(chromeFontSize)) }
    @State private var isHovering = false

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

                if let errorText {
                    Text(errorText)
                        .font(.caption)
                        .foregroundStyle(isSelected ? Color.white : Color.red)
                        .lineLimit(1)
                        .truncationMode(.tail)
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
        .onHover { isHovering = $0 }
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
        switch runPhase {
        case .preparing, .launching:
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                    .tint(isSelected ? Color.white : Color.primary)
                    .frame(width: chrome.scaled(16), height: chrome.scaled(16))
                stopButton
            }
            .layoutPriority(1)
        case .running:
            stopButton
                .layoutPriority(1)
        case nil:
            playButton
                .layoutPriority(1)
        }
    }

    private var playButton: some View {
        Button(action: onPlay) {
            Image(systemName: "play.fill")
                .font(chrome.font(12, weight: .medium))
                .frame(width: chrome.scaled(28), height: chrome.scaled(28))
        }
        .buttonStyle(.glass)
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
        }
        .buttonStyle(.glass)
        .help("Stop \(url.lastPathComponent) in Simulator")
        .accessibilityLabel("Stop \(url.lastPathComponent) in Simulator")
        .accessibilityIdentifier("welcome.stop.\(url.lastPathComponent)")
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
