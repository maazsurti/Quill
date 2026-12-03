import SwiftUI
import AppKit

struct CodeEditorView: NSViewRepresentable {
    let document: OpenDocument
    let goToLineRequest: Int
    let toggleCommentRequest: Int

    @AppStorage("editorFontSize") private var fontSize: Double = EditorFontSize.defaultEditor

    func makeCoordinator() -> Coordinator {
        Coordinator(document: document)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true

        guard let textView = scrollView.documentView as? NSTextView else { return scrollView }

        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = true
        textView.textContainerInset = NSSize(width: 4, height: 5)
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.font = CodeFont.font(size: fontSize)
        textView.textColor = .labelColor
        textView.drawsBackground = true
        textView.delegate = context.coordinator

        if let container = textView.textContainer {
            container.widthTracksTextView = false
            container.heightTracksTextView = false
            container.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            container.lineFragmentPadding = 0
        }

        scrollView.hasVerticalRuler = true
        scrollView.rulersVisible = true
        scrollView.verticalRulerView = LineNumberRulerView(textView: textView, scrollView: scrollView)

        context.coordinator.textView = textView
        context.coordinator.scrollView = scrollView
        context.coordinator.installObservers()
        context.coordinator.load(document.text)
        context.coordinator.applyPendingSelection(force: true)

        DispatchQueue.main.async {
            scrollView.contentView.scroll(to: .zero)
            scrollView.reflectScrolledClipView(scrollView.contentView)
            textView.window?.makeFirstResponder(textView)
        }

        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.document = document
        context.coordinator.syncText(document.text)
        context.coordinator.applyPendingSelection(force: false)
        context.coordinator.applyFont(size: fontSize)
        context.coordinator.handleRequests(
            goToLine: goToLineRequest,
            toggleComment: toggleCommentRequest
        )
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        coordinator.removeObservers()
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var document: OpenDocument
        weak var textView: NSTextView?
        weak var scrollView: NSScrollView?
        private var lastSelectionToken: UUID?
        private var isApplyingText = false
        private var handledGoToLine = 0
        private var handledToggleComment = 0
        private var appliedFontSize: Double = EditorFontSize.defaultEditor
        private var observerTokens: [NSObjectProtocol] = []

        init(document: OpenDocument) {
            self.document = document
        }

        func installObservers() {
            guard observerTokens.isEmpty else { return }
            let center = NotificationCenter.default
            if let clip = scrollView?.contentView {
                clip.postsBoundsChangedNotifications = true
                observerTokens.append(center.addObserver(
                    forName: NSView.boundsDidChangeNotification,
                    object: clip,
                    queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.scrollView?.verticalRulerView?.needsDisplay = true
                    }
                })
            }
            observerTokens.append(center.addObserver(
                forName: NSText.didChangeNotification,
                object: textView,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.scrollView?.verticalRulerView?.needsDisplay = true
                }
            })
        }

        func removeObservers() {
            for token in observerTokens {
                NotificationCenter.default.removeObserver(token)
            }
            observerTokens.removeAll()
        }

        func load(_ text: String) {
            guard let textView else { return }
            isApplyingText = true
            textView.string = text
            SyntaxHighlighter.highlightAll(in: textView, isSwift: document.isSwift)
            textView.setSelectedRange(NSRange(location: 0, length: 0))
            isApplyingText = false
            scrollView?.verticalRulerView?.needsDisplay = true
        }

        func syncText(_ text: String) {
            guard let textView, textView.string != text else { return }
            let range = textView.selectedRange()
            isApplyingText = true
            textView.string = text
            SyntaxHighlighter.highlightAll(in: textView, isSwift: document.isSwift)
            let length = (text as NSString).length
            textView.setSelectedRange(NSRange(location: min(range.location, length), length: 0))
            isApplyingText = false
            scrollView?.verticalRulerView?.needsDisplay = true
        }

        func applyPendingSelection(force: Bool) {
            guard let pending = document.pendingSelection,
                  force || pending.token != lastSelectionToken
            else { return }
            lastSelectionToken = pending.token
            jump(toLine: pending.line, column: pending.column)
        }

        func applyFont(size: Double) {
            guard let textView, size != appliedFontSize else { return }
            appliedFontSize = size
            textView.font = CodeFont.font(size: size)
            scrollView?.verticalRulerView?.needsDisplay = true
        }

        func handleRequests(goToLine: Int, toggleComment: Int) {
            if goToLine != handledGoToLine {
                handledGoToLine = goToLine
                presentGoToLine()
            }
            if toggleComment != handledToggleComment {
                handledToggleComment = toggleComment
                performToggleComment()
            }
        }

        private func presentGoToLine() {
            guard let textView, let window = textView.window else { return }
            let alert = NSAlert()
            alert.messageText = "Go to Line"
            alert.informativeText = "Type a line number to jump to."
            alert.addButton(withTitle: "Go")
            alert.addButton(withTitle: "Cancel")
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
            field.placeholderString = "Line"
            alert.accessoryView = field
            alert.window.initialFirstResponder = field
            let lineCount = textView.string.split(separator: "\n", omittingEmptySubsequences: false).count
            alert.beginSheetModal(for: window) { [weak self] response in
                guard response == .alertFirstButtonReturn else { return }
                MainActor.assumeIsolated {
                    let trimmed = field.stringValue.trimmingCharacters(in: .whitespaces)
                    guard let value = Int(trimmed), value > 0 else { return }
                    self?.jump(toLine: min(value, lineCount), column: 1)
                }
            }
        }

        private func performToggleComment() {
            guard let textView,
                  let edit = LineComments.toggle(in: textView.string, selectedRange: textView.selectedRange())
            else { return }
            let undo = textView.undoManager
            undo?.beginUndoGrouping()
            guard textView.shouldChangeText(in: edit.range, replacementString: edit.replacement) else {
                undo?.endUndoGrouping()
                return
            }
            textView.textStorage?.replaceCharacters(in: edit.range, with: edit.replacement)
            textView.didChangeText()
            undo?.endUndoGrouping()
            if let storage = textView.textStorage {
                let start = min(edit.range.location, storage.length)
                textView.setSelectedRange(NSRange(location: start, length: 0))
            }
            textView.scrollRangeToVisible(edit.range)
        }

        func textDidChange(_ notification: Notification) {
            guard let textView, !isApplyingText else { return }
            document.text = textView.string
            SyntaxHighlighter.highlightEditedRange(in: textView, isSwift: document.isSwift)
            scrollView?.verticalRulerView?.needsDisplay = true
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertTab(_:)):
                replaceSelection(in: textView, with: "    ")
                return true
            case #selector(NSResponder.insertNewline(_:)):
                insertIndentedNewline(in: textView)
                return true
            default:
                return false
            }
        }

        private func replaceSelection(in textView: NSTextView, with replacement: String) {
            let range = textView.selectedRange()
            guard textView.shouldChangeText(in: range, replacementString: replacement) else { return }
            textView.textStorage?.replaceCharacters(in: range, with: replacement)
            textView.didChangeText()
            textView.setSelectedRange(NSRange(location: range.location + (replacement as NSString).length, length: 0))
        }

        private func insertIndentedNewline(in textView: NSTextView) {
            let text = textView.string as NSString
            let location = min(textView.selectedRange().location, text.length)
            let lineRange = text.lineRange(for: NSRange(location: location, length: 0))
            let prefixRange = NSRange(location: lineRange.location, length: max(0, location - lineRange.location))
            let prefix = text.substring(with: prefixRange)
            let leading = String(prefix.prefix { $0 == " " || $0 == "\t" })
            let trimmed = prefix.trimmingCharacters(in: .whitespaces)
            let extra = trimmed.hasSuffix("{") ? "    " : ""
            replaceSelection(in: textView, with: "\n" + leading + extra)
        }

        private func jump(toLine line: Int, column: Int) {
            guard let textView else { return }
            let text = textView.string as NSString
            var currentLine = 1
            var lineStart = 0
            var index = 0
            while index < text.length && currentLine < line {
                if text.character(at: index) == 0x0A {
                    currentLine += 1
                    lineStart = index + 1
                }
                index += 1
            }
            let lineRange = text.lineRange(for: NSRange(location: min(lineStart, text.length), length: 0))
            let contentRange = NSRange(location: lineRange.location, length: max(0, lineRange.length - 1))

            textView.setSelectedRange(contentRange)
            textView.scrollRangeToVisible(lineRange)
            center(range: lineRange, in: textView)

            if let window = textView.window {
                window.makeFirstResponder(textView)
            }
            _ = column
        }

        private func center(range: NSRange, in textView: NSTextView) {
            guard let scrollView,
                  let layoutManager = textView.layoutManager,
                  let container = textView.textContainer
            else { return }
            layoutManager.ensureLayout(for: container)
            let glyphRange = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            let rect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: container)
            let clip = scrollView.contentView
            let targetY = max(0, rect.midY + textView.textContainerInset.height - clip.bounds.height / 2)
            clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: targetY))
            scrollView.reflectScrolledClipView(clip)
        }
    }
}

enum CodeFont {
    @MainActor static func font(size: Double) -> NSFont {
        NSFont.monospacedSystemFont(ofSize: CGFloat(EditorFontSize.clamp(size)), weight: .regular)
    }
}

final class LineNumberRulerView: NSRulerView {
    private weak var textView: NSTextView?
    private static let attributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
        .foregroundColor: NSColor.secondaryLabelColor,
    ]

    init(textView: NSTextView, scrollView: NSScrollView) {
        self.textView = textView
        super.init(scrollView: scrollView, orientation: .verticalRuler)
        clientView = textView
        ruleThickness = 40
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var isFlipped: Bool { true }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let textView,
              let layoutManager = textView.layoutManager,
              let container = textView.textContainer,
              let clip = scrollView?.contentView
        else { return }

        NSColor.textBackgroundColor.setFill()
        bounds.fill()
        NSColor.separatorColor.setFill()
        NSRect(x: bounds.maxX - 1, y: 0, width: 1, height: bounds.height).fill()

        let visibleRect = clip.bounds.offsetBy(dx: 0, dy: -textView.textContainerInset.height)
        let glyphRange = layoutManager.glyphRange(forBoundingRect: visibleRect, in: container)
        var lineNumber = 1

        layoutManager.enumerateLineFragments(forGlyphRange: glyphRange) { _, usedRect, _, _, _ in
            let label = "\(lineNumber)" as NSString
            let size = label.size(withAttributes: Self.attributes)
            let y = usedRect.minY + textView.textContainerInset.height - clip.bounds.origin.y
                + (usedRect.height - size.height) / 2
            label.draw(
                at: NSPoint(x: self.ruleThickness - size.width - 8, y: y),
                withAttributes: Self.attributes
            )
            lineNumber += 1
        }
    }
}
