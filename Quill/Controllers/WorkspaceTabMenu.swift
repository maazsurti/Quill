import AppKit

@MainActor
extension WorkspaceController {
    func tabMenu(for document: OpenDocument) -> TabMenu {
        TabMenu(items: [
            TabMenuItem(action: isPinned(document) ? .unpin : .pin, isEnabled: true),
            nil,
            TabMenuItem(action: .close, isEnabled: true),
            TabMenuItem(action: .closeOthers, isEnabled: !otherClosableDocuments(than: document).isEmpty),
            TabMenuItem(action: .closeToRight, isEnabled: !closableDocuments(toRightOf: document).isEmpty),
            TabMenuItem(action: .closeAll, isEnabled: canCloseAllTabs),
            nil,
            TabMenuItem(action: .showInFinder, isEnabled: true),
            TabMenuItem(action: .showInProjectNavigator, isEnabled: true),
            TabMenuItem(action: .openWithExternalEditor, isEnabled: true),
            nil,
            TabMenuItem(action: .copyPath, isEnabled: true),
            TabMenuItem(action: .copyRelativePath, isEnabled: true),
        ])
    }

    var tabStripMenu: TabMenu {
        TabMenu(items: [
            TabMenuItem(action: .closeAll, isEnabled: canCloseAllTabs),
            TabMenuItem(action: .reopenClosed, isEnabled: canReopenClosedTab),
        ])
    }

    func perform(_ action: TabMenuAction, on document: OpenDocument) {
        switch action {
        case .pin:
            pin(document)
        case .unpin:
            unpin(document)
        case .close:
            requestClose(document)
        case .closeOthers:
            closeOtherDocuments(than: document)
        case .closeToRight:
            closeDocuments(toRightOf: document)
        case .closeAll:
            closeAllDocuments()
        case .showInFinder:
            NSWorkspace.shared.activateFileViewerSelecting([document.url])
        case .showInProjectNavigator:
            revealInProjectNavigator(document)
        case .openWithExternalEditor:
            if !NSWorkspace.shared.open(document.url) {
                status = "Couldn't open \(document.url.lastPathComponent)"
            }
        case .copyPath:
            copyToPasteboard(document.url.path)
        case .copyRelativePath:
            copyToPasteboard(FileTree.relativePath(from: rootURL, to: document.url))
        case .reopenClosed:
            reopenClosedTab()
        }
    }

    func copyToPasteboard(_ text: String, successMessage: String = "Copied path") {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        if pasteboard.setString(text, forType: .string) {
            status = successMessage
        } else {
            status = "Couldn't copy"
        }
    }
}
