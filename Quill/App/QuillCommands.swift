import AppKit
import SwiftUI

struct QuillCommands: Commands {
    let appModel: AppModel
    let shortcuts: ShortcutStore

    @AppStorage(AppAppearance.storageKey) private var appearance: AppAppearance = .system
    @FocusedValue(\.workspaceController) private var controller

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About Quill") {
                AboutPanel.show()
            }
        }

        CommandGroup(replacing: .help) {
            Button("Acknowledgements") {
                SettingsNavigation.open(.acknowledgements)
            }
        }

        CommandGroup(replacing: .newItem) {
            Button("New Window") {
                WindowActions.shared.welcome?()
            }
            .keyboardShortcut(shortcuts.shortcut(for: .newWindow))

            Button("New Project…") {
                appModel.requestNewProject()
            }
            .keyboardShortcut(shortcuts.shortcut(for: .newProject))

            Button("New Tab") {
                controller?.openFinder()
            }
            .keyboardShortcut(shortcuts.shortcut(for: .newTab))
            .disabled(controller == nil)

            Button("Open…") {
                guard let url = ProjectPanel.chooseProject() else { return }
                ExternalOpener.shared.open(url)
            }
            .keyboardShortcut(shortcuts.shortcut(for: .open))

            Button("Open Quickly…") {
                controller?.openFinder()
            }
            .keyboardShortcut(shortcuts.shortcut(for: .openQuickly))
            .disabled(controller == nil)
        }

        CommandGroup(replacing: .saveItem) {
            Button("Save") {
                controller?.saveActiveDocument()
            }
            .keyboardShortcut(shortcuts.shortcut(for: .save))
            .disabled(controller?.activeDocument == nil)

            Button("Save All") {
                controller?.saveAllDocuments()
            }
            .keyboardShortcut(shortcuts.shortcut(for: .saveAll))
            .disabled(controller?.documents.isEmpty ?? true)

            Button("Close Tab") {
                if let controller, controller.closeActiveTab() {
                    return
                }
                NSApp.keyWindow?.performClose(nil)
            }
            .keyboardShortcut(shortcuts.shortcut(for: .closeTab))

            Button("Close Other Tabs") {
                controller?.closeOtherDocuments()
            }
            .keyboardShortcut(shortcuts.shortcut(for: .closeOtherTabs))
            .disabled(controller?.canCloseOtherTabs != true)

            Button("Close Tabs to the Right") {
                guard let controller, let document = controller.activeDocument else { return }
                controller.closeDocuments(toRightOf: document)
            }
            .disabled(controller?.canCloseTabsToRight != true)

            Button("Close All Tabs") {
                controller?.closeAllDocuments()
            }
            .disabled(controller?.canCloseAllTabs != true)

            Button("Reopen Closed Tab") {
                controller?.reopenClosedTab()
            }
            .keyboardShortcut(shortcuts.shortcut(for: .reopenClosedTab))
            .disabled(controller?.canReopenClosedTab != true)

            Divider()

            Button(controller?.pinMenuTitle ?? "Pin Tab") {
                guard let controller, let document = controller.activeDocument else { return }
                controller.togglePin(document)
            }
            .disabled(controller?.activeDocument == nil)
        }

        CommandGroup(after: .pasteboard) {
            Divider()

            Menu("Find") {
                Button("Find…") { sendAction(#selector(NSTextView.performFindPanelAction(_:)), tag: 1) }
                    .keyboardShortcut("f")
                    .disabled(controller?.activeDocument == nil)

                Button("Find Next") { sendAction(#selector(NSTextView.performFindPanelAction(_:)), tag: 2) }
                    .keyboardShortcut("g")
                    .disabled(controller?.activeDocument == nil)

                Button("Find Previous") {
                    sendAction(#selector(NSTextView.performFindPanelAction(_:)), tag: 3)
                }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(controller?.activeDocument == nil)

                Divider()

                Button("Replace…") { sendAction(#selector(NSTextView.performFindPanelAction(_:)), tag: 12) }
                    .keyboardShortcut("f", modifiers: [.command, .option])
                    .disabled(controller?.activeDocument == nil)

                Divider()

                Button("Find Selected Symbol in Workspace") {
                    controller?.requestFindReferences()
                }
                .keyboardShortcut(shortcuts.shortcut(for: .findReferences))
                .disabled(controller?.activeDocument?.isReadable != true)
            }

            Button("Go to Line…") {
                controller?.requestGoToLine()
            }
            .keyboardShortcut(shortcuts.shortcut(for: .goToLine))
            .disabled(controller?.activeDocument == nil)

            Button("Toggle Comment") {
                controller?.requestToggleComment()
            }
            .keyboardShortcut(shortcuts.shortcut(for: .toggleComment))
            .disabled(controller?.activeDocument == nil)

            Button("Show Quick Help") {
                controller?.requestQuickHelp()
            }
            .keyboardShortcut(shortcuts.shortcut(for: .quickHelp))
            .disabled(controller?.activeDocument == nil)
        }

        CommandMenu("Navigator") {
            Button("Open") { controller?.navigator.open() }
                .disabled(navigatorUnavailable)

            Button("Open in New Tab") { controller?.navigator.openInNewTab() }
                .disabled(navigatorUnavailable)

            Divider()

            Button("New File…") { controller?.navigator.newFile() }
                .disabled(navigatorUnavailable)

            Button("New Folder…") { controller?.navigator.newFolder() }
                .disabled(navigatorUnavailable)

            Divider()

            Button("Rename") { controller?.navigator.rename() }
                .keyboardShortcut(.return, modifiers: [])
                .disabled(navigatorUnavailable)

            Button("Duplicate") { controller?.navigator.duplicate() }
                .keyboardShortcut("d")
                .disabled(navigatorUnavailable)

            Button("Move to Trash") { controller?.navigator.moveToTrash() }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(navigatorUnavailable)

            Divider()

            Button("Reveal in Finder") { controller?.navigator.revealInFinder() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(navigatorUnavailable)

            Button("Show in Finder") { controller?.navigator.showInFinder() }
                .disabled(navigatorUnavailable)

            Button("Copy Path") { controller?.navigator.copyPath() }
                .keyboardShortcut("c", modifiers: [.command, .option])
                .disabled(navigatorUnavailable)

            Button("Copy Name") { controller?.navigator.copyName() }
                .disabled(navigatorUnavailable)

            Divider()

            Button(controller?.navigator.undoActionName.isEmpty == false ? "Undo \(controller!.navigator.undoActionName)" : "Undo") {
                controller?.navigator.undo()
            }
            .disabled(controller?.navigator.canUndo != true)

            Button(controller?.navigator.redoActionName.isEmpty == false ? "Redo \(controller!.navigator.redoActionName)" : "Redo") {
                controller?.navigator.redo()
            }
            .disabled(controller?.navigator.canRedo != true)

            Divider()

            Button("Refresh Files") { controller?.refreshFileTree() }
                .disabled(controller == nil)
        }

        CommandMenu("Navigate") {
            Button("Files") { controller?.select(sidebar: .files) }
                .keyboardShortcut(shortcuts.shortcut(for: .navigatorFiles))
                .disabled(controller == nil)

            Button("Issues") { controller?.select(sidebar: .issues) }
                .keyboardShortcut(shortcuts.shortcut(for: .navigatorIssues))
                .disabled(controller == nil)

            Button("Changes") { controller?.select(sidebar: .changes) }
                .keyboardShortcut(shortcuts.shortcut(for: .navigatorChanges))
                .disabled(controller == nil)

            Button("History") { controller?.select(sidebar: .history) }
                .keyboardShortcut(shortcuts.shortcut(for: .navigatorHistory))
                .disabled(controller == nil)

            Divider()

            Button("Show/Hide Navigator") { controller?.toggleNavigator() }
                .keyboardShortcut(shortcuts.shortcut(for: .toggleNavigator))
                .disabled(controller == nil)

            Divider()

            Button("Show Next Tab") { controller?.cycleTab(forward: true) }
                .keyboardShortcut(shortcuts.shortcut(for: .nextTab))
                .disabled((controller?.documents.count ?? 0) < 2)

            Button("Show Previous Tab") { controller?.cycleTab(forward: false) }
                .keyboardShortcut(shortcuts.shortcut(for: .previousTab))
                .disabled((controller?.documents.count ?? 0) < 2)

            TabSelectionMenu(controller: controller)

            Divider()

            Button("Go Back") { controller?.goBack() }
                .keyboardShortcut(shortcuts.shortcut(for: .goBack))
                .disabled(controller?.canGoBack != true)

            Button("Go Forward") { controller?.goForward() }
                .keyboardShortcut(shortcuts.shortcut(for: .goForward))
                .disabled(controller?.canGoForward != true)

            Divider()

            Button("Show Document Items") {
                guard let controller else { return }
                controller.inspectorTab = .symbols
                controller.isInspectorVisible = true
            }
            .keyboardShortcut(shortcuts.shortcut(for: .showDocumentItems))
            .disabled(controller?.activeDocument?.isReadable != true)

            Divider()

            Button("Jump to Definition") {
                controller?.requestJumpToDefinition()
            }
            .keyboardShortcut("j", modifiers: [.command, .control])
            .disabled(controller?.activeDocument?.isReadable != true)

            Button("Show Issue Detail") {
                controller?.showIssueDetail()
            }
            .keyboardShortcut("i", modifiers: [.command, .control])
            .disabled(controller?.activeDocument?.isReadable != true)
        }

        CommandGroup(after: .windowArrangement) {
            Button("Simulators") {
                WindowActions.shared.simulators?()
            }
            .keyboardShortcut(shortcuts.shortcut(for: .simulators))
        }

        CommandMenu("Editor") {
            Button("Authors") {
                controller?.toggleAuthors()
            }
            .keyboardShortcut(shortcuts.shortcut(for: .authors))
            .disabled(controller?.activeDocument?.isReadable != true)
        }

        CommandMenu("Product") {
            Button("Build") { controller?.startBuild() }
                .keyboardShortcut(shortcuts.shortcut(for: .build))
                .disabled(controller == nil)

            Button("Run") { controller?.startRun() }
                .keyboardShortcut(shortcuts.shortcut(for: .run))
                .disabled(controller == nil)

            Button("Run Without Building") { controller?.startRunWithoutBuilding() }
                .keyboardShortcut(shortcuts.shortcut(for: .runWithoutBuilding))
                .disabled(controller == nil || controller?.isBusy == true)

            Button("Slice Active File") { controller?.sliceActiveFile() }
                .keyboardShortcut(shortcuts.shortcut(for: .slice))
                .disabled(controller?.activeDocument?.url.pathExtension.lowercased() != "swift")

            Button("Test") { controller?.startTest() }
                .keyboardShortcut(shortcuts.shortcut(for: .test))
                .disabled(controller == nil || controller?.isBusy == true)

            Button("Stop") { controller?.stop() }
                .keyboardShortcut(shortcuts.shortcut(for: .stop))
                .disabled(controller?.canStop != true)

            Divider()

            Button("Clean Build Folder") { controller?.startClean() }
                .keyboardShortcut(shortcuts.shortcut(for: .cleanBuildFolder))
                .disabled(controller == nil)

            Button("Signing…") { controller?.requestSigning() }
                .keyboardShortcut(shortcuts.shortcut(for: .signing))
                .disabled(controller == nil)
        }

        CommandGroup(after: .toolbar) {
            Picker("Appearance", selection: $appearance) {
                ForEach(AppAppearance.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
            .pickerStyle(.menu)
            .onChange(of: appearance) { _, option in
                option.apply()
            }

            Divider()

            Button("Show Terminal") {
                controller?.showTerminal()
            }
            .keyboardShortcut(shortcuts.shortcut(for: .showTerminal))
            .disabled(controller == nil)

            Button("Activate Console") {
                controller?.showConsole()
            }
            .keyboardShortcut(shortcuts.shortcut(for: .activateConsole))
            .disabled(controller == nil)

            Button("Show/Hide Console") {
                controller?.toggleConsole()
            }
            .keyboardShortcut(shortcuts.shortcut(for: .toggleConsole))
            .disabled(controller == nil)

            Button("Show/Hide Inspector") {
                controller?.toggleInspector()
            }
            .keyboardShortcut(shortcuts.shortcut(for: .toggleInspector))
            .disabled(controller == nil)

            Button("Clear Console") {
                controller?.clearConsole()
            }
            .keyboardShortcut(shortcuts.shortcut(for: .clearConsole))
            .disabled(controller == nil)

            Divider()

            Button("Bigger") {
                controller?.requestFontStep(.bigger)
            }
            .keyboardShortcut(shortcuts.shortcut(for: .fontBigger))
            .disabled(controller == nil)

            Button("Smaller") {
                controller?.requestFontStep(.smaller)
            }
            .keyboardShortcut(shortcuts.shortcut(for: .fontSmaller))
            .disabled(controller == nil)

            Button("Actual Size") {
                controller?.requestFontStep(.reset)
            }
            .keyboardShortcut(shortcuts.shortcut(for: .fontReset))
            .disabled(controller == nil)
        }
    }

    private var navigatorUnavailable: Bool {
        controller?.navigator.isFocused != true || controller?.navigator.selectedURL == nil
    }

    private func sendAction(_ selector: Selector, tag: Int) {
        NSApp.sendAction(selector, to: nil, from: NSNumber(value: tag))
    }
}

private struct TabSelectionMenu: View {
    let controller: WorkspaceController?

    var body: some View {
        ForEach(1...9, id: \.self) { number in
            Button("Show Tab \(number)") {
                controller?.selectTab(at: number - 1)
            }
            .keyboardShortcut(KeyEquivalent(Character("\(number)")), modifiers: [.command, .option])
            .disabled((controller?.documents.count ?? 0) < number)
        }
    }
}
