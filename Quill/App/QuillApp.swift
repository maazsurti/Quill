import SwiftUI

@main
struct QuillApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var appModel = AppModel()
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some Scene {
        let _ = installWindowActions
        WindowGroup("Quill", for: URL.self) { $projectURL in
            if let projectURL {
                ProjectWindow(url: projectURL)
                    .environment(appModel)
            }
        }
        .defaultSize(width: 1280, height: 800)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.suppressed)
        .handlesExternalEvents(matching: [])
        .commands {
            QuillCommands(appModel: appModel)
        }

        Window("Welcome", id: "welcome") {
            WelcomeWindow()
                .environment(appModel)
        }
        .defaultSize(width: 720, height: 460)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.suppressed)
    }

    private var installWindowActions: Bool {
        let actions = WindowActions.shared
        actions.open = { url in openWindow(value: url) }
        actions.welcome = { openWindow(id: "welcome") }
        actions.dismissWelcome = { dismissWindow(id: "welcome") }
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

struct QuillCommands: Commands {
    let appModel: AppModel

    @FocusedValue(\.workspaceController) private var controller

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Project…") {
                appModel.requestNewProject()
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])

            Button("Open…") {
                guard let url = ProjectPanel.chooseProject() else { return }
                ExternalOpener.shared.open(url)
            }
            .keyboardShortcut("o")
        }

        CommandGroup(replacing: .saveItem) {
            Button("Save") {
                _ = controller?.saveActiveDocument()
            }
            .keyboardShortcut("s")
            .disabled(controller?.activeDocument == nil)

            Button("Close Tab") {
                if let controller, controller.activeDocument != nil {
                    controller.closeActiveDocument()
                } else {
                    NSApp.keyWindow?.performClose(nil)
                }
            }
            .keyboardShortcut("w")
        }

        CommandMenu("Product") {
            Button("Build") { controller?.startBuild() }
                .keyboardShortcut("b")
                .disabled(controller == nil)

            Button("Run") { controller?.startRun() }
                .keyboardShortcut("r")
                .disabled(controller == nil)

            Button("Stop") { controller?.stop() }
                .keyboardShortcut(".", modifiers: [.command])
                .disabled(controller?.isBuilding != true && controller?.isRunning != true)
        }

        CommandGroup(after: .toolbar) {
            Button("Show Terminal") {
                controller?.showTerminal()
            }
            .keyboardShortcut("`", modifiers: [.control])
            .disabled(controller == nil)

            Button("Show/Hide Console") {
                controller?.isConsoleVisible.toggle()
            }
            .keyboardShortcut("y", modifiers: [.command, .shift])
            .disabled(controller == nil)
        }
    }
}
