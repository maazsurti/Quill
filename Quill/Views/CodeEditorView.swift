import AppKit
import CodeEditSourceEditor
import CodeEditTextView
import LanguageServerProtocol
import QuillLanguages
import SwiftUI

struct CodeEditorView: View {
    let document: OpenDocument
    var probe: EditorProbe? = nil
    var clampInitialScroll: Bool = false
    let goToLineRequest: Int
    let toggleCommentRequest: Int
    let quickHelpRequest: Int
    let jumpToDefinitionRequest: Int
    let showIssueDetailRequest: Int
    let findReferencesRequest: Int
    let diagnostics: [Diagnostic]
    let languageServer: LanguageServerService
    let jumpBar: JumpBarModel
    let openDocument: (URL, Int, Int, Int, Int, String?) -> Void
    let showsAuthors: Bool
    let blameRequest: Int
    let repoRoot: URL?
    let showCommit: (String) -> Void
    let findReferences: (OpenDocument, Position, String) -> Void
    let findReferencesAction: () -> Void
    let quickHelp: QuickHelpModel
    let documentChanged: (OpenDocument) -> Void
    var onResetPackageCaches: (() -> Void)? = nil

    @AppStorage("editorFontSize") private var fontSize: Double = EditorFontSize.defaultEditor
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.editorEdgeInsets) private var edgeInsets
    @State private var state = SourceEditorState(cursorPositions: [CursorPosition(line: 1, column: 1)])
    @State private var controllerBox = EditorControllerBox()
    @State private var lineHighlighter = LineHighlighter()
    @State private var diagnosticDecoration = DiagnosticDecorationController()
    @State private var diagnosticFix = DiagnosticFixController()
    @State private var completion = CompletionBox()
    @State private var definitions = DefinitionBox()
    @State private var authors = AuthorsBox()
    @State private var hoverHelp = HoverHelp()
    @State private var definitionFlash = DefinitionFlash()
    @State private var menuTarget = ReferencesMenuTarget()
    @State private var hasAppliedInitialRestore = false

    var body: some View {
        if let probe {
            probe.attach(controllerBox, url: document.url)
        }
        if clampInitialScroll, !hasAppliedInitialRestore {
            clampBoundsToRestingOrigin()
        }
        return SourceEditor(
            textBinding,
            language: CodeLanguage.language(for: document.url),
            configuration: configuration,
            state: $state,
            highlightProviders: highlightProviders,
            coordinators: [controllerBox, hoverHelp, definitionFlash],
            completionDelegate: completion.controller(for: languageServer, document: document),
            jumpToDefinitionDelegate: definitions.controller(
                for: languageServer,
                document: document,
                openDocument: { url, line, column, endLine, endColumn, text in
                    openDocument(url, line, column, endLine, endColumn, text)
                }
            ),
            blameDelegate: authors.delegate
        )
        .onChange(of: state.cursorPositions) { _, positions in
            updateJumpBarCaret(positions ?? [])
        }
        .onChange(of: document.url) {
            jumpBar.activate(document: document, service: languageServer)
            loadBlame()
            applyLanguageIdentifier()
            hoverHelp.attach(document: document, service: languageServer)
            installContextMenu()
            probe?.attach(controllerBox, url: document.url)
            if let pending = document.pendingRestore {
                hasAppliedInitialRestore = true
                probe?.restore(pending, for: document.url)
                document.pendingRestore = nil
                if pending.scroll == nil {
                    editor.scrollToSelection()
                }
            }
            if let pending = document.pendingSelection {
                applyCursor(pending)
            }
        }
        .onChange(of: document.pendingSelection) { _, pending in
            guard let pending else { return }
            applyCursor(pending)
        }
        .onChange(of: document.pendingRestore) { _, pending in
            guard let pending else { return }
            hasAppliedInitialRestore = true
            probe?.restore(pending, for: document.url)
            document.pendingRestore = nil
            if pending.scroll == nil {
                editor.scrollToSelection()
            }
        }
        .onChange(of: goToLineRequest) {
            editor.presentGoToLine()
        }
        .onChange(of: toggleCommentRequest) {
            editor.toggleComment()
        }
        .onChange(of: quickHelpRequest) {
            requestQuickHelp()
        }
        .onChange(of: jumpToDefinitionRequest) {
            editor.jumpToDefinition()
        }
        .onChange(of: showIssueDetailRequest) {
            diagnosticDecoration.openIssueAtCaret()
        }
        .onChange(of: findReferencesRequest) {
            requestReferences()
        }
        .onChange(of: document.text) { _, text in
            jumpBar.textDidChange(text)
            editor.syncText(text)
            applyDiagnostics()
            documentChanged(document)
            if document.url.isFileURL {
                languageServer.didChange(document: document)
            }
        }
        .onChange(of: blameRequest) {
            loadBlame()
        }
        .onChange(of: showsAuthors) {
            loadBlame()
        }
        .onChange(of: repoRoot) {
            loadBlame()
        }
        .onChange(of: diagnostics) {
            applyDiagnostics()
        }
        .onChange(of: colorScheme) {
            applyDiagnostics()
        }
        .onChange(of: clampInitialScroll) { _, newValue in
            if !newValue {
                DispatchQueue.main.async { clampScrollToRestingOrigin() }
            }
        }
        .onChange(of: state.scrollPosition) { _, _ in
            if clampInitialScroll, !hasAppliedInitialRestore {
                clampScrollToRestingOrigin()
            }
        }
        .task(id: clampInitialScroll) {
            guard clampInitialScroll else { return }
            while !Task.isCancelled {
                clampScrollToRestingOrigin()
                try? await Task.sleep(for: .milliseconds(100))
                if hasAppliedInitialRestore { break }
            }
        }
        .onAppear {
            jumpBar.activate(document: document, service: languageServer)
            updateJumpBarCaret(state.cursorPositions ?? [])
            applyLanguageIdentifier()
            hoverHelp.attach(document: document, service: languageServer)
            installContextMenu()
            if let probe {
                probe.attach(controllerBox, url: document.url)
            }
            if let pending = document.pendingSelection {
                applyCursor(pending)
            }
            if let pending = document.pendingRestore {
                hasAppliedInitialRestore = true
                probe?.restore(pending, for: document.url)
                document.pendingRestore = nil
            }
            applyDiagnostics()
            if document.url.isFileURL {
                languageServer.didOpen(document: document)
            }
            authors.delegate.showCommit = showCommit
            loadBlame()
            if clampInitialScroll, !hasAppliedInitialRestore {
                DispatchQueue.main.async { clampScrollToRestingOrigin() }
            }
        }
        .onDisappear {
            hoverHelp.detach()
        }
    }

    private var highlightProviders: [any HighlightProviding]? {
        CodeLanguage.language(for: document.url).language == nil && usesLineHighlights
            ? [lineHighlighter]
            : nil
    }

    private var usesLineHighlights: Bool {
        switch CodeLanguage.language(for: document.url).id {
        case .xcconfig, .dotenv, .strings, .ignore:
            return true
        default:
            return false
        }
    }

    private var editor: EditorHandle {
        let language = CodeLanguage.language(for: document.url)
        return EditorHandle(
            controller: controllerBox.controller,
            commentSyntax: LineComments.Syntax(line: language.lineCommentString, block: language.rangeCommentStrings)
        )
    }

    private var textBinding: Binding<String> {
        Binding(
            get: { document.text },
            set: { document.text = $0 }
        )
    }

    private func updateJumpBarCaret(_ positions: [CursorPosition]) {
        guard let first = positions.first else { return }
        if first.range.location != NSNotFound {
            jumpBar.caretMoved(offset: first.range.location)
            return
        }
        guard first.start.line > 0,
              let offset = EditorDiagnostics.offset(
                  line: first.start.line,
                  column: first.start.column,
                  in: document.text as NSString
              ) else { return }
        jumpBar.caretMoved(offset: offset)
    }

    private func requestQuickHelp() {
        guard let controller = editor.controller,
              let textView = controller.textView,
              let selection = textView.selectionManager.textSelections.first else { return }
        let offset = selection.range.location
        let starts = PositionMap.lineStarts(in: textView.string)
        let position = PositionMap.position(of: offset, starts: starts)
        let symbol = quickHelpSymbol(text: textView.string as NSString, offset: offset)
        quickHelp.load(document: document, position: position, symbol: symbol, service: languageServer)
    }

    private func quickHelpSymbol(text: NSString, offset: Int) -> String {
        guard text.length > 0 else { return "" }
        let location = min(max(offset, 0), text.length - 1)
        guard isIdentifierCharacter(text.character(at: location)) else { return "" }
        var start = location
        while start > 0, isIdentifierCharacter(text.character(at: start - 1)) { start -= 1 }
        var end = location
        while end < text.length, isIdentifierCharacter(text.character(at: end)) { end += 1 }
        return text.substring(with: NSRange(location: start, length: end - start))
    }

    private func isIdentifierCharacter(_ value: unichar) -> Bool {
        (value >= 97 && value <= 122)
            || (value >= 65 && value <= 90)
            || (value >= 48 && value <= 57)
            || value == 95
    }

    private func requestReferences() {
        guard let textView = controllerBox.controller?.textView else { return }
        let text = textView.string
        let offset = textView.selectionManager.textSelections.first?.range.location ?? 0
        let symbol = DefinitionController.word(in: text, at: offset)
        let starts = PositionMap.lineStarts(in: text)
        findReferences(document, PositionMap.position(of: offset, starts: starts), symbol)
    }

    private func installContextMenu() {
        guard let textView = controllerBox.controller?.textView else { return }
        let target = menuTarget
        target.action = findReferencesAction
        textView.contextMenuItemsProvider = { [weak textView] in
            let item = NSMenuItem(
                title: "Find References",
                action: #selector(ReferencesMenuTarget.findReferences(_:)),
                keyEquivalent: ""
            )
            item.target = target
            guard let textView else { return [item] }
            let hasSelection = textView.selectionManager.textSelections.contains { $0.range.length > 0 }
            let editable = textView.isEditable
            func standardItem(title: String, action: Selector, keyEquivalent: String, enabled: Bool) -> NSMenuItem {
                let menuItem = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
                menuItem.target = textView
                menuItem.isEnabled = enabled
                return menuItem
            }
            return [
                item,
                .separator(),
                standardItem(title: "Delete", action: #selector(TextView.delete(_:)), keyEquivalent: "", enabled: hasSelection && editable),
                standardItem(title: "Select All", action: #selector(TextView.selectAll(_:)), keyEquivalent: "a", enabled: !textView.string.isEmpty),
            ]
        }
    }

    private var configuration: SourceEditorConfiguration {
        SourceEditorConfiguration(
            appearance: .init(
                theme: EditorTheme.quill(for: colorScheme == .dark ? .dark : .light),
                font: NSFont.monospacedSystemFont(
                    ofSize: CGFloat(EditorFontSize.clamp(fontSize)),
                    weight: .regular
                ),
                lineHeightMultiple: 1.134,
                wrapLines: false,
                tabWidth: 4,
                bracketPairEmphasis: .flash
            ),
            behavior: .init(
                isEditable: !document.isReadOnly,
                indentOption: .spaces(count: 4)
            ),
            layout: .init(
                contentInsets: edgeInsets.nsEdgeInsets,
                additionalTextInsets: NSEdgeInsets(top: 1, left: 0, bottom: 1, right: 0)
            ),
            peripherals: .init(
                showGutter: true,
                showAuthors: showsAuthors,
                showMinimap: false,
                showReformattingGuide: false,
                showFoldingRibbon: false,
                codeSuggestionTriggerCharacters: [".", ":"]
            )
        )
    }

    private func restingScrollOrigin() -> CGPoint? {
        guard let controller = controllerBox.controller,
              let textView = controller.textView,
              let scrollView = controller.scrollView
        else { return nil }
        textView.updateFrameIfNeeded()
        return CGPoint(
            x: -scrollView.contentInsets.left,
            y: -scrollView.contentInsets.top
        )
    }

    private func clampBoundsToRestingOrigin() {
        guard !hasAppliedInitialRestore,
              let controller = controllerBox.controller,
              let scrollView = controller.scrollView,
              let restingOrigin = restingScrollOrigin()
        else { return }
        guard scrollView.contentView.bounds.origin != restingOrigin else { return }
        scrollView.contentView.scroll(to: restingOrigin)
        scrollView.reflectScrolledClipView(scrollView.contentView)
        controller.textView?.needsDisplay = true
    }

    private func clampScrollToRestingOrigin() {
        guard !hasAppliedInitialRestore,
              let restingOrigin = restingScrollOrigin()
        else { return }
        clampBoundsToRestingOrigin()
        if state.scrollPosition != restingOrigin {
            state.scrollPosition = restingOrigin
        }
    }

    private func applyCursor(_ pending: OpenDocument.PendingSelection) {
        hasAppliedInitialRestore = true
        let clamped = EditorCursors.clamp(line: pending.line, column: pending.column, in: document.text)
        state.cursorPositions = [CursorPosition(line: clamped.line, column: clamped.column)]
        editor.applyCursor(line: pending.line, column: pending.column, length: pending.length)
        document.pendingSelection = nil
        guard pending.flash, let range = flashRange(for: pending) else { return }
        definitionFlash.flash(range: range, expectedText: document.text)
        probe?.recordDefinitionFlash()
    }

    private func flashRange(for pending: OpenDocument.PendingSelection) -> NSRange? {
        let text = document.text as NSString
        guard let start = EditorDiagnostics.offset(line: pending.line, column: pending.column, in: text) else {
            return nil
        }
        if let endLine = pending.endLine,
           let endColumn = pending.endColumn,
           let end = EditorDiagnostics.offset(line: endLine, column: endColumn, in: text),
           end > start {
            return NSRange(location: start, length: end - start)
        }
        if pending.length > 0 {
            return NSRange(location: start, length: min(pending.length, text.length - start))
        }
        return DefinitionFlash.wordRange(in: text, at: start)
    }

    private func applyLanguageIdentifier() {
        guard let textView = controllerBox.controller?.textView else { return }
        textView.setAccessibilityIdentifier("editor.language.\(CodeLanguage.language(for: document.url).id.rawValue)")
    }

    private func loadBlame() {
        guard showsAuthors, document.isReadable, !document.isReadOnly, let repoRoot else {
            authors.clear()
            controllerBox.controller?.reloadBlame()
            return
        }
        authors.load(url: document.url, repo: repoRoot) {
            controllerBox.controller?.reloadBlame()
        }
    }

    private func applyDiagnostics() {
        guard let controller = controllerBox.controller else { return }
        diagnosticDecoration.attach(controller)
        diagnosticFix.controller = controller
        diagnosticFix.onResetPackageCaches = onResetPackageCaches
        diagnosticDecoration.update(
            diagnostics: diagnostics,
            dark: colorScheme == .dark,
            service: languageServer,
            fix: diagnosticFix
        )
    }
}

@MainActor
final class DefinitionBox {
    private var controllers: [ObjectIdentifier: DefinitionController] = [:]

    func controller(
        for service: LanguageServerService,
        document: OpenDocument,
        openDocument: @escaping (URL, Int, Int, Int, Int, String?) -> Void
    ) -> DefinitionController {
        let key = ObjectIdentifier(service)
        if let existing = controllers[key] {
            existing.attach(document: document)
            return existing
        }
        let controller = DefinitionController(
            service: service,
            document: document,
            openDocument: openDocument
        )
        controllers[key] = controller
        return controller
    }
}

@MainActor
final class CompletionBox {
    private var controllers: [ObjectIdentifier: CompletionController] = [:]

    func controller(for service: LanguageServerService, document: OpenDocument) -> CompletionController {
        let key = ObjectIdentifier(service)
        if let existing = controllers[key] {
            existing.attach(document: document)
            return existing
        }
        let controller = CompletionController(service: service)
        controller.attach(document: document)
        controllers[key] = controller
        return controller
    }
}

@MainActor
final class AuthorsBox {
    let delegate = AuthorsDelegate()
    private var task: Task<Void, Never>?

    func load(url: URL, repo: URL, didUpdate: @escaping () -> Void) {
        task?.cancel()
        delegate.didUpdate = didUpdate
        task = Task {
            let hunks = await GitService().blame(repo: repo, path: url.path)
            guard !Task.isCancelled else { return }
            delegate.hunks = hunks.map {
                BlameHunk(
                    commitID: $0.commitID,
                    shortHash: $0.shortHash,
                    author: $0.author,
                    email: $0.email,
                    summary: $0.summary,
                    date: $0.date,
                    startLine: $0.startLine,
                    lineCount: $0.lineCount
                )
            }
            delegate.didUpdate?()
        }
    }

    func clear() {
        task?.cancel()
        task = nil
        delegate.hunks = []
        delegate.didUpdate?()
    }
}

final class AuthorsDelegate: BlameViewDelegate {
    var hunks: [BlameHunk] = []
    var didUpdate: (() -> Void)?
    var showCommit: ((String) -> Void)?

    var blameHunks: [BlameHunk] { hunks }

    func blameViewDidRequestCommit(_ hunk: BlameHunk) {
        guard !hunk.isUncommitted else { return }
        showCommit?(hunk.commitID)
    }
}

final class ReferencesMenuTarget: NSObject {
    var action: (() -> Void)?

    @objc func findReferences(_ sender: Any?) {
        action?()
    }
}

@MainActor
final class EditorControllerBox {

    weak var controller: TextViewController?

    func attach(_ controller: TextViewController) {
        self.controller = controller
    }
}

extension EditorControllerBox: TextViewCoordinator {
    nonisolated func prepareCoordinator(controller: TextViewController) {
        MainActor.assumeIsolated {
            attach(controller)
        }
    }

    nonisolated func controllerDidAppear(controller: TextViewController) {
        MainActor.assumeIsolated {
            guard controller.isEditable && controller.isSelectable else { return }
            controller.view.window?.makeFirstResponder(controller.textView)
        }
    }
}

@MainActor
struct EditorHandle {
    weak var controller: TextViewController?
    var commentSyntax: LineComments.Syntax = .clipboard

    func applyCursor(line: Int, column: Int, length: Int = 0) {
        guard let controller else { return }
        let text = controller.textView.string
        let clampedLine = EditorCursors.clamp(line: line, column: column, in: text)
        let selection: CursorPosition
        if length > 0, let start = EditorDiagnostics.offset(
            line: clampedLine.line,
            column: clampedLine.column,
            in: text as NSString
        ) {
            let clipped = min(length, max(0, (text as NSString).length - start))
            selection = CursorPosition(
                range: NSRange(location: start, length: clipped)
            )
        } else {
            selection = CursorPosition(line: clampedLine.line, column: clampedLine.column)
        }
        controller.setCursorPositions([selection], scrollToVisible: true)
        controller.textView.window?.makeFirstResponder(controller.textView)
        let textView = controller.textView
        if let offset = EditorDiagnostics.offset(
            line: clampedLine.line,
            column: clampedLine.column,
            in: text as NSString
        ) {
            textView?.scrollToRange(NSRange(location: offset, length: 0), always: true, headroomLines: 3)
        }
    }

    func scrollToSelection() {
        guard let textView = controller?.textView,
              let selection = textView.selectionManager.textSelections.first else { return }
        textView.layoutManager.layoutLines()
        textView.scrollToRange(NSRange(location: selection.range.location, length: 0), always: true, headroomLines: 3)
    }

    func jumpToDefinition() {
        guard let controller else { return }
        controller.jumpToDefinition()
    }

    func presentGoToLine() {
        guard let controller, let window = controller.view.window else { return }
        let alert = NSAlert()
        alert.messageText = "Go to Line"
        alert.informativeText = "Type a line number to jump to."
        alert.addButton(withTitle: "Go")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
        field.placeholderString = "Line"
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        let lineCount = controller.textView.string.split(separator: "\n", omittingEmptySubsequences: false).count
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            MainActor.assumeIsolated {
                let trimmed = field.stringValue.trimmingCharacters(in: .whitespaces)
                guard let value = Int(trimmed), value > 0 else {
                    let errorAlert = NSAlert()
                    errorAlert.messageText = "Go to Line"
                    errorAlert.informativeText = "Enter a valid line number."
                    errorAlert.addButton(withTitle: "OK")
                    errorAlert.beginSheetModal(for: window) { _ in }
                    return
                }
                applyCursor(line: min(value, lineCount), column: 1)
            }
        }
    }

    func toggleComment() {
        guard let controller, let textView = controller.textView else { return }
        let text = textView.string
        let selections = textView.selectionManager.textSelections.map(\.range)
        let edits = LineComments.toggle(in: text, selectedRanges: selections, syntax: commentSyntax)
        guard !edits.isEmpty else { return }
        let carets = LineComments.carets(in: text, selectedRanges: selections, after: edits)
        let undo = textView.undoManager
        undo?.beginUndoGrouping()
        defer { undo?.endUndoGrouping() }
        for edit in edits.sorted(by: { $0.range.location > $1.range.location }) {
            textView.replaceCharacters(in: edit.range, with: edit.replacement)
        }
        textView.selectionManager.setSelectedRanges(carets)
        textView.window?.makeFirstResponder(textView)
    }

    func syncText(_ text: String) {
        guard let controller, controller.textView.string != text else { return }
        controller.setText(text)
    }
}

enum EditorCursors {
    static func clamp(line: Int, column: Int, in text: String) -> (line: Int, column: Int) {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let lineCount = max(1, lines.count)
        let clampedLine = min(max(1, line), lineCount)
        let width = lines[clampedLine - 1].count
        let clampedColumn = min(max(1, column), width + 1)
        return (clampedLine, clampedColumn)
    }
}

enum EditorDiagnostics {
    static let group = "quill.diagnostics"

    static func lineRange(line: Int, in text: NSString) -> NSRange? {
        guard line > 0 else { return nil }
        var currentLine = 1
        var start = 0
        var index = 0
        while index < text.length && currentLine < line {
            if text.character(at: index) == 0x0A {
                currentLine += 1
                start = index + 1
            }
            index += 1
        }
        guard currentLine == line, start <= text.length else { return nil }
        let range = text.lineRange(for: NSRange(location: start, length: 0))
        let content = NSRange(location: range.location, length: max(0, range.length - 1))
        return content.length > 0 ? content : nil
    }

    static func offset(line: Int, column: Int, in text: NSString) -> Int? {
        guard line > 0 else { return nil }
        var currentLine = 1
        var index = 0
        while currentLine < line && index < text.length {
            if text.character(at: index) == 0x0A { currentLine += 1 }
            index += 1
        }
        guard currentLine == line, index <= text.length else { return nil }
        let lineEnd = text.lineRange(for: NSRange(location: index, length: 0)).upperBound
        let width = max(0, lineEnd - index)
        return index + min(max(1, column), width + 1) - 1
    }

    static func range(for diagnostic: Diagnostic, in text: NSString) -> NSRange? {
        guard let line = diagnostic.line,
              let start = offset(line: line, column: diagnostic.column ?? 1, in: text) else { return nil }
        let end = diagnostic.endLine.flatMap {
            offset(line: $0, column: diagnostic.endColumn ?? 1, in: text)
        }
        let length = max(1, min((end ?? start + 1) - start, text.length - start))
        return NSRange(location: start, length: length)
    }
}
