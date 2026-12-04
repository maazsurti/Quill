import AppKit
import CodeEditSourceEditor
import CodeEditTextView

@MainActor
final class EditorProbe {
    private weak var box: EditorControllerBox?
    private var url: URL?

    var activeURL: URL? { url }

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
