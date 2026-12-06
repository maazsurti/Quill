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

    func attach(_ controller: TextViewController) {
        guard self.controller !== controller else { return }
        self.controller = controller
        overlay.attach(controller: controller)
        guard overlay.superview !== controller.view else { return }
        overlay.frame = controller.view.bounds
        overlay.autoresizingMask = [.width, .height]
        controller.view.addSubview(overlay)
    }

    func update(
        diagnostics: [Diagnostic],
        dark: Bool,
        service: LanguageServerService,
        fix: DiagnosticFixController
    ) {
        guard let controller else { return }
        let text = controller.textView.string as NSString
        var severities: [Int: Diagnostic.Severity] = [:]
        for diagnostic in diagnostics {
            guard let line = diagnostic.line else { continue }
            let current = severities[line]
            if current == nil || (current == .note && diagnostic.severity != .note) {
                severities[line] = diagnostic.severity
            }
        }
        var backgrounds: [DiagnosticLineBackground] = []
        for (line, severity) in severities.sorted(by: { $0.key < $1.key }) {
            guard let offset = EditorDiagnostics.offset(line: line, column: 1, in: text) else { continue }
            let color = DiagnosticOverlayView.color(for: severity, dark: dark)
                .withAlphaComponent(dark ? 0.12 : 0.07)
            backgrounds.append(DiagnosticLineBackground(offset: offset, color: color))
        }
        controller.textView.diagnosticLineBackgrounds = backgrounds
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
        overlay.reload()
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
final class DiagnosticOverlayView: NSView {
    weak var controller: TextViewController?
    weak var service: LanguageServerService?
    weak var fix: DiagnosticFixController?
    var diagnostics: [Diagnostic] = []
    var text: NSString = ""
    var dark = false

    private struct Placed {
        let line: Int
        let banner: IssueBannerView
        let textWidth: CGFloat
        let hasFixes: Bool
        let expanded: Bool
        let rows: Int
    }

    private var placed: [Placed] = []
    private var expandedLines: Set<Int> = []
    private var observedClipView: NSView?

    static func color(for severity: Diagnostic.Severity, dark: Bool) -> NSColor {
        switch severity {
        case .error: .systemRed
        case .warning: dark ? .systemYellow : .systemOrange
        case .note: .systemBlue
        }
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
        for banner in placed.map(\.banner).reversed() where !banner.isHidden {
            let local = convert(point, to: banner)
            if let hit = banner.hitTest(local) { return hit }
        }
        return nil
    }

    @objc private func scrollDidChange() {
        needsLayout = true
        needsDisplay = true
    }

    @objc private func codeActionsDidChange() {
        reload()
    }

    private func grouped() -> [(line: Int, diagnostics: [Diagnostic])] {
        var lines: [Int: [Diagnostic]] = [:]
        for diagnostic in diagnostics {
            guard let line = diagnostic.line else { continue }
            lines[line, default: []].append(diagnostic)
        }
        return lines.keys.sorted().map { ($0, lines[$0] ?? []) }
    }

    private func labelFont() -> NSFont {
        let font = controller?.textView.font ?? NSFont.systemFont(ofSize: 12)
        return font.withSize(font.pointSize * 0.92)
    }

    private func toggle(_ line: Int) {
        if expandedLines.contains(line) { expandedLines.remove(line) }
        else { expandedLines.insert(line) }
        reload()
    }

    func reload() {
        for item in placed { item.banner.removeFromSuperview() }
        placed = []
        let labelFont = labelFont()
        let attributes: [NSAttributedString.Key: Any] = [.font: labelFont]
        for group in grouped() {
            let severity = group.diagnostics.first?.severity ?? .note
            let label = group.diagnostics.count > 1
                ? "\(group.diagnostics.count) Issues"
                : group.diagnostics[0].message.replacingOccurrences(of: "\n", with: " ")
            let expanded = expandedLines.contains(group.line)
            let actions: [Diagnostic: [ServerCodeAction]] = Dictionary(
                uniqueKeysWithValues: group.diagnostics.map { ($0, service?.codeActions(for: $0) ?? []) }
            )
            let line = group.line
            let banner = IssueBannerView(
                label: label,
                diagnostics: group.diagnostics,
                severity: severity,
                actions: actions,
                expanded: expanded,
                dark: dark,
                font: labelFont,
                toggle: { [weak self] in self?.toggle(line) },
                fix: { [weak self] action in self?.fix?.apply(action) }
            )
            banner.isHidden = true
            addSubview(banner)
            placed.append(Placed(
                line: line,
                banner: banner,
                textWidth: (label as NSString).size(withAttributes: attributes).width,
                hasFixes: actions.values.contains { !$0.isEmpty },
                expanded: expanded,
                rows: group.diagnostics.count
            ))
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let controller, let scrollView = controller.scrollView,
              let layoutManager = controller.textView.layoutManager else {
            for item in placed { item.banner.isHidden = true }
            return
        }
        let font = controller.textView.font ?? NSFont.systemFont(ofSize: 12)
        for item in placed {
            guard let lineStart = EditorDiagnostics.offset(line: item.line, column: 1, in: text),
                  let position = layoutManager.textLineForOffset(lineStart) else {
                item.banner.isHidden = true
                continue
            }
            let lineRect = controller.textView.convert(
                NSRect(x: 0, y: position.yPos, width: 1, height: position.height),
                to: self
            )
            guard lineRect.maxY > 0, lineRect.minY < bounds.maxY else {
                item.banner.isHidden = true
                continue
            }
            let lineEnd = layoutManager.rectsFor(range: NSRange(location: lineStart, length: position.range.length))
                .last.map { controller.textView.convert($0, to: self).maxX }
            let iconSize = min(font.pointSize, max(9, lineRect.height - 4))
            let collapsedWidth = min(320, max(64, item.textWidth + iconSize + 20))
            let width = item.expanded
                ? min(340, max(250, collapsedWidth + (item.hasFixes ? 48 : 0)))
                : collapsedWidth
            let height = item.expanded
                ? 23 + CGFloat(item.rows) * 34 + 6
                : max(18, lineRect.height - 2)
            let x = min(
                scrollView.frame.maxX - width - 8,
                max(scrollView.frame.minX + 8, (lineEnd ?? scrollView.frame.minX) + 12)
            )
            item.banner.frame = NSRect(
                x: x,
                y: lineRect.minY + (lineRect.height - height) / 2,
                width: width,
                height: height
            )
            item.banner.isHidden = false
        }
    }
}

@MainActor
final class IssueBannerView: NSView {
    private struct Row {
        let message: NSTextField
        let button: NSButton?
        let top: CGFloat
    }

    private let severity: Diagnostic.Severity
    private let expanded: Bool
    private let dark: Bool
    private let font: NSFont
    private let toggle: () -> Void
    private let fix: (ServerCodeAction) -> Void
    private let labelField: NSTextField
    private var rows: [Row] = []
    private let headerHeight: CGFloat = 23

    init(
        label: String,
        diagnostics: [Diagnostic],
        severity: Diagnostic.Severity,
        actions: [Diagnostic: [ServerCodeAction]],
        expanded: Bool,
        dark: Bool,
        font: NSFont,
        toggle: @escaping () -> Void,
        fix: @escaping (ServerCodeAction) -> Void
    ) {
        self.severity = severity
        self.expanded = expanded
        self.dark = dark
        self.font = font
        self.toggle = toggle
        self.fix = fix
        labelField = NSTextField(labelWithString: label)
        super.init(frame: .zero)
        wantsLayer = false
        let iconSize = min(font.pointSize, 14)
        let icon = Self.icon(for: severity, size: iconSize)
        icon.frame = NSRect(x: 6, y: (headerHeight - iconSize) / 2, width: iconSize, height: iconSize)
        addSubview(icon)
        labelField.font = font
        labelField.textColor = expanded
            ? DiagnosticOverlayView.color(for: severity, dark: dark)
            : Self.foreground(for: severity)
        labelField.lineBreakMode = .byTruncatingTail
        labelField.drawsBackground = false
        labelField.isBezeled = false
        labelField.isSelectable = false
        addSubview(labelField)

        guard expanded else { return }
        for (index, diagnostic) in diagnostics.enumerated() {
            let top = headerHeight + CGFloat(index) * 34
            let itemIcon = Self.icon(for: diagnostic.severity, size: 12)
            itemIcon.frame = NSRect(x: 9, y: top + 3, width: 12, height: 12)
            addSubview(itemIcon)
            let message = NSTextField(wrappingLabelWithString: diagnostic.message)
            message.font = NSFont.systemFont(ofSize: 11)
            message.textColor = .labelColor
            message.lineBreakMode = .byWordWrapping
            message.maximumNumberOfLines = 2
            message.drawsBackground = false
            message.isBezeled = false
            message.isSelectable = false
            addSubview(message)
            var button: NSButton?
            if let available = actions[diagnostic], !available.isEmpty {
                let fixButton = FixActionButton(codeAction: available[0]) { [weak self] action in
                    self?.fix(action)
                }
                fixButton.font = NSFont.systemFont(ofSize: 11)
                fixButton.bezelStyle = .rounded
                addSubview(fixButton)
                button = fixButton
            }
            rows.append(Row(message: message, button: button, top: top))
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let leading = 6 + min(font.pointSize, 14) + 5
        labelField.frame = NSRect(
            x: leading,
            y: 2,
            width: max(0, bounds.width - leading - 6),
            height: ceil(font.ascender - font.descender)
        )
        for row in rows {
            let trailing: CGFloat = row.button == nil ? 10 : 56
            row.message.frame = NSRect(x: 27, y: row.top + 2, width: max(0, bounds.width - 27 - trailing), height: 28)
            row.button?.frame = NSRect(x: bounds.width - 8 - 44, y: row.top + 6, width: 44, height: 20)
        }
    }

    static func foreground(for severity: Diagnostic.Severity) -> NSColor {
        switch severity {
        case .error, .note: .white
        case .warning: .black
        }
    }

    private static func icon(for severity: Diagnostic.Severity, size: CGFloat) -> NSImageView {
        let name: String = switch severity {
        case .error: "exclamationmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .note: "info.circle.fill"
        }
        let color = DiagnosticOverlayView.color(for: severity, dark: false)
        let configuration = NSImage.SymbolConfiguration(pointSize: size, weight: .semibold)
            .applying(.init(paletteColors: [foreground(for: severity), color]))
        let view = NSImageView()
        view.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration)
        view.imageScaling = .scaleProportionallyUpOrDown
        return view
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        for row in rows {
            if let button = row.button, button.frame.contains(point) { return button }
        }
        return bounds.contains(point) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if bounds.contains(point) { toggle() }
    }
    override func draw(_ dirtyRect: NSRect) {
        let background = expanded ? NSColor.controlBackgroundColor : DiagnosticOverlayView.color(for: severity, dark: dark)
        background.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).fill()
        if expanded {
            let header = NSRect(x: 0, y: 0, width: bounds.width, height: headerHeight)
            DiagnosticOverlayView.color(for: severity, dark: dark).setFill()
            NSBezierPath(
                roundedRect: NSRect(x: 0, y: 0, width: bounds.width, height: headerHeight + 5),
                xRadius: 5,
                yRadius: 5
            ).fill()
            NSColor.separatorColor.setStroke()
            let line = NSBezierPath()
            line.move(to: NSPoint(x: 0, y: header.maxY))
            line.line(to: NSPoint(x: bounds.width, y: header.maxY))
            line.lineWidth = 1
            line.stroke()
        }
    }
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
