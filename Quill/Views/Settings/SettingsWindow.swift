import SwiftUI

struct SettingsWindow: View {
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    private var chrome: ChromeText { ChromeText(fontSize: ChromeText.clamp(chromeFontSize)) }
    @AppStorage(SettingsPane.storageKey) private var selection: SettingsPane = .appearance
    @State private var search = ""

    private var panes: [SettingsPane] {
        SettingsPane.allCases.filter { $0.matches(search) }
    }

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: chrome.scaled(215), ideal: chrome.scaled(215), max: chrome.scaled(215))
                .background(SidebarWidthLock(width: chrome.scaled(215)))
                .toolbar(removing: .sidebarToggle)
        } detail: {
            detail
                .navigationTitle(selection.title)
        }
        .frame(minWidth: chrome.scaled(715), minHeight: chrome.height(470))
        .background(
            SelectionKeyMonitor(
                onMove: { delta, _ in moveSelection(by: delta) },
                onSelectAll: nil
            )
        )
        .onAppear {
            reconcileSelection()
        }
        .onChange(of: search) {
            reconcileSelection()
        }
    }

    private var sidebar: some View {
        Group {
            if panes.isEmpty {
                PaneEmptyState(
                    title: "No Results",
                    systemImage: "magnifyingglass",
                    message: "Try a different search."
                )
            } else {
                List(selection: $selection) {
                    ForEach(panes) { pane in
                        HStack(spacing: 8) {
                            PaneIcon(pane: pane)

                            Text(pane.title)
                                .font(chrome.font(13))
                        }
                        .tag(pane)
                    }
                }
                .listStyle(.sidebar)
            }
        }
        .searchable(text: $search, placement: .sidebar, prompt: "Search")
    }

    @ViewBuilder
    private var detail: some View {
        switch selection {
        case .appearance:
            AppearanceSettingsView()
        case .general:
            GeneralSettingsView()
        case .editor:
            EditorSettingsView()
        case .sourceControl:
            SourceControlSettingsView()
        case .accounts:
            AccountsSettingsView()
        case .keyboardShortcuts:
            ShortcutsSettingsView()
        case .acknowledgements:
            AcknowledgementsSettingsView()
        }
    }

    private func moveSelection(by delta: Int) {
        let items = panes
        guard items.isEmpty == false else { return }
        if let index = items.firstIndex(of: selection) {
            let next = max(0, min(items.count - 1, index + delta))
            selection = items[next]
        } else {
            selection = delta >= 0 ? items[0] : items[items.count - 1]
        }
    }

    private func reconcileSelection() {
        if !panes.contains(selection), let first = panes.first {
            selection = first
        }
    }
}

struct GeneralSettingsView: View {
    @AppStorage(NavigatorSize.storageKey) private var sidebarFontSize: Double = NavigatorSize.defaultSize
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    var body: some View {
        Form {
            Section {
                LabeledContent("Sidebar font size") {
                    FontSizeControl(
                        value: $sidebarFontSize,
                        range: NavigatorSize.minimum...NavigatorSize.maximum,
                        step: NavigatorSize.step
                    )
                    .accessibilityIdentifier("sidebarFontSize.stepper")
                }

                LabeledContent("Interface font size") {
                    FontSizeControl(
                        value: $chromeFontSize,
                        range: ChromeText.minimum...ChromeText.maximum,
                        step: ChromeText.step
                    )
                    .accessibilityIdentifier("chromeFontSize.stepper")
                }
            } header: {
                Text("General")
            }
        }
        .formStyle(.grouped)
        .accessibilityIdentifier("settings.general")
    }
}

private struct PaneIcon: View {
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    private var chrome: ChromeText { ChromeText(fontSize: ChromeText.clamp(chromeFontSize)) }
    let pane: SettingsPane

    var body: some View {
        RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(pane.color)
            .overlay {
                LinearGradient(colors: [.white.opacity(0.08), .clear], startPoint: .top, endPoint: .bottom)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            }
            .overlay {
                Image(systemName: pane.symbol)
                    .font(chrome.font(10, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: chrome.scaled(20), height: chrome.scaled(20))
            .accessibilityHidden(true)
    }
}

private struct SidebarWidthLock: NSViewRepresentable {
    let width: CGFloat

    func makeNSView(context: Context) -> LockView {
        LockView(width: width)
    }

    func updateNSView(_ nsView: LockView, context: Context) {}

    final class LockView: NSView {
        private let width: CGFloat

        init(width: CGFloat) {
            self.width = width
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            Task { @MainActor [weak self] in self?.lock() }
        }

        private func lock() {
            var view = superview
            while let current = view {
                if let splitView = current as? NSSplitView,
                   let controller = splitView.delegate as? NSSplitViewController,
                   let sidebar = controller.splitViewItems.first {
                    sidebar.minimumThickness = width
                    sidebar.maximumThickness = width
                    splitView.setPosition(width, ofDividerAt: 0)
                    return
                }
                view = current.superview
            }
        }
    }
}
