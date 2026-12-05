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
        overlay.needsLayout = true
        overlay.needsDisplay = true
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

    private var banners: [IssueBannerView] = []
    private var expandedLines: Set<Int> = []
    private var observedClipView: NSView?
    private var isLayingOut = false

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
        for banner in banners.reversed() {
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
        needsLayout = true
    }

    private func grouped() -> [(line: Int, diagnostics: [Diagnostic])] {
        var lines: [Int: [Diagnostic]] = [:]
        for diagnostic in diagnostics {
            guard let line = diagnostic.line else { continue }
            lines[line, default: []].append(diagnostic)
        }
        return lines.keys.sorted().map { ($0, lines[$0] ?? []) }
    }

    override func layout() {
        super.layout()
        guard !isLayingOut else { return }
        isLayingOut = true
        defer { isLayingOut = false }
        for banner in banners { banner.removeFromSuperview() }
        banners = []
        guard let controller, let scrollView = controller.scrollView,
              let layoutManager = controller.textView.layoutManager else { return }
        let font = controller.textView.font ?? NSFont.systemFont(ofSize: 12)

        for group in grouped() {
            guard let lineStart = EditorDiagnostics.offset(line: group.line, column: 1, in: text),
                  let position = layoutManager.textLineForOffset(lineStart) else { continue }
            let lineRect = controller.textView.convert(
                NSRect(x: 0, y: position.yPos, width: 1, height: position.height),
                to: self
            )
            guard lineRect.maxY > 0, lineRect.minY < bounds.maxY else { continue }
            let lineEnd = layoutManager.rectsFor(range: NSRange(location: lineStart, length: position.range.length))
                .last.map { controller.textView.convert($0, to: self).maxX }
            let severity = group.diagnostics.first?.severity ?? .note
            let label = group.diagnostics.count > 1
                ? "\(group.diagnostics.count) Issues"
                : group.diagnostics[0].message.replacingOccurrences(of: "\n", with: " ")
            let labelFont = font.withSize(font.pointSize * 0.92)
            let attributes: [NSAttributedString.Key: Any] = [
                .font: labelFont,
                .paragraphStyle: {
                    let style = NSMutableParagraphStyle()
                    style.lineBreakMode = .byTruncatingTail
                    return style
                }()
            ]
            let textWidth = (label as NSString).size(withAttributes: attributes).width
            let iconSize = min(font.pointSize, max(9, lineRect.height - 4))
            let collapsedWidth = min(
                320,
                max(64, textWidth + iconSize + 20)
            )
            let expanded = expandedLines.contains(group.line)
            let actions: [Diagnostic: [ServerCodeAction]] = Dictionary(
                uniqueKeysWithValues: group.diagnostics.map { ($0, service?.codeActions(for: $0) ?? []) }
            )
            let hasFixes = actions.values.contains { !$0.isEmpty }
            let width = expanded ? min(340, max(250, collapsedWidth + (hasFixes ? 48 : 0))) : collapsedWidth
            let height = expanded
                ? 23 + CGFloat(group.diagnostics.count) * 34 + 6
                : max(18, lineRect.height - 2)
            let x = min(
                scrollView.frame.maxX - width - 8,
                max(scrollView.frame.minX + 8, (lineEnd ?? scrollView.frame.minX) + 12)
            )
            let banner = IssueBannerView(
                label: label,
                diagnostics: group.diagnostics,
                severity: severity,
                actions: actions,
                expanded: expanded,
                dark: dark,
                font: labelFont,
                toggle: { [weak self] in
                    guard let self else { return }
                    if expandedLines.contains(group.line) { expandedLines.remove(group.line) }
                    else { expandedLines.insert(group.line) }
                    needsLayout = true
                },
                fix: { [weak self] action in
                    self?.fix?.apply(action)
                }
            )
            banner.frame = NSRect(
                x: x,
                y: lineRect.minY + (lineRect.height - height) / 2,
                width: width,
                height: height
            )
            addSubview(banner)
            banners.append(banner)
        }
    }
}

@MainActor
final class IssueBannerView: NSView {
    private let diagnostics: [Diagnostic]
    private let severity: Diagnostic.Severity
    private let actions: [Diagnostic: [ServerCodeAction]]
    private let expanded: Bool
    private let dark: Bool
    private let font: NSFont
    private let toggle: () -> Void
    private let fix: (ServerCodeAction) -> Void
    private var fixButtons: [NSButton] = []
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
        self.diagnostics = diagnostics
        self.severity = severity
        self.actions = actions
        self.expanded = expanded
        self.dark = dark
        self.font = font
        self.toggle = toggle
        self.fix = fix
        super.init(frame: .zero)
        wantsLayer = false
        let icon = Self.icon(for: severity, size: min(font.pointSize, 14))
        icon.frame = NSRect(x: 6, y: (headerHeight - min(font.pointSize, 14)) / 2,
                            width: min(font.pointSize, 14), height: min(font.pointSize, 14))
        addSubview(icon)
        let labelField = NSTextField(labelWithString: label)
        labelField.font = font
        labelField.textColor = expanded
            ? DiagnosticOverlayView.color(for: severity, dark: dark)
            : Self.foreground(for: severity)
        labelField.lineBreakMode = .byTruncatingTail
        labelField.drawsBackground = false
        labelField.isBezeled = false
        labelField.isSelectable = false
        labelField.frame = NSRect(
            x: 6 + min(font.pointSize, 14) + 5,
            y: (headerHeight - ceil(font.ascender - font.descender)) / 2,
            width: 0,
            height: ceil(font.ascender - font.descender)
        )
        labelField.translatesAutoresizingMaskIntoConstraints = false
        addSubview(labelField)
        NSLayoutConstraint.activate([
            labelField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6 + min(font.pointSize, 14) + 5),
            labelField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            labelField.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            labelField.heightAnchor.constraint(equalToConstant: ceil(font.ascender - font.descender))
        ])

        guard expanded else { return }
        for (index, diagnostic) in diagnostics.enumerated() {
            let row = NSRect(x: 0, y: headerHeight + CGFloat(index) * 34, width: bounds.width, height: 34)
            let itemIcon = Self.icon(for: diagnostic.severity, size: 12)
            itemIcon.frame = NSRect(x: 9, y: row.minY + 3, width: 12, height: 12)
            addSubview(itemIcon)
            let message = NSTextField(wrappingLabelWithString: diagnostic.message)
            message.font = NSFont.systemFont(ofSize: 11)
            message.textColor = .labelColor
            message.lineBreakMode = .byWordWrapping
            message.maximumNumberOfLines = 2
            message.drawsBackground = false
            message.isBezeled = false
            message.isSelectable = false
            message.translatesAutoresizingMaskIntoConstraints = false
            addSubview(message)
            let trailing: CGFloat
            if let available = actions[diagnostic], !available.isEmpty {
                let button = FixActionButton(codeAction: available[0]) { [weak self] action in
                    self?.fix(action)
                }
                button.font = NSFont.systemFont(ofSize: 11)
                button.bezelStyle = .rounded
                button.translatesAutoresizingMaskIntoConstraints = false
                addSubview(button)
                NSLayoutConstraint.activate([
                    button.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
                    button.topAnchor.constraint(equalTo: topAnchor, constant: row.minY + 6),
                    button.widthAnchor.constraint(equalToConstant: 44),
                    button.heightAnchor.constraint(equalToConstant: 20)
                ])
                fixButtons.append(button)
                trailing = 56
            } else {
                trailing = 10
            }
            NSLayoutConstraint.activate([
                message.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 27),
                message.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -trailing),
                message.topAnchor.constraint(equalTo: topAnchor, constant: row.minY + 2),
                message.heightAnchor.constraint(equalToConstant: 28)
            ])
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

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
        for button in fixButtons where button.frame.contains(point) { return button }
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
