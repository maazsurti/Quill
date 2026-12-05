import SwiftUI

@main
struct QuillApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var appModel = AppModel()
    @State private var shortcutStore = ShortcutStore()
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    init() {
        AppMigrations.run()
    }

    var body: some Scene {
        let _ = installWindowActions
        let _ = shortcutStore.revision
        WindowGroup("Quill", for: URL.self) { $projectURL in
            if let projectURL {
                ProjectWindow(url: projectURL)
                    .environment(appModel)
                    .environment(shortcutStore)
            }
        }
        .defaultSize(width: 1280, height: 800)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.suppressed)
        .handlesExternalEvents(matching: [])
        .commands {
            QuillCommands(appModel: appModel, shortcuts: shortcutStore)
        }

        Window("Welcome", id: "welcome") {
            WelcomeWindow()
                .environment(appModel)
        }
        .defaultSize(width: 760, height: 460)
        .windowStyle(.hiddenTitleBar)
        .windowBackgroundDragBehavior(.enabled)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.suppressed)

        Window("Simulators", id: "simulators") {
            SimulatorsView()
        }
        .defaultSize(width: 760, height: 480)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.suppressed)

        Settings {
            SettingsWindow()
                .environment(shortcutStore)
        }
        .defaultSize(width: 715, height: 560)
    }

    private var installWindowActions: Bool {
        let actions = WindowActions.shared
        actions.open = { url in openWindow(value: url) }
        actions.welcome = { openWindow(id: "welcome") }
        actions.dismissWelcome = { dismissWindow(id: "welcome") }
        actions.simulators = { openWindow(id: "simulators") }
        ExternalOpener.shared.flush()
        return true
    }
}

struct WorkspaceControllerFocusKey: FocusedValueKey {
    typealias Value = WorkspaceController
}

extension FocusedValues {
    var workspaceController: WorkspaceController? {
        get { self[WorkspaceControllerFocusKey.self] }
        set { self[WorkspaceControllerFocusKey.self] = newValue }
    }
}
