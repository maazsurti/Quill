import SwiftUI

struct WorkspaceView: View {
    @Bindable var controller: WorkspaceController
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var showNewProject = false

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView(controller: controller)
                .navigationSplitViewColumnWidth(min: 220, ideal: 260)
        } detail: {
            if let loadError = controller.loadError {
                ContentUnavailableView {
                    Label("Can't Open Project", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(loadError)
                }
            } else {
                DetailView(controller: controller)
            }
        }
        .navigationTitle(controller.container?.name ?? controller.projectURL.deletingPathExtension().lastPathComponent)
        .toolbar {
            WorkspaceToolbar(controller: controller)
        }
        .focusedSceneValue(\.workspaceController, controller)
        .background(WindowSizer(size: NSSize(width: 1280, height: 800), minimumSize: NSSize(width: 900, height: 560)))
        .frame(minWidth: 900, minHeight: 560)
        .background(WindowCloseObserver {
            controller.terminateTerminal()
        })
        .background(WindowKeyObserver {
            controller.refreshFileTree()
            controller.reloadCleanDocuments()
        })
        .alert(
            "Save changes to \(controller.pendingClose?.name ?? "")?",
            isPresented: Binding(
                get: { controller.pendingClose != nil },
                set: { if !$0 { controller.pendingClose = nil } }
            ),
            presenting: controller.pendingClose
        ) { document in
            Button("Save") { controller.saveAndClose(document) }
            Button("Don't Save", role: .destructive) { controller.closeImmediately(document) }
            Button("Cancel", role: .cancel) { controller.pendingClose = nil }
        } message: { _ in
            Text("Your changes will be lost if you don't save them.")
        }
    }
}

private struct DetailView: View {
    @Bindable var controller: WorkspaceController

    var body: some View {
        VStack(spacing: 0) {
            VSplitView {
                editorArea
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 160, maxHeight: .infinity)

                if controller.isConsoleVisible {
                    BottomPane(controller: controller)
                        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 100, idealHeight: 200, maxHeight: .infinity)
                        .layoutPriority(1)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
