import AppKit
import CodeEditSourceEditor
import CodeEditTextView
import LanguageServerProtocol
import SwiftUI

@MainActor
enum QuickHelp {
    private static var popover: NSPopover?

    static func show(document: OpenDocument, service: LanguageServerService, editor: EditorHandle) {
        guard let controller = editor.controller,
              let textView = controller.textView,
              let selection = textView.selectionManager.textSelections.first else { return }
        let offset = selection.range.location
        let text = textView.string
        let starts = PositionMap.lineStarts(in: text)
        let position = PositionMap.position(of: offset, starts: starts)

        guard let window = textView.window else { return }
        let caret = textView.layoutManager.rectForOffset(min(offset, max(0, text.utf16.count - 1))) ?? .zero
        let rect = window.convertToScreen(textView.convert(caret, to: nil))

        Task {
            guard let hover = await service.hover(url: document.url, position: position) else {
                NSSound.beep()
                return
            }
            present(hover: hover, anchor: rect, anchorView: textView, font: controller.font)
        }
    }

    static func present(hover: Hover, anchor: NSRect, anchorView: NSView, font: NSFont) {
        popover?.close()
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(
            rootView: QuickHelpView(markdown: markdown(from: hover), font: font)
        )
        popover.show(relativeTo: anchorView.convert(anchor, from: nil).offsetBy(dx: 0, dy: -6), of: anchorView, preferredEdge: .maxY)
        Self.popover = popover
    }

    static func close() {
        popover?.close()
        popover = nil
    }

    static func markdown(from hover: Hover) -> String {
        switch hover.contents {
        case .optionA(let marked):
            return marked.value
        case .optionB(let values):
            return values.map(\.value).joined(separator: "\n\n---\n\n")
        case .optionC(let content):
            return content.value
        }
    }
}

struct QuickHelpView: View {
    let markdown: String
    let font: NSFont

    var body: some View {
        ScrollView {
            Text(attributed)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
        }
        .frame(width: 420, height: min(360, 80 + CGFloat(lines * 22)))
    }

    private var lines: Int {
        min(12, max(3, markdown.split(separator: "\n").count))
    }

    private var attributed: AttributedString {
        var result = (try? AttributedString(
            markdown: markdown,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(markdown)
        for run in result.runs where run.inlinePresentationIntent == .code {
            result[run.range].font = Font(font)
        }
        return result
    }
}
