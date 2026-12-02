import SwiftUI

@main
struct QuillApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var appModel = AppModel()

    var body: some Scene {
        WindowGroup(for: URL.self) { $projectURL in
            Group {
                if let projectURL {
                    ProjectWindow(url: projectURL)
                } else {
                    WelcomeWindow()
                }
            }
            .environment(appModel)
        }
        .defaultSize(width: 720, height: 460)
        .commands {
            QuillCommands(appModel: appModel)
        }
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
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Project…") {
                appModel.requestNewProject()
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])

            Button("Open…") {
                guard let url = ProjectPanel.chooseProject() else { return }
                openWindow(value: url)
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
            Button("Show/Hide Console") {
                controller?.isConsoleVisible.toggle()
            }
            .keyboardShortcut("y", modifiers: [.command, .shift])
            .disabled(controller == nil)
        }
    }
}
