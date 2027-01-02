import AppKit
import CodeEditSourceEditor
import CodeEditTextView

@MainActor
final class EditorProbe {
    private weak var box: EditorControllerBox?
    private var url: URL?
    private(set) var definitionFlashGeneration = 0

    var activeURL: URL? { url }

    var textViewController: TextViewController? { box?.controller }

    func recordDefinitionFlash() {
        definitionFlashGeneration += 1
    }

    func attach(_ box: EditorControllerBox, url: URL) {
        self.box = box
        self.url = url.standardizedFileURL
    }

    func detach(_ box: EditorControllerBox) {
        guard self.box === box else { return }
        self.box = nil
        url = nil
    }

    func snapshot() -> EditorSnapshot? {
        guard let controller = box?.controller, let url else { return nil }
        let selection = controller.textView.selectionManager.textSelections.first?.range
        let scroll = controller.scrollView.contentView.bounds.origin
        return EditorSnapshot(url: url, selection: selection, scroll: scroll)
    }

    @discardableResult
    func select(_ range: NSRange, in url: URL) -> Bool {
        guard let controller = box?.controller, self.url == url.standardizedFileURL else { return false }
        controller.setCursorPositions([CursorPosition(range: range)], scrollToVisible: true)
        controller.textView.window?.makeFirstResponder(controller.textView)
        return true
    }

    func restore(_ restore: OpenDocument.PendingRestore, for url: URL) {
        guard let controller = box?.controller, self.url == url.standardizedFileURL else { return }
        if let selection = restore.selection, selection.location != NSNotFound {
            controller.setCursorPositions([CursorPosition(range: selection)])
        }
        if let scroll = restore.scroll {
            controller.scrollView.contentView.scroll(to: scroll)
            controller.scrollView.reflectScrolledClipView(controller.scrollView.contentView)
        }
    }
}
