import SwiftUI

enum ShortcutGroup: String, CaseIterable, Identifiable, Sendable {
    case file
    case edit
    case navigate
    case product
    case view
    case editor

    var id: String { rawValue }

    var title: String {
        switch self {
        case .file: "File"
        case .edit: "Edit"
        case .navigate: "Navigate"
        case .product: "Product"
        case .view: "View"
        case .editor: "Editor"
        }
    }
}

enum ShortcutAction: String, CaseIterable, Identifiable, Sendable {
    case newWindow
    case newProject
    case simulators
    case newTab
    case open
    case openQuickly
    case save
    case saveAll
    case closeTab
    case closeOtherTabs
    case reopenClosedTab
    case nextTab
    case previousTab
    case goBack
    case goForward
    case showDocumentItems
    case build
    case run
    case runWithoutBuilding
    case slice
    case test
    case stop
    case cleanBuildFolder
    case signing
    case showTerminal
    case toggleConsole
    case toggleInspector
    case activateConsole
    case clearConsole
    case navigatorFiles
    case navigatorIssues
    case navigatorChanges
    case navigatorHistory
    case toggleNavigator
    case goToLine
    case toggleComment
    case quickHelp
    case authors
    case findReferences
    case fontBigger
    case fontSmaller
    case fontReset

    var id: String { rawValue }

    var title: String {
        switch self {
        case .newWindow: "New Window"
        case .newProject: "New Project…"
        case .simulators: "Simulators"
        case .newTab: "New Tab"
        case .open: "Open…"
        case .openQuickly: "Open Quickly…"
        case .save: "Save"
        case .saveAll: "Save All"
        case .closeTab: "Close Tab"
        case .closeOtherTabs: "Close Other Tabs"
        case .reopenClosedTab: "Reopen Closed Tab"
        case .nextTab: "Show Next Tab"
        case .previousTab: "Show Previous Tab"
        case .goBack: "Go Back"
        case .goForward: "Go Forward"
        case .showDocumentItems: "Show Document Items"
        case .build: "Build"
        case .run: "Run"
        case .runWithoutBuilding: "Run Without Building"
        case .slice: "Slice Active File"
        case .test: "Test"
        case .stop: "Stop"
        case .cleanBuildFolder: "Clean Build Folder"
        case .signing: "Signing…"
        case .showTerminal: "Show Terminal"
        case .toggleConsole: "Show/Hide Console"
        case .toggleInspector: "Show/Hide Inspector"
        case .activateConsole: "Activate Console"
        case .clearConsole: "Clear Console"
        case .navigatorFiles: "Files"
        case .navigatorIssues: "Issues"
        case .navigatorChanges: "Changes"
        case .navigatorHistory: "History"
        case .toggleNavigator: "Show/Hide Navigator"
        case .goToLine: "Go to Line…"
        case .toggleComment: "Toggle Comment"
        case .quickHelp: "Show Quick Help"
        case .authors: "Authors"
        case .findReferences: "Find Selected Symbol in Workspace"
        case .fontBigger: "Bigger"
        case .fontSmaller: "Smaller"
        case .fontReset: "Actual Size"
        }
    }

    var group: ShortcutGroup {
        switch self {
        case .newWindow, .newProject, .newTab, .open, .openQuickly, .save, .saveAll, .closeTab, .closeOtherTabs,
             .reopenClosedTab:
            .file
        case .simulators:
            .view
        case .nextTab:
            .navigate
        case .previousTab:
            .navigate
        case .goBack:
            .navigate
        case .goForward:
            .navigate
        case .showDocumentItems:
            .navigate
        case .build, .run, .runWithoutBuilding, .slice, .test, .stop, .cleanBuildFolder, .signing:
            .product
        case .showTerminal, .toggleConsole, .toggleInspector, .activateConsole, .clearConsole,
             .fontBigger, .fontSmaller, .fontReset:
            .view
        case .navigatorFiles, .navigatorIssues, .navigatorChanges, .navigatorHistory,
             .toggleNavigator, .goToLine, .findReferences:
            .navigate
        case .toggleComment, .quickHelp, .authors:
            .editor
        }
    }

    var defaultShortcut: ShortcutCombo? {
        switch self {
        case .newWindow: ShortcutCombo(key: "n", modifiers: [.command])
        case .newProject: ShortcutCombo(key: "n", modifiers: [.command, .shift])
        case .simulators: ShortcutCombo(key: "2", modifiers: [.command, .shift])
        case .newTab: ShortcutCombo(key: "t", modifiers: [.command])
        case .open: ShortcutCombo(key: "o", modifiers: [.command])
        case .openQuickly: ShortcutCombo(key: "o", modifiers: [.command, .shift])
        case .save: ShortcutCombo(key: "s", modifiers: [.command])
        case .saveAll: ShortcutCombo(key: "s", modifiers: [.command, .option])
        case .closeTab: ShortcutCombo(key: "w", modifiers: [.command])
        case .closeOtherTabs: ShortcutCombo(key: "w", modifiers: [.command, .option])
        case .reopenClosedTab: ShortcutCombo(key: "t", modifiers: [.command, .shift])
        case .nextTab: ShortcutCombo(key: "]", modifiers: [.command, .shift])
        case .previousTab: ShortcutCombo(key: "[", modifiers: [.command, .shift])
        case .goBack: ShortcutCombo(key: "leftArrow", modifiers: [.control, .command])
        case .goForward: ShortcutCombo(key: "rightArrow", modifiers: [.control, .command])
        case .showDocumentItems: ShortcutCombo(key: "6", modifiers: [.control])
        case .build: ShortcutCombo(key: "b", modifiers: [.command])
        case .run: ShortcutCombo(key: "r", modifiers: [.command])
        case .runWithoutBuilding: ShortcutCombo(key: "r", modifiers: [.command, .control])
        case .slice: ShortcutCombo(key: "p", modifiers: [.command, .option])
        case .test: ShortcutCombo(key: "u", modifiers: [.command])
        case .stop: ShortcutCombo(key: ".", modifiers: [.command])
        case .cleanBuildFolder: ShortcutCombo(key: "k", modifiers: [.command, .shift])
        case .signing: nil
        case .showTerminal: ShortcutCombo(key: "`", modifiers: [.control])
        case .toggleConsole: ShortcutCombo(key: "y", modifiers: [.command, .shift])
        case .toggleInspector: ShortcutCombo(key: "0", modifiers: [.command, .option])
        case .activateConsole: ShortcutCombo(key: "c", modifiers: [.command, .shift])
        case .clearConsole: ShortcutCombo(key: "k", modifiers: [.command])
        case .navigatorFiles: ShortcutCombo(key: "1", modifiers: [.command])
        case .navigatorIssues: ShortcutCombo(key: "2", modifiers: [.command])
        case .navigatorChanges: ShortcutCombo(key: "3", modifiers: [.command])
        case .navigatorHistory: ShortcutCombo(key: "4", modifiers: [.command])
        case .toggleNavigator: ShortcutCombo(key: "0", modifiers: [.command])
        case .goToLine: ShortcutCombo(key: "l", modifiers: [.command])
        case .toggleComment: ShortcutCombo(key: "/", modifiers: [.command])
        case .quickHelp: ShortcutCombo(key: "?", modifiers: [.command, .control])
        case .authors: ShortcutCombo(key: "a", modifiers: [.command, .control, .shift])
        case .findReferences: ShortcutCombo(key: "f", modifiers: [.command, .control, .shift])
        case .fontBigger: ShortcutCombo(key: "+", modifiers: [.command])
        case .fontSmaller: ShortcutCombo(key: "-", modifiers: [.command])
        case .fontReset: ShortcutCombo(key: "0", modifiers: [.command, .control])
        }
    }
}
