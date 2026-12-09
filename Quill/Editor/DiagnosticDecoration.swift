import AppKit
import CodeEditSourceEditor
import CodeEditTextView
import LanguageServerProtocol
import QuillLanguageServer
import SwiftUI

@MainActor
final class DiagnosticDecorationController {
    private weak var controller: TextViewController?
    private let overlay = DiagnosticOverlayView()
    private var lastDiagnostics: [Diagnostic] = []
    private var lastSignature: [String] = []
    private var lastText: String?
    private var lastDark = false

    func attach(_ controller: TextViewController) {
        guard self.controller !== controller else { return }
        self.controller = controller
        overlay.attach(controller: controller)
        guard overlay.superview !== controller.view else { return }
        overlay.frame = controller.view.bounds
        overlay.autoresizingMask = [.width, .height]
        controller.view.addSubview(overlay)
    }

    func openIssueAtCaret() {
        overlay.openPopoverAtCaret()
    }

    func update(
        diagnostics: [Diagnostic],
        dark: Bool,
        service: LanguageServerService,
        fix: DiagnosticFixController
    ) {
        guard let controller else { return }
        let text = controller.textView.string as NSString
        let signature = Self.signature(of: diagnostics)
        let diagnosticsChanged = signature != lastSignature || dark != lastDark
        guard diagnosticsChanged || text as String != lastText else { return }
        controller.textView.diagnosticLineBackgrounds = []
        var emphases: [Emphasis] = []
        for diagnostic in diagnostics {
            guard let range = EditorDiagnostics.range(for: diagnostic, in: text) else { continue }
            emphases.append(Emphasis(
                range: range,
                style: .squiggle(color: DiagnosticOverlayView.color(for: diagnostic.severity, dark: dark))
            ))
        }
        controller.textView.emphasisManager?.replaceEmphases(emphases, for: EditorDiagnostics.group)
        overlay.service = service
        overlay.fix = fix
        overlay.text = text
        overlay.diagnostics = diagnostics
        overlay.dark = dark
        if diagnosticsChanged {
            overlay.reload()
        } else {
            overlay.needsLayout = true
        }
        lastDiagnostics = diagnostics
        lastSignature = signature
        lastText = text as String
        lastDark = dark
    }

    private static func signature(of diagnostics: [Diagnostic]) -> [String] {
        diagnostics.map { diagnostic in
            [
                diagnostic.fileURL?.path ?? "",
                diagnostic.line.map(String.init) ?? "",
                diagnostic.column.map(String.init) ?? "",
                diagnostic.endLine.map(String.init) ?? "",
                diagnostic.endColumn.map(String.init) ?? "",
                String(describing: diagnostic.severity),
                diagnostic.message,
                diagnostic.target ?? "",
                diagnostic.isFixIt ? "fix" : "",
            ].joined(separator: "|")
        }
    }
}

@MainActor
final class DiagnosticFixController {
    weak var controller: TextViewController?

    func apply(_ action: ServerCodeAction) {
        guard let textView = controller?.textView else { return }
        let text = textView.string as NSString
        let edits = action.edits.compactMap { edit -> (edit: CodeActionEdit, start: Int, end: Int)? in
            guard let start = EditorDiagnostics.offset(
                line: edit.range.start.line + 1,
                column: edit.range.start.character + 1,
                in: text
            ), let end = EditorDiagnostics.offset(
                line: edit.range.end.line + 1,
                column: edit.range.end.character + 1,
                in: text
            ), start <= end, end <= text.length else { return nil }
            return (edit, start, end)
        }
        guard !edits.isEmpty else { return }
        let undo = textView.undoManager
        undo?.beginUndoGrouping()
        defer { undo?.endUndoGrouping() }
        for edit in edits.sorted(by: { $0.start > $1.start }) {
            textView.replaceCharacters(
                in: NSRange(location: edit.start, length: edit.end - edit.start),
                with: edit.edit.newText
            )
        }
        SuggestionReloader.close()
        textView.window?.makeFirstResponder(textView)
    }
}

@MainActor
final class DiagnosticOverlayView: NSView, NSPopoverDelegate {
    weak var controller: TextViewController?
    weak var service: LanguageServerService?
    weak var fix: DiagnosticFixController?
    var diagnostics: [Diagnostic] = []
    var text: NSString = ""
    var dark = false

    private struct Placed {
        let line: Int
        let severity: Diagnostic.Severity
        let diagnostics: [Diagnostic]
        let capsule: IssueCapsuleView
        var lineEndX: CGFloat = 0
    }

    private var placed: [Placed] = []
    private var barFrames: [(rect: NSRect, severity: Diagnostic.Severity)] = []
    private var popover: NSPopover?
    private var openLine: Int?
    private weak var openDetailView: IssueDetailView?
    private var observedClipView: NSView?

    static func severityRank(_ severity: Diagnostic.Severity) -> Int {
        switch severity {
        case .error: 2
        case .warning: 1
        case .note: 0
        }
    }

    static func severityColor(for severity: Diagnostic.Severity, dark: Bool) -> NSColor {
        switch severity {
        case .error: .systemRed
        case .warning: .systemYellow
        case .note: .secondaryLabelColor
        }
    }

    static func severityWord(_ severity: Diagnostic.Severity) -> String {
        switch severity {
        case .error: "Error"
        case .warning: "Warning"
        case .note: "Note"
        }
    }

    static func color(for severity: Diagnostic.Severity, dark: Bool) -> NSColor {
        switch severity {
        case .error: .systemRed
        case .warning: dark ? .systemYellow : .systemOrange
        case .note: .systemBlue
        }
    }

    static func bannerColor(for severity: Diagnostic.Severity, dark: Bool) -> NSColor {
        switch severity {
        case .error:
            return dark
                ? NSColor(srgbRed: 0.53, green: 0.17, blue: 0.18, alpha: 1)
                : NSColor(srgbRed: 0.76, green: 0.24, blue: 0.24, alpha: 1)
        case .warning:
            return dark
                ? NSColor(srgbRed: 0.69, green: 0.55, blue: 0.17, alpha: 1)
                : NSColor(srgbRed: 0.86, green: 0.64, blue: 0.20, alpha: 1)
        case .note:
            return dark
                ? NSColor(srgbRed: 0.20, green: 0.35, blue: 0.60, alpha: 1)
                : NSColor(srgbRed: 0.24, green: 0.42, blue: 0.74, alpha: 1)
        }
    }

    private var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func attach(controller: TextViewController) {
        self.controller = controller
        guard let clipView = controller.scrollView?.contentView, observedClipView !== clipView else { return }
        observedClipView = clipView
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(scrollDidChange),
            name: NSView.boundsDidChangeNotification,
            object: clipView
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(codeActionsDidChange),
            name: .quillCodeActionsChanged,
            object: nil
        )
    }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = superview.map { convert(point, from: $0) } ?? point
        for item in placed where !item.capsule.isHidden && item.capsule.alphaValue > 0.05 {
            if let hit = item.capsule.hitTest(item.capsule.convert(local, to: item.capsule)) {
                return hit
            }
        }
        return nil
    }

    @objc private func scrollDidChange() {
        needsLayout = true
        needsDisplay = true
    }

    private var lastActionsSignature: [String] = []

    @objc private func codeActionsDidChange() {
        guard actionsSignature() != lastActionsSignature else { return }
        if let openLine, placed.contains(where: { $0.line == openLine }) {
            closePopover()
            reload()
            if placed.contains(where: { $0.line == openLine }) {
                openPopover(line: openLine)
            }
        } else {
            reload()
        }
    }

    private func actionsSignature() -> [String] {
        diagnostics.map { diagnostic in
            (service?.codeActions(for: diagnostic) ?? [])
                .map { action in
                    action.title + "|" + action.edits.map { "\($0.range.start.line):\($0.range.start.character)-\($0.range.end.line):\($0.range.end.character):\($0.newText)" }.joined(separator: ",")
                }
                .joined(separator: ";")
        }
    }


    private func grouped() -> [(line: Int, diagnostics: [Diagnostic])] {
        var lines: [Int: [Diagnostic]] = [:]
        for diagnostic in diagnostics {
            guard let line = diagnostic.line else { continue }
            lines[line, default: []].append(diagnostic)
        }
        return lines.keys.sorted().map { ($0, lines[$0] ?? []) }
    }

    func reload() {
        closePopover()
        for item in placed { item.capsule.removeFromSuperview() }
        placed = []
        barFrames = []
        let fontSize = controller?.textView.font.pointSize ?? 12
        for group in grouped() {
            let severity = group.diagnostics
                .max(by: { Self.severityRank($0.severity) < Self.severityRank($1.severity) })?.severity ?? .note
            let line = group.line
            let capsule = IssueCapsuleView(
                diagnostics: group.diagnostics,
                severity: severity,
                fontSize: fontSize,
                dark: dark,
                onTap: { [weak self] in self?.togglePopover(line: line) }
            )
            capsule.isHidden = true
            addSubview(capsule)
            placed.append(Placed(line: line, severity: severity, diagnostics: group.diagnostics, capsule: capsule))
        }
        lastActionsSignature = actionsSignature()
        needsLayout = true
        needsDisplay = true
    }

    private struct LineGeometry {
        let rect: NSRect
        let end: CGFloat?
    }

    private func geometry(for line: Int) -> LineGeometry? {
        guard let controller, let layoutManager = controller.textView.layoutManager else { return nil }
        guard let lineStart = EditorDiagnostics.offset(line: line, column: 1, in: text),
              let position = layoutManager.textLineForOffset(lineStart) else { return nil }
        let rect = controller.textView.convert(
            NSRect(x: 0, y: position.yPos, width: 1, height: position.height),
            to: self
        )
        let end = layoutManager.rectsFor(range: NSRange(location: lineStart, length: position.range.length))
            .last.map { controller.textView.convert($0, to: self).maxX }
        return LineGeometry(rect: rect, end: end)
    }

    private func gutterLeadingX() -> CGFloat {
        guard let controller,
              let gutter = controller.scrollView?.verticalRulerView as? GutterView,
              let superview = gutter.superview else { return 0 }
        return convert(NSPoint(x: gutter.frame.minX, y: 0), from: superview).x
    }

    override func layout() {
        super.layout()
        guard let controller, let scrollView = controller.scrollView else {
            for item in placed { item.capsule.isHidden = true }
            barFrames = []
            return
        }
        let rightEdge = scrollView.frame.maxX - 12
        var bars: [(rect: NSRect, severity: Diagnostic.Severity)] = []
        for index in placed.indices {
            let item = placed[index]
            guard let geometry = geometry(for: item.line) else {
                placed[index].capsule.isHidden = true
                continue
            }
            bars.append((
                rect: NSRect(x: gutterLeadingX(), y: geometry.rect.minY, width: 3, height: geometry.rect.height),
                severity: item.severity
            ))
            guard geometry.rect.maxY > 0, geometry.rect.minY < bounds.maxY else {
                placed[index].capsule.isHidden = true
                continue
            }
            let lineEndX = geometry.end ?? geometry.rect.minX
            placed[index].lineEndX = lineEndX
            let capsuleX = lineEndX + 24
            let height = max(8, geometry.rect.height - 4)
            guard let width = item.capsule.fittingWidth(available: rightEdge - capsuleX, height: height) else {
                placed[index].capsule.isHidden = true
                continue
            }
            placed[index].capsule.frame = NSRect(
                x: capsuleX,
                y: geometry.rect.minY + (geometry.rect.height - height) / 2,
                width: width,
                height: height
            )
            placed[index].capsule.isHidden = false
        }
        barFrames = bars
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        for bar in barFrames {
            Self.severityColor(for: bar.severity, dark: dark).setFill()
            bar.rect.fill()
        }
    }

    private func togglePopover(line: Int) {
        if openLine == line {
            closePopover()
        } else {
            openPopover(line: line)
        }
    }

    func openPopoverAtCaret() {
        guard let textView = controller?.textView else { return }
        let position = PositionMap.position(
            of: textView.selectedRange.location,
            starts: PositionMap.lineStarts(in: textView.string)
        )
        let caretLine = position.line + 1
        let target = placed.first(where: { $0.line == caretLine })?.line
            ?? placed.filter { $0.line > caretLine }.map(\.line).min()
            ?? placed.first?.line
        guard let target, openLine != target else { return }
        openPopover(line: target)
    }

    private func openPopover(line: Int) {
        guard let item = placed.first(where: { $0.line == line }) else { return }
        closePopover()
        let detail = IssueDetailView(
            diagnostics: item.diagnostics,
            actions: { [weak self] diagnostic in self?.service?.codeActions(for: diagnostic) ?? [] },
            fix: { [weak self] action in
                self?.fix?.apply(action)
                self?.closePopover()
            },
            onSelect: { [weak self] diagnostic in
                self?.select(diagnostic)
                self?.closePopover()
            },
            onEscape: { [weak self] in self?.closePopover() }
        )
        openDetailView = detail
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        let viewController = NSViewController()
        if detail.contentHeight > 420 {
            let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: detail.width, height: 420))
            scrollView.documentView = detail
            scrollView.hasVerticalScroller = true
            scrollView.scrollerStyle = .overlay
            scrollView.drawsBackground = false
            detail.frame = NSRect(x: 0, y: 0, width: detail.width, height: detail.contentHeight)
            viewController.view = scrollView
            popover.contentSize = NSSize(width: detail.width, height: 420)
        } else {
            detail.frame = NSRect(x: 0, y: 0, width: detail.width, height: detail.contentHeight)
            viewController.view = detail
            popover.contentSize = NSSize(width: detail.width, height: detail.contentHeight)
        }
        popover.contentViewController = viewController
        self.popover = popover
        openLine = line
        let rect = item.capsule.convert(item.capsule.bounds, to: self)
        popover.show(relativeTo: rect, of: self, preferredEdge: .maxY)
        if let firstRow = detail.focusableRow() {
            detail.window?.makeFirstResponder(firstRow)
        }
    }

    private func closePopover() {
        popover?.performClose(nil)
        popover = nil
        openLine = nil
        openDetailView = nil
    }

    func popoverDidClose(_ notification: Notification) {
        guard notification.object as? NSPopover === popover else { return }
        popover = nil
        openLine = nil
        openDetailView = nil
    }

    private func select(_ diagnostic: Diagnostic) {
        guard let textView = controller?.textView,
              let line = diagnostic.line,
              let offset = EditorDiagnostics.offset(
                line: line,
                column: diagnostic.column ?? 1,
                in: textView.string as NSString
              ) else { return }
        let range = NSRange(location: offset, length: 0)
        textView.selectionManager.setSelectedRange(range)
        textView.scrollSelectionToVisible()
        textView.window?.makeFirstResponder(textView)
    }

#if QUILL_AUTOMATION
    struct BannerFrame {
        let label: String
        let rows: Int
        let expanded: Bool
        let frame: NSRect
        let windowFrame: NSRect
    }

    func toggleIssue(line: Int) {
        guard placed.contains(where: { $0.line == line }) else { return }
        togglePopover(line: line)
    }

    func frames(forLine line: Int) -> [BannerFrame] {
        placed.filter { $0.line == line && !$0.capsule.isHidden }.map { item in
            BannerFrame(
                label: item.diagnostics.count > 1
                    ? "\(item.diagnostics.count) Issues"
                    : (item.diagnostics.first?.message ?? ""),
                rows: item.diagnostics.count,
                expanded: openLine == item.line,
                frame: item.capsule.frame,
                windowFrame: item.capsule.convert(item.capsule.bounds, to: nil)
            )
        }
    }

    func issueRows(forLine line: Int) -> [[String: Any]] {
        placed.filter { $0.line == line }.map { item in
            [
                "label": item.diagnostics.count > 1
                    ? "\(item.diagnostics.count) Issues"
                    : (item.diagnostics.first?.message ?? ""),
                "rows": item.diagnostics.count,
                "expanded": openLine == item.line,
                "minimal": item.capsule.isMinimal,
                "lineEndX": item.lineEndX,
                "frame": [
                    "x": item.capsule.frame.minX,
                    "y": item.capsule.frame.minY,
                    "width": item.capsule.frame.width,
                    "height": item.capsule.frame.height,
                ],
                "popoverRows": openLine == item.line ? (openDetailView?.rowDetails() ?? []) : [],
            ]
        }
    }
#endif
}

@MainActor
final class IssueCapsuleView: NSView {
    private let diagnostics: [Diagnostic]
    private let severity: Diagnostic.Severity
    private let dark: Bool
    private let onTap: () -> Void
    private let messageFont: NSFont
    private let countFont: NSFont
    private let iconView = NSImageView()
    private let messageField: NSTextField
    private let countField: NSTextField
    private let firstMessage: String
    private var messageWidth: CGFloat = 0
    private var countText: String = ""
    private var hovering = false
    private(set) var isMinimal = false

    init(
        diagnostics: [Diagnostic],
        severity: Diagnostic.Severity,
        fontSize: CGFloat,
        dark: Bool,
        onTap: @escaping () -> Void
    ) {
        self.diagnostics = diagnostics
        self.severity = severity
        self.dark = dark
        self.onTap = onTap
        let textSize = max(10, fontSize - 1)
        messageFont = .systemFont(ofSize: textSize)
        countFont = .monospacedDigitSystemFont(ofSize: textSize, weight: .regular)
        firstMessage = diagnostics.first(where: { $0.severity != .note })?.message
            ?? diagnostics.first?.message ?? ""
        messageField = NSTextField(labelWithString: firstMessage)
        countField = NSTextField(labelWithString: "")
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        let symbolName: String = switch severity {
        case .error: "xmark.octagon.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .note: "info.circle.fill"
        }
        let configuration = NSImage.SymbolConfiguration(pointSize: textSize, weight: .semibold)
            .applying(.init(paletteColors: [DiagnosticOverlayView.severityColor(for: severity, dark: dark)]))
        iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration)
        iconView.imageScaling = .scaleProportionallyUpOrDown
        addSubview(iconView)
        messageField.font = messageFont
        messageField.textColor = .secondaryLabelColor
        messageField.lineBreakMode = .byTruncatingTail
        messageField.maximumNumberOfLines = 1
        messageField.drawsBackground = false
        messageField.isBezeled = false
        messageField.isSelectable = false
        addSubview(messageField)
        countField.font = countFont
        countField.textColor = .tertiaryLabelColor
        countField.lineBreakMode = .byTruncatingTail
        countField.maximumNumberOfLines = 1
        countField.drawsBackground = false
        countField.isBezeled = false
        countField.isSelectable = false
        addSubview(countField)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        let more = diagnostics.count - 1
        setAccessibilityLabel(
            "\(DiagnosticOverlayView.severityWord(severity)): \(firstMessage)"
                + (more > 0 ? " and \(more) more" : "")
        )
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    override func accessibilityPerformPress() -> Bool {
        onTap()
        return true
    }

    private var iconWidth: CGFloat {
        iconView.image?.size.width ?? 14
    }

    func fittingWidth(available: CGFloat, height: CGFloat) -> CGFloat? {
        let more = diagnostics.count - 1
        let plusText = more > 0 ? "+\(more)" : ""
        let plusWidth = plusText.isEmpty
            ? 0
            : (plusText as NSString).size(withAttributes: [.font: countFont]).width + 4
        let totalText = "\(diagnostics.count)"
        let totalWidth = (totalText as NSString).size(withAttributes: [.font: countFont]).width
        let minimal = 8 + iconWidth + (diagnostics.count > 1 ? 4 + totalWidth : 0) + 8
        if available < 120 {
            isMinimal = true
            countText = diagnostics.count > 1 ? totalText : ""
            messageField.isHidden = true
            return minimal <= available ? minimal : nil
        }
        isMinimal = false
        countText = plusText
        messageField.isHidden = false
        let messageTextWidth = (firstMessage as NSString).size(withAttributes: [.font: messageFont]).width
        let full = 8 + iconWidth + 4 + messageTextWidth + plusWidth + 8
        let width = min(full, available)
        messageWidth = max(0, width - 8 - iconWidth - 4 - plusWidth - 8)
        return width
    }

    override func layout() {
        super.layout()
        let iconSize = iconView.image?.size ?? NSSize(width: 14, height: 14)
        iconView.frame = NSRect(
            x: 8,
            y: floor((bounds.height - iconSize.height) / 2),
            width: iconSize.width,
            height: iconSize.height
        )
        let lineHeight = ceil(messageFont.ascender - messageFont.descender)
        var x: CGFloat = 8 + iconWidth + 4
        if !isMinimal {
            messageField.frame = NSRect(
                x: x,
                y: floor((bounds.height - lineHeight) / 2),
                width: messageWidth,
                height: lineHeight
            )
            x += messageWidth
            if countText.isEmpty == false { x += 4 }
        } else if countText.isEmpty == false {
            x += 4
        }
        countField.stringValue = countText
        countField.isHidden = countText.isEmpty
        countField.frame = NSRect(
            x: x,
            y: floor((bounds.height - lineHeight) / 2),
            width: (countText as NSString).size(withAttributes: [.font: countFont]).width,
            height: lineHeight
        )
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        needsDisplay = true
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseDown(with event: NSEvent) {
        onTap()
    }

    override func draw(_ dirtyRect: NSRect) {
        let capsule = NSBezierPath(
            roundedRect: bounds,
            xRadius: bounds.height / 2,
            yRadius: bounds.height / 2
        )
        DiagnosticOverlayView.severityColor(for: severity, dark: dark)
            .withAlphaComponent(hovering ? 0.18 : 0.12)
            .setFill()
        capsule.fill()
    }
}

@MainActor
final class IssueDetailRowView: NSView {
    let diagnostic: Diagnostic
    private let onSelect: () -> Void

    init(diagnostic: Diagnostic, onSelect: @escaping () -> Void) {
        self.diagnostic = diagnostic
        self.onSelect = onSelect
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(diagnostic.message)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    override var acceptsFirstResponder: Bool { true }

    override func mouseDown(with event: NSEvent) {
        onSelect()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76 || event.keyCode == 49 {
            onSelect()
        } else {
            super.keyDown(with: event)
        }
    }

    override func accessibilityPerformPress() -> Bool {
        onSelect()
        return true
    }
}

@MainActor
final class IssueDetailView: NSView {
    var width: CGFloat = 0
    var contentHeight: CGFloat = 0
    private var rowViews: [IssueDetailRowView] = []
    private let onEscape: () -> Void

    init(
        diagnostics: [Diagnostic],
        actions: @escaping (Diagnostic) -> [ServerCodeAction],
        fix: @escaping (ServerCodeAction) -> Void,
        onSelect: @escaping (Diagnostic) -> Void,
        onEscape: @escaping () -> Void
    ) {
        self.onEscape = onEscape
        let headerFont = NSFont.systemFont(ofSize: 11, weight: .semibold)
        let issueFont = NSFont.systemFont(ofSize: 13)
        let noteFont = NSFont.systemFont(ofSize: 12)
        let actionsByDiagnostic = Dictionary(
            uniqueKeysWithValues: diagnostics.map { ($0, actions($0)) }
        )
        func textWidth(_ message: String, font: NSFont) -> CGFloat {
            (message as NSString).size(withAttributes: [.font: font]).width
        }
        func hasFix(_ diagnostic: Diagnostic) -> Bool {
            actionsByDiagnostic[diagnostic] != nil && !(actionsByDiagnostic[diagnostic]?.isEmpty ?? true)
        }
        var maxRight: CGFloat = 16 + textWidth(
            diagnostics.count == 1 ? "1 Issue" : "\(diagnostics.count) Issues",
            font: headerFont
        )
        for diagnostic in diagnostics {
            if diagnostic.severity == .note {
                maxRight = max(maxRight, 50 + textWidth(diagnostic.message, font: noteFont))
            } else {
                maxRight = max(
                    maxRight,
                    32 + textWidth(diagnostic.message, font: issueFont) + (hasFix(diagnostic) ? 60 : 0)
                )
            }
        }
        width = min(460, max(300, maxRight + 16))
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 1))
        wantsLayer = true
        func measuredHeight(_ message: String, font: NSFont, textWidth: CGFloat) -> CGFloat {
            let field = NSTextField(wrappingLabelWithString: message)
            field.font = font
            return ceil(field.cell?.cellSize(
                forBounds: NSRect(x: 0, y: 0, width: max(1, textWidth), height: .greatestFiniteMagnitude)
            ).height ?? ceil(font.ascender - font.descender))
        }
        func symbolImage(_ name: String, pointSize: CGFloat, color: NSColor) -> NSImage? {
            let configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .regular)
                .applying(.init(paletteColors: [color]))
            return NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(configuration)
        }
        func addSymbol(to parent: NSView, name: String, x: CGFloat, y: CGFloat, pointSize: CGFloat, color: NSColor) {
            guard let image = symbolImage(name, pointSize: pointSize, color: color) else { return }
            let icon = NSImageView(image: image)
            icon.imageScaling = .scaleProportionallyUpOrDown
            icon.frame = NSRect(x: x, y: y, width: image.size.width, height: image.size.height)
            parent.addSubview(icon)
        }
        let headerText = diagnostics.count == 1 ? "1 Issue" : "\(diagnostics.count) Issues"
        let header = NSTextField(labelWithString: headerText)
        header.font = headerFont
        header.textColor = .secondaryLabelColor
        header.drawsBackground = false
        header.isBezeled = false
        header.isSelectable = false
        let headerHeight = ceil(headerFont.ascender - headerFont.descender)
        header.frame = NSRect(x: 16, y: 16, width: width - 32, height: headerHeight)
        addSubview(header)
        var y: CGFloat = 16 + headerHeight + 8
        var firstIssue = true
        func layoutIssue(_ diagnostic: Diagnostic) {
            if !firstIssue { y += 10 }
            firstIssue = false
            let fixAvailable = hasFix(diagnostic) ? (actionsByDiagnostic[diagnostic]?.first) : nil
            let textAreaWidth = width - 32 - 16 - (fixAvailable != nil ? 60 : 0)
            let height = measuredHeight(diagnostic.message, font: issueFont, textWidth: textAreaWidth)
            let row = IssueDetailRowView(diagnostic: diagnostic) { onSelect(diagnostic) }
            row.frame = NSRect(x: 0, y: y, width: width, height: height)
            let symbolName: String = switch diagnostic.severity {
            case .error: "xmark.octagon.fill"
            case .warning: "exclamationmark.triangle.fill"
            case .note: "info.circle.fill"
            }
            let firstLineHeight = ceil(issueFont.ascender - issueFont.descender)
            addSymbol(
                to: row,
                name: symbolName,
                x: 16,
                y: floor((firstLineHeight - 16) / 2),
                pointSize: 13,
                color: DiagnosticOverlayView.severityColor(for: diagnostic.severity, dark: false)
            )
            let field = NSTextField(wrappingLabelWithString: diagnostic.message)
            field.font = issueFont
            field.textColor = .labelColor
            field.lineBreakMode = .byWordWrapping
            field.maximumNumberOfLines = 0
            field.drawsBackground = false
            field.isBezeled = false
            field.isSelectable = false
            field.frame = NSRect(x: 32, y: 0, width: textAreaWidth, height: height)
            row.addSubview(field)
            if let fixAvailable {
                let button = FixActionButton(codeAction: fixAvailable) { action in fix(action) }
                button.controlSize = .small
                button.frame = NSRect(x: width - 16 - 52, y: floor((height - 22) / 2), width: 52, height: 22)
                row.addSubview(button)
            }
            addSubview(row)
            rowViews.append(row)
            y += height
        }
        func layoutNote(_ diagnostic: Diagnostic, first: Bool) {
            y += 4
            let textAreaWidth = width - 50 - 16
            let height = measuredHeight(diagnostic.message, font: noteFont, textWidth: textAreaWidth)
            let row = IssueDetailRowView(diagnostic: diagnostic) { onSelect(diagnostic) }
            row.frame = NSRect(x: 0, y: y, width: width, height: height)
            let firstLineHeight = ceil(noteFont.ascender - noteFont.descender)
            addSymbol(
                to: row,
                name: "info.circle",
                x: 32,
                y: floor((firstLineHeight - 12) / 2),
                pointSize: 11,
                color: .tertiaryLabelColor
            )
            let field = NSTextField(wrappingLabelWithString: diagnostic.message)
            field.font = noteFont
            field.textColor = .secondaryLabelColor
            field.lineBreakMode = .byWordWrapping
            field.maximumNumberOfLines = 0
            field.drawsBackground = false
            field.isBezeled = false
            field.isSelectable = false
            field.frame = NSRect(x: 50, y: 0, width: textAreaWidth, height: height)
            row.addSubview(field)
            addSubview(row)
            rowViews.append(row)
            y += height
        }
        var handledNotes: Set<UUID> = []
        for issue in diagnostics where issue.severity != .note {
            layoutIssue(issue)
            for note in diagnostics where note.severity == .note && note.parentID == issue.id {
                layoutNote(note, first: handledNotes.isEmpty)
                handledNotes.insert(note.id)
            }
        }
        for note in diagnostics where note.severity == .note && handledNotes.contains(note.id) == false {
            layoutNote(note, first: true)
        }
        contentHeight = y + 16
        frame = NSRect(x: 0, y: 0, width: width, height: contentHeight)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onEscape()
        } else {
            super.keyDown(with: event)
        }
    }

    func focusableRow() -> IssueDetailRowView? {
        rowViews.first
    }

#if QUILL_AUTOMATION
    func rowDetails() -> [[String: Any]] {
        rowViews.map { row in
            [
                "message": row.diagnostic.message,
                "severity": DiagnosticOverlayView.severityWord(row.diagnostic.severity),
                "frame": [
                    "x": row.frame.minX,
                    "y": row.frame.minY,
                    "width": row.frame.width,
                    "height": row.frame.height,
                ],
            ]
        }
    }
#endif
}


@MainActor
final class FixActionButton: NSButton {
    private let handler: (ServerCodeAction) -> Void
    private let codeAction: ServerCodeAction

    init(codeAction: ServerCodeAction, handler: @escaping (ServerCodeAction) -> Void) {
        self.codeAction = codeAction
        self.handler = handler
        super.init(frame: .zero)
        title = "Fix"
        target = self
        action = #selector(tapped)
        setButtonType(.momentaryPushIn)
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func tapped() {
        handler(codeAction)
    }
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
