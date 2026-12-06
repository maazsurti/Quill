import AppKit
import CodeEditSourceEditor
import CodeEditTextView
import LanguageServerProtocol

@MainActor
enum QuickHelp {
    private static var popover: NSPopover?
    private static var hoverPopover: NSPopover?

    static func show(document: OpenDocument, service: LanguageServerService, editor: EditorHandle) {
        guard let controller = editor.controller,
              let textView = controller.textView,
              let selection = textView.selectionManager.textSelections.first else { return }
        let offset = selection.range.location
        let text = textView.string
        let starts = PositionMap.lineStarts(in: text)
        let position = PositionMap.position(of: offset, starts: starts)

        let caret = textView.layoutManager.rectForOffset(min(offset, max(0, text.utf16.count - 1))) ?? .zero
        let anchor = caret.offsetBy(dx: 0, dy: -6)

        Task {
            guard let hover = await service.hoverWhenReady(url: document.url, position: position, timeout: .seconds(3)),
                  textView.window != nil else {
                NSSound.beep()
                return
            }
            guard let popover = makePopover(markdown: markdown(from: hover), controller: controller, behavior: .transient) else { return }
            Self.popover?.close()
            popover.show(relativeTo: anchor, of: textView, preferredEdge: .maxY)
            Self.popover = popover
        }
    }

    static var isHoverVisible: Bool {
        hoverPopover?.isShown == true
    }

#if QUILL_AUTOMATION
    static var isShown: Bool {
        popover?.isShown == true
    }
#endif

    static var hoverFrame: NSRect? {
        guard let popover = hoverPopover, popover.isShown,
              let window = popover.contentViewController?.view.window else { return nil }
        return window.frame
    }


    static func presentHover(hover: Hover, anchor: NSRect, anchorView: NSView, controller: TextViewController) {
        guard let popover = makePopover(markdown: markdown(from: hover), controller: controller, behavior: .applicationDefined) else { return }
        closeHover()
        popover.show(relativeTo: anchor.offsetBy(dx: 0, dy: -6), of: anchorView, preferredEdge: .maxY)
        hoverPopover = popover
    }

    static func closeHover() {
        hoverPopover?.close()
        hoverPopover = nil
    }

    static func close() {
        popover?.close()
        popover = nil
    }

    private static func makePopover(
        markdown: String,
        controller: TextViewController,
        behavior: NSPopover.Behavior
    ) -> NSPopover? {
        guard let presentation = QuickHelpRenderer.presentation(for: markdown, controller: controller) else { return nil }
        let popover = NSPopover()
        popover.behavior = behavior
        popover.contentSize = presentation.size
        let content = QuickHelpContentController(presentation: presentation)
        content.preferredContentSize = presentation.size
        popover.contentViewController = content
        popover.contentSize = presentation.size
        return popover
    }

    static func markdown(from hover: Hover) -> String {
        switch hover.contents {
        case .optionA(let marked):
            switch marked {
            case .optionA(let value):
                return value
            case .optionB(let pair):
                return fenced(pair.value, language: pair.language.rawValue)
            }
        case .optionB(let values):
            return values.map { value in
                switch value {
                case .optionA(let text):
                    return text
                case .optionB(let pair):
                    return fenced(pair.value, language: pair.language.rawValue)
                }
            }.joined(separator: "\n\n---\n\n")
        case .optionC(let content):
            return content.value
        }
    }

    private static func fenced(_ value: String, language: String) -> String {
        "```\(language)\n\(value)\n```"
    }
}
