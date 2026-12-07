import AppKit
import SwiftUI

struct WorkspaceView: View {
    @Bindable var controller: WorkspaceController
    @AppStorage("editorFontSize") private var editorFontSize: Double = EditorFontSize.defaultEditor
    @State private var showNewProject = false
    @State private var showSigning = false

    private var columnVisibility: Binding<NavigationSplitViewVisibility> {
        Binding(
            get: { controller.isNavigatorVisible ? .all : .detailOnly },
            set: { controller.isNavigatorVisible = $0 != .detailOnly }
        )
    }

    var body: some View {
        NavigationSplitView(columnVisibility: columnVisibility) {
            SidebarView(controller: controller)
                .navigationSplitViewColumnWidth(min: 220, ideal: 260)
                .toolbar(removing: .sidebarToggle)
        } detail: {
            if let loadError = controller.loadError {
                PaneEmptyState(
                    title: "Can't Open Project",
                    systemImage: "exclamationmark.triangle",
                    message: loadError
                )
                .accessibilityIdentifier("workspace.loadError")
            } else {
                DetailView(controller: controller)
            }
        }
        .navigationTitle(controller.container?.name ?? controller.projectURL.deletingPathExtension().lastPathComponent)
        .overlay(alignment: .topTrailing) {
            if controller.isDocumentItemsPresented {
                DocumentItemsOverlay(controller: controller)
            }
        }
        .toolbar {
            WorkspaceToolbar(controller: controller)
        }
        .toolbar(removing: .title)
        .toolbar(removing: .sidebarToggle)
        .focusedSceneValue(\.workspaceController, controller)
        .background(WindowSizer(size: NSSize(width: 1280, height: 800), minimumSize: NSSize(width: 900, height: 560)))
        .frame(minWidth: 900, minHeight: 560)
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

    @State private var consoleHeight: CGFloat = DetailView.consoleIdealHeight

    private static let consoleIdealHeight: CGFloat = 200
    private static let consoleMinimumHeight: CGFloat = 100
    private static let editorMinimumHeight: CGFloat = 160
    private static let dividerHeight: CGFloat = 6

    var body: some View {
        GeometryReader { proxy in
            let maximum = max(
                Self.consoleMinimumHeight,
                proxy.size.height - Self.editorMinimumHeight - Self.dividerHeight
            )
            let height = min(max(consoleHeight, Self.consoleMinimumHeight), maximum)

            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    editorArea
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityIdentifier("workspace.editor")
                        .layoutMetric("workspace.editor")

                    if controller.isConsoleVisible {
                        ConsoleDivider(current: height) { value in
                            consoleHeight = min(max(value, Self.consoleMinimumHeight), maximum)
                        }
                        BottomPane(controller: controller)
                            .frame(minWidth: 0, maxWidth: .infinity)
                            .frame(height: height)
                            .accessibilityIdentifier("workspace.console")
                            .layoutMetric("workspace.console")
                    }
                }

                if controller.isInspectorVisible {
                    Rectangle()
                        .fill(Color(nsColor: .separatorColor))
                        .frame(width: 1)

                    InspectorPane(controller: controller)
                        .frame(width: 320)
                        .layoutMetric("workspace.inspector")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    struct ConsoleDivider: View {
        let current: CGFloat
        let onDrag: (CGFloat) -> Void

        @State private var start: CGFloat?

        var body: some View {
            Color.clear
                .frame(height: DetailView.dividerHeight)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(Color(nsColor: .separatorColor))
                        .frame(height: 1)
                }
                .contentShape(Rectangle())
                .pointerStyle(.rowResize)
                .gesture(
                    DragGesture(minimumDistance: 1)
                        .onChanged { value in
                            let base = start ?? current
                            if start == nil { start = base }
                            onDrag(base - value.translation.height)
                        }
                        .onEnded { _ in start = nil }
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
}

struct DocumentItemsOverlay: View {
    @Bindable var controller: WorkspaceController
    @State private var escapeMonitor: Any?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.opacity(0.001)
                .contentShape(Rectangle())
                .onTapGesture { controller.dismissDocumentItems() }

            DocumentItemsMenu(controller: controller)
                .padding(.top, 8)
                .padding(.trailing, 14)
        }
        .transition(.opacity)
        .onAppear {
            escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                guard event.keyCode == 53 else { return event }
                controller.dismissDocumentItems()
                return nil
            }
        }
        .onDisappear {
            if let escapeMonitor {
                NSEvent.removeMonitor(escapeMonitor)
            }
            escapeMonitor = nil
        }
    }
}
