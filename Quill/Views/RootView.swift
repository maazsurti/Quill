import SwiftUI

struct WelcomeWindow: View {
    @Environment(AppModel.self) private var appModel
    @State private var showNewProject = false

    var body: some View {
        WelcomeView(
            onNewProject: { showNewProject = true },
            onOpen: { url in ExternalOpener.shared.open(url) }
        )
        .frame(minWidth: WelcomeView.minimumWidth, minHeight: WelcomeView.minimumHeight)
        .sheet(isPresented: $showNewProject) {
            NewProjectSheet { url in
                showNewProject = false
                ExternalOpener.shared.open(url)
            }
        }
        .onChange(of: appModel.newProjectRequest) {
            showNewProject = true
        }
        .onAppear {
            ExternalOpener.shared.flush()
        }
    }
}

struct ProjectWindow: View {
    let url: URL

    @Environment(\.openWindow) private var openWindow
    @Environment(AppModel.self) private var appModel
    @State private var controller: WorkspaceController
    @State private var reusedController: Bool
    @State private var showNewProject = false

    init(url: URL) {
        self.url = url
        if let handedOff = ExternalOpener.shared.takeController(for: url) {
            _controller = State(initialValue: handedOff)
            _reusedController = State(initialValue: true)
        } else {
            _controller = State(initialValue: WorkspaceController(projectURL: url))
            _reusedController = State(initialValue: false)
        }
    }

    var body: some View {
        WorkspaceView(controller: controller)
            .task {
                if reusedController {
                    RecentProjects.shared.record(url.standardizedFileURL)
                } else {
                    await controller.load()
                }
            }
            .background(WorkspaceWindowRegistration(url: url, controller: controller))
            .sheet(isPresented: $showNewProject) {
                NewProjectSheet { created in
                    showNewProject = false
                    openWindow(value: created)
                }
            }
            .onChange(of: appModel.newProjectRequest) {
                showNewProject = true
            }
            .onReceive(NotificationCenter.default.publisher(for: .simulatorsChanged)) { _ in
                Task { await controller.refreshDestinations() }
            }
    }
}
