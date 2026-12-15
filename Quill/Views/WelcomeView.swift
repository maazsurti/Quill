import SwiftUI
import AppKit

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
                                onSelect: { select(url) },
                                onOpen: { open(url) },
                                onRemove: { remove(url) }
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
        recents.remove(url)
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
    let onSelect: () -> Void
    let onOpen: () -> Void
    let onRemove: () -> Void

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

                Text(abbreviatedPath)
                    .font(.caption)
                    .foregroundStyle(isSelected ? Color.white.opacity(0.75) : Color.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 0)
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
