import AppKit
import SwiftUI

struct WorkspaceView: View {
    @Bindable var controller: WorkspaceController
    @AppStorage("editorFontSize") private var editorFontSize: Double = EditorFontSize.defaultEditor
    @State private var showSigning = false
    @State private var wasAutoClosedByWidth = false
    @State private var isBelowSidebarWidthThreshold = false
    @State private var isApplyingWidthVisibility = false

    private static let fixedSidebarWidth: CGFloat = 260
    private static let minimumDetailWidth: CGFloat = 780
    private static var sidebarWidthThreshold: CGFloat { fixedSidebarWidth + minimumDetailWidth }

    private var showsDimmedRestore: Bool {
        controller.isLoadingProject
            && controller.hasRestoredTabs
            && controller.restorableActiveDocument != nil
    }

    private var columnVisibility: Binding<NavigationSplitViewVisibility> {
        Binding(
            get: { controller.isNavigatorVisible ? .all : .detailOnly },
            set: { newValue in
                let visible = newValue != .detailOnly
                guard visible != controller.isNavigatorVisible else { return }
                if !isApplyingWidthVisibility {
                    wasAutoClosedByWidth = false
                }
                controller.isNavigatorVisible = visible
            }
        )
    }

    var body: some View {
        NavigationSplitView(columnVisibility: columnVisibility) {
            SidebarView(controller: controller)
                .navigationSplitViewColumnWidth(min: 209, ideal: Self.fixedSidebarWidth, max: 520)
        } detail: {
            Group {
                if let loadError = controller.loadError {
                    PaneEmptyState(
                        title: "Can't Open Project",
                        systemImage: "exclamationmark.triangle",
                        message: loadError
                    )
                    .accessibilityIdentifier("workspace.loadError")
                } else if controller.isLoadingProject, !showsDimmedRestore {
                    VStack(spacing: 8) {
                        ProgressView()
                        Text("Loading project…")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier("workspace.loadingProject")
                } else {
                    DetailView(controller: controller)
                        .opacity(showsDimmedRestore ? 0.45 : 1)
                        .allowsHitTesting(!showsDimmedRestore)
                        .accessibilityHidden(showsDimmedRestore)
                }
            }
            .toolbar {
                WorkspaceToolbar(controller: controller)
            }
            .toolbar(removing: .title)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { _, newWidth in
                if newWidth > 0, abs(controller.detailWidth - newWidth) > 0.5 {
                    controller.detailWidth = newWidth
                }
            }
        }
        .navigationTitle(controller.container?.name ?? controller.projectURL.deletingPathExtension().lastPathComponent)
        .inspector(isPresented: $controller.isInspectorVisible) {
            InspectorPane(controller: controller)
                .inspectorColumnWidth(min: 220, ideal: controller.inspectorWidth, max: 480)
        }
        .focusedSceneValue(\.workspaceController, controller)
        .background(WindowSizer(size: NSSize(width: 1280, height: 800), minimumSize: NSSize(width: 900, height: 560)))
        .frame(minWidth: 900, minHeight: 560)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { _, newWidth in
            if newWidth > 0, abs(controller.windowWidth - newWidth) > 0.5 {
                controller.windowWidth = newWidth
            }
            updateSidebarForWidth(newWidth)
        }
        .background(WindowCloseObserver {
            controller.stopIfActive()
            controller.terminateTerminal()
            controller.languageServer.shutdown()
        })
        .background(WindowKeyObserver {
            controller.refreshFileTree(includePackages: false)
            controller.reloadCleanDocuments()
        })
        .onChange(of: controller.signingRequest) {
            showSigning = true
        }
        .sheet(isPresented: $showSigning) {
            SigningView(model: SigningModel(container: controller.container, projectURL: controller.projectURL))
                .onDisappear { controller.signingDidChange() }
        }
        .sheet(item: $controller.addPackageSheet) { sheet in
            AddPackageSheetView(controller: controller, sheet: sheet)
        }
        .sheet(item: $controller.schemeSheet) { sheet in
            switch sheet {
            case let .edit(scheme):
                EditSchemeSheet(controller: controller, schemeName: scheme)
            case .new:
                NewSchemeSheet(controller: controller)
            case .manage:
                ManageSchemesSheet(controller: controller)
            }
        }
        .onChange(of: controller.fontStepRequest) {
            editorFontSize = adaptedFontSize(controller.lastFontStep)
        }
        .alert(
            "Save changes to \(controller.pendingClose?.name ?? "")?",
            isPresented: Binding(
                get: { controller.pendingClose != nil },
                set: { _ in }
            ),
            presenting: controller.pendingClose
        ) { document in
            Button("Save") { controller.saveAndClose(document) }
            Button("Don't Save", role: .destructive) { controller.discardAndClose(document) }
            Button("Cancel", role: .cancel) { controller.cancelClosing() }
        } message: { _ in
            Text("Your changes will be lost if you don't save them.")
        }
    }

    private func updateSidebarForWidth(_ width: CGFloat) {
        guard width > 0 else { return }
        let below = width < Self.sidebarWidthThreshold
        guard below != isBelowSidebarWidthThreshold else { return }
        isBelowSidebarWidthThreshold = below
        if below {
            guard controller.isNavigatorVisible else { return }
            wasAutoClosedByWidth = true
            setNavigatorVisibleByWidth(false)
        } else {
            defer { wasAutoClosedByWidth = false }
            guard wasAutoClosedByWidth, !controller.isNavigatorVisible else { return }
            setNavigatorVisibleByWidth(true)
        }
    }

    private func setNavigatorVisibleByWidth(_ visible: Bool) {
        isApplyingWidthVisibility = true
        columnVisibility.wrappedValue = visible ? .all : .detailOnly
        isApplyingWidthVisibility = false
    }

    private func adaptedFontSize(_ step: FontStep) -> Double {
        switch step {
        case .bigger: EditorFontSize.bigger(editorFontSize)
        case .smaller: EditorFontSize.smaller(editorFontSize)
        case .reset: EditorFontSize.defaultEditor
        }
    }
}

struct DetailView: View {
    @Bindable var controller: WorkspaceController
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var containerHeight: CGFloat = 0

    private static let consoleMinimumHeight: CGFloat = 100
    private static let editorMinimumHeight: CGFloat = 160
    private static let dividerHeight: CGFloat = 8

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    var body: some View {
        let maximum = max(
            Self.consoleMinimumHeight,
            containerHeight > 0 ? containerHeight - Self.editorMinimumHeight - Self.dividerHeight : 600
        )
        let height = min(max(controller.consoleHeight, Self.consoleMinimumHeight), maximum)

        VStack(spacing: 0) {
            editorArea
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .top) {
                    finderOverlay
                }
                .animation(finderAnimation, value: controller.isFinderPresented)
                .accessibilityIdentifier("workspace.editor")
                .layoutMetric("workspace.editor")

            if controller.isConsoleVisible {
                ConsoleResizeHandle(
                    height: $controller.consoleHeight,
                    minHeight: Self.consoleMinimumHeight,
                    maxHeight: maximum
                )
                .frame(height: Self.dividerHeight)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("workspace.consoleDivider")

                BottomPane(controller: controller)
                    .layoutPriority(1)
                    .frame(minWidth: 0, maxWidth: .infinity)
                    .frame(height: height)
                    .accessibilityIdentifier("workspace.console")
                    .layoutMetric("workspace.console")
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _, newHeight in
            guard newHeight > 0, containerHeight != newHeight else { return }
            containerHeight = newHeight
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .trailing, spacing: 0) {
            if controller.isPreviewVisible {
                HStack(spacing: 0) {
                    PreviewResizeHandle(width: $controller.previewWidth)
                    SlicePreviewPane(controller: controller)
                        .frame(width: controller.previewWidth)
                        .background(.windowBackground)
                }
            }
        }
        .overlay(alignment: .center) {
            if controller.isLoadingProject {
                VStack(spacing: 8) {
                    ProgressView()
                    Text("Loading project…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .accessibilityIdentifier("workspace.loadingProject")
            }
        }
    }

    @ViewBuilder
    private var editorArea: some View {
        if let selection = controller.currentDiffSelection, let repo = controller.repoRoot {
            DiffDetailView(repo: repo, selection: selection)
        } else {
            EditorArea(controller: controller)
        }
    }

    private var finderAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.12) : .easeOut(duration: 0.18)
    }

    private var finderTransition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98, anchor: .top))
    }

    private var finderChromeInset: CGFloat {
        guard controller.currentDiffSelection == nil || controller.repoRoot == nil else { return 0 }
        var height: CGFloat = 0
        if !controller.documents.isEmpty {
            height += chrome.height(36) + chrome.scaled(8) + 2
        }
        if controller.activeDocument?.isReadable == true {
            height += chrome.height(28)
        }
        return height
    }

    @ViewBuilder
    private var finderOverlay: some View {
        if controller.isFinderPresented, let finder = controller.finder {
            GeometryReader { proxy in
                let contentHeight = max(0, proxy.size.height - finderChromeInset)
                let availableWidth = max(0, proxy.size.width - chrome.scaled(16))
                let maximumPanelHeight = contentHeight * 0.6

                ZStack(alignment: .top) {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture {
                            controller.dismissFinder()
                        }

                    FileFinderView(controller: controller, finder: finder, maxHeight: maximumPanelHeight, availableWidth: availableWidth)
                        .padding(.top, chrome.scaled(24))
                        .onTapGesture { }
                        .transition(finderTransition)
                        .accessibilityIdentifier("finder.overlay")
                }
                .padding(.top, finderChromeInset)
            }
        }
    }
}

private struct ConsoleResizeHandle: NSViewRepresentable {
    @Binding var height: CGFloat
    let minHeight: CGFloat
    let maxHeight: CGFloat

    func makeNSView(context: Context) -> ConsoleResizeHandleNSView {
        let view = ConsoleResizeHandleNSView()
        view.onResize = { next in
            height = min(max(next, minHeight), maxHeight)
        }
        view.currentHeight = { height }
        return view
    }

    func updateNSView(_ nsView: ConsoleResizeHandleNSView, context: Context) {
        nsView.onResize = { next in
            height = min(max(next, minHeight), maxHeight)
        }
        nsView.currentHeight = { height }
    }
}

final class ConsoleResizeHandleNSView: NSView {
    var onResize: ((CGFloat) -> Void)?
    var currentHeight: (() -> CGFloat)?
    private var dragStartY: CGFloat = 0
    private var dragStartHeight: CGFloat = 200

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError()
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: round(bounds.midY), width: bounds.width, height: 1).fill()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .resizeUpDown)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        dragStartY = event.locationInWindow.y
        dragStartHeight = currentHeight?() ?? 200
    }

    override func mouseDragged(with event: NSEvent) {
        let delta = event.locationInWindow.y - dragStartY
        onResize?(dragStartHeight + delta)
    }
}
