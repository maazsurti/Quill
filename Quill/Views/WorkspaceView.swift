import AppKit
import SwiftUI

struct WorkspaceView: View {
    @Bindable var controller: WorkspaceController
    @AppStorage("editorFontSize") private var editorFontSize: Double = EditorFontSize.defaultEditor
    @State private var showNewProject = false
    @State private var showSigning = false
    @State private var hasCompletedFirstLayout = false
    @State private var wasAutoClosedByWidth = false
    @State private var isBelowSidebarWidthThreshold = false
    @State private var isApplyingWidthVisibility = false

    private static let fixedSidebarWidth: CGFloat = 260
    private static let minimumDetailWidth: CGFloat = 780
    private static var sidebarWidthThreshold: CGFloat { fixedSidebarWidth + minimumDetailWidth }

    private var showsDimmedRestore: Bool {
        controller.isLoadingProject
            && controller.hasRestoredTabs
            && hasCompletedFirstLayout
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
                .navigationSplitViewColumnWidth(min: Self.fixedSidebarWidth, ideal: Self.fixedSidebarWidth, max: Self.fixedSidebarWidth)
                .toolbar(removing: .sidebarToggle)
        } detail: {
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
        .navigationTitle(controller.container?.name ?? controller.projectURL.deletingPathExtension().lastPathComponent)

        .toolbar {
            WorkspaceToolbar(controller: controller)
        }
        .toolbar(removing: .title)
        .toolbar(removing: .sidebarToggle)
        .focusedSceneValue(\.workspaceController, controller)
        .onAppear {
            DispatchQueue.main.async { hasCompletedFirstLayout = true }
        }
        .background(WindowSizer(size: NSSize(width: 1280, height: 800), minimumSize: NSSize(width: 900, height: 560)))
        .background(SidebarWidthEnforcer(isVisible: controller.isNavigatorVisible, width: Self.fixedSidebarWidth))
        .frame(minWidth: 900, minHeight: 560)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { _, newWidth in
            updateSidebarForWidth(newWidth)
        }
        .background(WindowCloseObserver {
            controller.stopIfActive()
            controller.terminateTerminal()
            controller.languageServer.shutdown()
        })
        .background(WindowKeyObserver {
            controller.refreshFileTree()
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

struct SidebarWidthEnforcer: NSViewRepresentable {
    let isVisible: Bool
    let width: CGFloat

    final class Coordinator {
        var isEnforced = false
        var isPending = false
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        schedule(in: view, coordinator: context.coordinator)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if !isVisible {
            context.coordinator.isEnforced = false
            context.coordinator.isPending = false
            return
        }
        schedule(in: nsView, coordinator: context.coordinator)
    }

    private func schedule(in view: NSView, coordinator: Coordinator) {
        guard isVisible, !coordinator.isEnforced, !coordinator.isPending else { return }
        coordinator.isPending = true
        Self.attempt(in: view, coordinator: coordinator, remaining: 20, width: width)
    }

    private static func retry(in view: NSView, coordinator: Coordinator, remaining: Int, width: CGFloat) {
        guard remaining > 0 else {
            coordinator.isPending = false
            return
        }
        attempt(in: view, coordinator: coordinator, remaining: remaining - 1, width: width)
    }

    private static func attempt(in view: NSView, coordinator: Coordinator, remaining: Int, width: CGFloat) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak view] in
            guard let view else {
                coordinator.isPending = false
                return
            }
            guard let splitView = Self.sidebarSplitView(in: view),
                  splitView.subviews.count >= 2,
                  !splitView.isSubviewCollapsed(splitView.subviews[0]),
                  splitView.frame.width > width + 1
            else {
                retry(in: view, coordinator: coordinator, remaining: remaining, width: width)
                return
            }
            if abs(splitView.subviews[0].frame.width - width) > 0.5 {
                splitView.setPosition(width, ofDividerAt: 0)
            }
            if abs(splitView.subviews[0].frame.width - width) <= 0.5 {
                coordinator.isEnforced = true
                coordinator.isPending = false
            } else {
                retry(in: view, coordinator: coordinator, remaining: remaining, width: width)
            }
        }
    }

    private static func sidebarSplitView(in view: NSView) -> NSSplitView? {
        guard let contentView = view.window?.contentView else { return nil }
        var splitViews: [NSSplitView] = []
        collect(contentView, into: &splitViews)
        return splitViews.first { $0.autosaveName?.contains("SidebarNavigationSplitView") == true } ?? splitViews.first
    }

    private static func collect(_ view: NSView, into splitViews: inout [NSSplitView]) {
        if let splitView = view as? NSSplitView {
            splitViews.append(splitView)
        }
        for subview in view.subviews {
            collect(subview, into: &splitViews)
        }
    }
}

struct DetailView: View {
    @Bindable var controller: WorkspaceController
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    @State private var settleTick = 0
    @State private var lastFrame: CGRect?
    @State private var reportedFrame: CGRect?
    @State private var stableFrameTicks = 0
    @State private var hasSettledFrame = false
    @State private var consoleHeight: CGFloat = DetailView.consoleIdealHeight
    @State private var containerHeight: CGFloat = 0

    private static let consoleIdealHeight: CGFloat = 200
    private static let consoleMinimumHeight: CGFloat = 100
    private static let editorMinimumHeight: CGFloat = 160
    private static let dividerHeight: CGFloat = 6
    private static let consoleCoordinateSpace = "detail-console"

    var body: some View {
        _ = settleTick
        let maximum = max(
            Self.consoleMinimumHeight,
            containerHeight - Self.editorMinimumHeight - Self.dividerHeight
        )
        let height = min(max(consoleHeight, Self.consoleMinimumHeight), maximum)

        return VStack(spacing: 0) {
            editorArea
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .top) {
                    finderOverlay
                }
                .animation(finderAnimation, value: controller.isFinderPresented)
                .accessibilityIdentifier("workspace.editor")
                .layoutMetric("workspace.editor")

            if controller.isConsoleVisible {
                ConsoleDivider(containerHeight: containerHeight, dividerTop: containerHeight - height - Self.dividerHeight) { value in
                    let clamped = min(max(value, Self.consoleMinimumHeight), maximum)
                    if clamped != consoleHeight {
                        consoleHeight = clamped
                    }
                }
                BottomPane(controller: controller)
                    .layoutPriority(1)
                    .frame(minWidth: 0, maxWidth: .infinity)
                    .frame(height: height)
                    .accessibilityIdentifier("workspace.console")
                    .layoutMetric("workspace.console")
            }
        }
        .coordinateSpace(name: Self.consoleCoordinateSpace)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _, newHeight in
            guard newHeight > 0, containerHeight != newHeight else { return }
            containerHeight = newHeight
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { _, newValue in
            guard controller.isLoadingProject, !hasSettledFrame, lastFrame != newValue else { return }
            lastFrame = newValue
        }
        .opacity(controller.isLoadingProject && !hasSettledFrame ? 0 : 1)
        .task(id: controller.isLoadingProject) {
            guard controller.isLoadingProject else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(120))
                settleTick += 1
                if lastFrame == reportedFrame {
                    stableFrameTicks += 1
                } else {
                    stableFrameTicks = 0
                    reportedFrame = lastFrame
                }
                if stableFrameTicks >= 2, let frame = lastFrame, frame.origin.y > 0, frame.width > 0 {
                    hasSettledFrame = true
                    break
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .inspector(isPresented: $controller.isInspectorVisible) {
            InspectorPane(controller: controller)
                .layoutMetric("workspace.inspector")
        }
        .inspectorColumnWidth(min: 220, ideal: 260, max: 400)
        .overlay(alignment: .center) {
            if controller.isLoadingProject, !hasSettledFrame {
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

    struct ConsoleDivider: View {
        let containerHeight: CGFloat
        let dividerTop: CGFloat
        let onDrag: (CGFloat) -> Void

        @State private var grabOffset: CGFloat?

        var body: some View {
            Color.clear
                .frame(height: DetailView.dividerHeight)
                .frame(minHeight: DetailView.dividerHeight)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(Color(nsColor: .separatorColor))
                        .frame(height: 1)
                }
                .contentShape(Rectangle())
                .pointerStyle(.rowResize)
                .gesture(
                    DragGesture(minimumDistance: 1, coordinateSpace: .named(DetailView.consoleCoordinateSpace))
                        .onChanged { value in
                            if grabOffset == nil {
                                grabOffset = value.location.y - dividerTop
                            }
                            onDrag(containerHeight - (value.location.y - (grabOffset ?? 0)) - DetailView.dividerHeight)
                        }
                        .onEnded { _ in grabOffset = nil }
                )
                .accessibilityIdentifier("workspace.consoleDivider")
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

