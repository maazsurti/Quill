import SwiftUI

struct WelcomeWindow: View {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(AppModel.self) private var appModel
    @State private var opener = ExternalOpener.shared
    @State private var showNewProject = false

    var body: some View {
        WelcomeView(
            onNewProject: { showNewProject = true },
            onOpen: open
        )
        .frame(minWidth: 480, minHeight: 360)
        .sheet(isPresented: $showNewProject) {
            NewProjectSheet { url in
                showNewProject = false
                open(url)
            }
        }
        .onChange(of: appModel.newProjectRequest) {
            showNewProject = true
        }
        .onAppear(perform: openPendingExternalProjects)
        .onChange(of: opener.version) {
            openPendingExternalProjects()
        }
    }

    private func open(_ url: URL) {
        openWindow(value: url)
        dismissWindow()
    }

    private func openPendingExternalProjects() {
        let urls = opener.take()
        guard !urls.isEmpty else { return }
        for url in urls {
            openWindow(value: url)
        }
        dismissWindow()
    }
}

struct ProjectWindow: View {
    let url: URL

    @Environment(\.openWindow) private var openWindow
    @Environment(AppModel.self) private var appModel
    @State private var controller: WorkspaceController
    @State private var showNewProject = false

    init(url: URL) {
        self.url = url
        _controller = State(initialValue: WorkspaceController(projectURL: url))
    }

    var body: some View {
        WorkspaceView(controller: controller)
            .task {
                await controller.load()
            }
            .sheet(isPresented: $showNewProject) {
                NewProjectSheet { created in
                    showNewProject = false
                    openWindow(value: created)
                }
            }
            .onChange(of: appModel.newProjectRequest) {
                showNewProject = true
            }
    }
}
