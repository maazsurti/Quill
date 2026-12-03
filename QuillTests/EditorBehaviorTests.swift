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

    @Test func toggleCommentUsesTheSwiftLineComment() throws {
        let text = "let a = 1\nlet b = 2\n"
        let controller = makeController(text: text)
        controller.loadView()
        controller.setCursorPositions([CursorPosition(line: 1, column: 1)], scrollToVisible: false)
        controller.handleCommandSlash()
        #expect(controller.textView.string == "//let a = 1\nlet b = 2\n")
        controller.handleCommandSlash()
        #expect(controller.textView.string == "let a = 1\nlet b = 2\n")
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

    @Test func languageDetectionPicksTheRightGrammarForTheDocument() {
        #expect(CodeLanguage.language(for: URL(fileURLWithPath: "/tmp/Foo.swift")).id == .swift)
        #expect(CodeLanguage.language(for: URL(fileURLWithPath: "/tmp/data.JSON")).id == .json)
        #expect(CodeLanguage.language(for: URL(fileURLWithPath: "/tmp/notes.md")).id == .plainText)
    }

    @Test func fontSizeStepsClampBeforeReachingTheEditor() {
        #expect(EditorFontSize.clamp(EditorFontSize.bigger(EditorFontSize.maximum)) == EditorFontSize.maximum)
        #expect(EditorFontSize.clamp(EditorFontSize.smaller(EditorFontSize.minimum)) == EditorFontSize.minimum)
        #expect(EditorFontSize.clamp(19) == 19)
    }
}
