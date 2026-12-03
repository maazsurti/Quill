import AppKit
import CodeEditSourceEditor
import CodeEditTextView
import Testing
import QuillLanguages

@MainActor
struct EditorBehaviorTests {
    private func makeController(
        text: String,
        language: CodeLanguage = .swift,
        fontSize: Double = 13
    ) -> TextViewController {
        TextViewController(
            string: text,
            language: language,
            configuration: SourceEditorConfiguration(
                appearance: .init(
                    theme: .quill(for: .light),
                    font: .monospacedSystemFont(ofSize: CGFloat(EditorFontSize.clamp(fontSize)), weight: .regular),
                    wrapLines: false
                ),
                behavior: .init(indentOption: .spaces(count: 4)),
                peripherals: .init(showMinimap: false, showFoldingRibbon: false)
            ),
            cursorPositions: []
        )
    }

    @Test func openingAtALineAndColumnPlacesTheCursorThere() throws {
        let text = """
        import SwiftUI

        struct Sample {
            let count = 1
            let other = 2
        }
        """
        let controller = makeController(text: text)
        controller.loadView()
        controller.setCursorPositions([CursorPosition(line: 5, column: 9)], scrollToVisible: true)
        let position = try #require(controller.cursorPositions.first)
        #expect(position.start.line == 5)
        #expect(position.start.column == 9)
        #expect(position.range.location == (text as NSString).range(of: "other").location)
    }

    @Test func openingBeyondTheLastLineClampsToAnExistingLine() {
        let clamped = EditorCursors.clamp(line: 99, column: 1, in: "one\ntwo\n")
        #expect(clamped.line == 3)
        #expect(clamped.column == 1)
    }

    @Test func openingBeyondTheEndOfALineClampsToTheLineEnd() {
        let clamped = EditorCursors.clamp(line: 2, column: 40, in: "one\ntwo\n")
        #expect(clamped.line == 2)
        #expect(clamped.column == 4)
    }

    @Test func toggleCommentUsesQuillLineComments() throws {
        let text = "let a = 1\nlet b = 2\n"
        let controller = makeController(text: text)
        controller.loadView()
        controller.setCursorPositions([CursorPosition(line: 1, column: 1)], scrollToVisible: false)
        let handle = EditorHandle(controller: controller)
        handle.toggleComment()
        #expect(controller.textView.string == "// let a = 1\nlet b = 2\n")
        handle.toggleComment()
        #expect(controller.textView.string == "let a = 1\nlet b = 2\n")
    }

    @Test func toggleCommentEditsEveryLineOfAMultiLineSelection() throws {
        let text = "one\ntwo\nthree\n"
        let controller = makeController(text: text)
        controller.loadView()
        controller.textView.selectionManager.setSelectedRanges([NSRange(location: 0, length: 13)])
        EditorHandle(controller: controller).toggleComment()
        #expect(controller.textView.string == "// one\n// two\n// three\n")
    }

    @Test func toggleCommentEditsEveryCursorLine() throws {
        let text = "one\ntwo\nthree\n"
        let controller = makeController(text: text)
        controller.loadView()
        controller.textView.selectionManager.setSelectedRanges([
            NSRange(location: 0, length: 0),
            NSRange(location: 8, length: 0),
        ])
        EditorHandle(controller: controller).toggleComment()
        #expect(controller.textView.string == "// one\ntwo\n// three\n")
        #expect(controller.textView.selectionManager.textSelections.map(\.range) == [
            NSRange(location: 0, length: 0),
            NSRange(location: 11, length: 0),
        ])
    }

    @Test func toggleCommentOfMultipleCursorsIsASingleUndoStep() throws {
        let text = "one\ntwo\nthree\n"
        let controller = makeController(text: text)
        controller.loadView()
        controller.textView.selectionManager.setSelectedRanges([
            NSRange(location: 0, length: 0),
            NSRange(location: 8, length: 0),
        ])
        EditorHandle(controller: controller).toggleComment()
        #expect(controller.textView.string == "// one\ntwo\n// three\n")

        controller.textView.undoManager?.undo()
        #expect(controller.textView.string == text)

        controller.textView.undoManager?.redo()
        #expect(controller.textView.string == "// one\ntwo\n// three\n")
    }

    @Test func toggleCommentLeavesAMixedSelectionCommentingEveryLine() throws {
        let text = "// one\ntwo\n"
        let controller = makeController(text: text)
        controller.loadView()
        controller.textView.selectionManager.setSelectedRanges([NSRange(location: 0, length: 10)])
        EditorHandle(controller: controller).toggleComment()
        #expect(controller.textView.string == "// // one\n// two\n")
    }

    @Test func toggleCommentLeavesPlainTextAlone() throws {
        let text = "hello world\n"
        let controller = makeController(text: text, language: .plainText)
        controller.loadView()
        controller.setCursorPositions([CursorPosition(line: 1, column: 1)], scrollToVisible: false)
        controller.handleCommandSlash()
        #expect(controller.textView.string == text)
    }

    @Test func configuredFontSizeReachesTheTextView() throws {
        let controller = makeController(text: "let a = 1\n", fontSize: 18)
        controller.loadView()
        #expect(controller.textView.font.pointSize == 18)
        #expect(controller.font.pointSize == 18)
    }

    @Test func changingTheConfigurationUpdatesTheEditorFont() throws {
        let controller = makeController(text: "let a = 1\n", fontSize: 13)
        controller.loadView()
        #expect(controller.textView.font.pointSize == 13)

        controller.configuration = SourceEditorConfiguration(
            appearance: .init(
                theme: .quill(for: .dark),
                font: .monospacedSystemFont(ofSize: 21, weight: .regular),
                wrapLines: false
            ),
            peripherals: .init(showMinimap: false, showFoldingRibbon: false)
        )

        #expect(controller.textView.font.pointSize == 21)
        #expect(controller.theme.background != EditorTheme.quill(for: .light).background)
    }

    @Test func findActionsReachTheFindPanel() throws {
        let controller = makeController(text: "alpha\nbeta\nalpha\n")
        controller.loadView()

        controller.performFindPanelAction(NSNumber(value: NSFindPanelAction.showFindPanel.rawValue))
        #expect(controller.isFindPanelVisible)

        controller.performFindPanelAction(NSNumber(value: NSFindPanelAction.next.rawValue))
        controller.performFindPanelAction(NSNumber(value: NSFindPanelAction.previous.rawValue))

        controller.performFindPanelAction(NSNumber(value: 12))
        #expect(controller.isFindPanelVisible)

        controller.dismissFindPanel()
        #expect(controller.isFindPanelVisible == false)
    }

    @Test func theFindMenuSelectorReachesTheEditorAlongTheResponderChain() throws {
        let controller = makeController(text: "alpha\nbeta\nalpha\n")
        controller.loadView()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        window.contentViewController = controller
        window.layoutIfNeeded()
        defer { window.contentViewController = nil }

        let handled = controller.textView.tryToPerform(
            #selector(NSTextView.performFindPanelAction(_:)),
            with: NSNumber(value: NSFindPanelAction.showFindPanel.rawValue)
        )
        #expect(handled)
        #expect(controller.isFindPanelVisible)

        let nextHandled = controller.textView.tryToPerform(
            #selector(NSTextView.performFindPanelAction(_:)),
            with: NSNumber(value: NSFindPanelAction.next.rawValue)
        )
        #expect(nextHandled)
    }

    @Test func undoRestoresThePreviousText() throws {
        let controller = makeController(text: "let a = 1\n")
        controller.loadView()
        controller.textView.replaceCharacters(in: NSRange(location: 0, length: 0), with: "//")
        #expect(controller.textView.string == "//let a = 1\n")
        controller.textView.undoManager?.undo()
        #expect(controller.textView.string == "let a = 1\n")
        controller.textView.undoManager?.redo()
        #expect(controller.textView.string == "//let a = 1\n")
    }

    @Test func lineAndColumnCursorsRoundTripThroughTheTextView() throws {
        let text = "one\ntwo\nthree\n"
        let controller = makeController(text: text)
        controller.loadView()
        controller.setCursorPositions([CursorPosition(line: 3, column: 2)], scrollToVisible: false)
        let position = try #require(controller.cursorPositions.first)
        #expect(position.start.line == 3)
        #expect(position.start.column == 2)
        #expect(position.range.location == (text as NSString).range(of: "three").location + 1)
    }

    @Test func diagnosticsResolveToTheReportedLine() throws {
        let text = "one\ntwo\nthree\n"
        let swift = text as NSString
        let second = try #require(EditorDiagnostics.lineRange(line: 2, in: swift))
        #expect(second == NSRange(location: 4, length: 3))
        let third = try #require(EditorDiagnostics.lineRange(line: 3, in: swift))
        #expect(third == NSRange(location: 8, length: 5))
        #expect(EditorDiagnostics.lineRange(line: 99, in: swift) == nil)
        #expect(EditorDiagnostics.lineRange(line: 4, in: swift) == nil)
        #expect(EditorDiagnostics.lineRange(line: 0, in: swift) == nil)
    }

    @Test func diagnosticsRenderAsEmphasisInTheOpenEditor() throws {
        let controller = makeController(text: "one\ntwo\nthree\n")
        controller.loadView()
        let manager = try #require(controller.textView.emphasisManager)
        let range = try #require(EditorDiagnostics.lineRange(line: 2, in: controller.textView.string as NSString))
        manager.addEmphasis(
            Emphasis(range: range, style: .underline(color: .systemRed)),
            for: EditorDiagnostics.group
        )
        #expect(manager.getEmphases(for: EditorDiagnostics.group).count == 1)
        manager.removeEmphases(for: EditorDiagnostics.group)
        #expect(manager.getEmphases(for: EditorDiagnostics.group).isEmpty)
    }

    @Test func languageDetectionPicksTheRightGrammarForTheDocument() {
        #expect(CodeLanguage.language(for: URL(fileURLWithPath: "/tmp/Foo.swift")).id == .swift)
        #expect(CodeLanguage.language(for: URL(fileURLWithPath: "/tmp/data.JSON")).id == .json)
        #expect(CodeLanguage.language(for: URL(fileURLWithPath: "/tmp/notes.md")).id == .plainText)
    }

    @Test func smallDocumentIsHighlightedBeforeItsFirstFrame() throws {
        TreeSitterModel.shared.prepareQueries()
        let text = (0..<40).map { _ in "let value = \"text\" // note" }.joined(separator: "\n")
        let controller = makeController(text: "")
        controller.loadView()
        controller.setText(text)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = controller.view
        window.layoutIfNeeded()
        var highlighted = 0
        controller.textView.textStorage.enumerateAttribute(
            .foregroundColor,
            in: NSRange(location: 0, length: controller.textView.textStorage.length)
        ) { value, range, _ in
            if let color = value as? NSColor, color != EditorTheme.quill(for: .light).text.color {
                highlighted += range.length
            }
        }
        window.orderOut(nil)
        #expect(highlighted > 0)
    }

    @Test func fontSizeStepsClampBeforeReachingTheEditor() {
        #expect(EditorFontSize.clamp(EditorFontSize.bigger(EditorFontSize.maximum)) == EditorFontSize.maximum)
        #expect(EditorFontSize.clamp(EditorFontSize.smaller(EditorFontSize.minimum)) == EditorFontSize.minimum)
        #expect(EditorFontSize.clamp(19) == 19)
    }
}
