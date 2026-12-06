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
            let color = DiagnosticOverlayView.bannerColor(for: severity, dark: dark)
                .withAlphaComponent(dark ? 0.18 : 0.12)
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
        let label: String
        let banner: IssueBannerView
        let textWidth: CGFloat
        let rowTextWidth: CGFloat
        let hasFixes: Bool
        let expanded: Bool
        let rows: Int
    }

    private var placed: [Placed] = []
    private var expandedLines: Set<Int> = []
    private var observedClipView: NSView?

#if QUILL_AUTOMATION
    struct BannerFrame {
        let label: String
        let rows: Int
        let expanded: Bool
        let frame: NSRect
        let windowFrame: NSRect
    }

    func frames(forLine line: Int) -> [BannerFrame] {
        placed.filter { $0.line == line && !$0.banner.isHidden }.map { item in
            BannerFrame(
                label: item.label,
                rows: item.rows,
                expanded: item.expanded,
                frame: item.banner.frame,
                windowFrame: item.banner.convert(item.banner.bounds, to: nil)
            )
        }
    }
#endif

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
        for banner in placed.map(\.banner).reversed() where !banner.isHidden {
            if let hit = banner.hitTest(convert(local, to: banner)) { return hit }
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
                label: label,
                banner: banner,
                textWidth: (label as NSString).size(withAttributes: attributes).width,
                rowTextWidth: group.diagnostics
                    .map { ($0.message as NSString).size(withAttributes: attributes).width }
                    .max() ?? 0,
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
            let chevronSize = max(8, min(font.pointSize, 14) - 2)
            let rightEdge = scrollView.frame.maxX - 8
            let leadingEdge = max(scrollView.frame.minX + 8, (lineEnd ?? scrollView.frame.minX) + 12)
            let available = max(0, rightEdge - leadingEdge)
            let truncated = item.textWidth + iconSize + 20 > available
            let showsChevron = item.expanded || item.rows > 1 || truncated
            let reserve = iconSize + 20 + (showsChevron ? chevronSize + 6 : 0)
            let contentWidth = max(64, item.textWidth + reserve)
            let dropBelow = item.expanded && available < 260
            let cardLeading = dropBelow ? lineRect.minX : leadingEdge
            let cardAvailable = max(0, rightEdge - cardLeading)
            let needed = item.rows > 1
                ? max(item.textWidth, item.rowTextWidth + 6 + iconSize + 5 + (item.hasFixes ? 56 : 10))
                    + iconSize + 26 + chevronSize + 6
                : item.textWidth + iconSize + 26 + chevronSize + 6
            let width = item.expanded
                ? min(cardAvailable, min(520, max(260, needed)))
                : min(contentWidth, available)
            let height = item.expanded
                ? item.banner.expandedHeight(forWidth: width)
                : max(20, lineRect.height - 2)
            item.banner.showsChevron = showsChevron
            item.banner.needsLayout = true
            item.banner.frame = NSRect(
                x: item.expanded ? cardLeading : leadingEdge,
                y: item.expanded
                    ? (dropBelow ? lineRect.maxY : lineRect.minY)
                    : lineRect.minY + (lineRect.height - height) / 2,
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
        let icon: NSImageView
        let message: NSTextField
        let button: NSButton?
    }

    private let severity: Diagnostic.Severity
    private let expanded: Bool
    private let singleExpanded: Bool
    private let dark: Bool
    private let font: NSFont
    private let toggle: () -> Void
    private let fix: (ServerCodeAction) -> Void
    private let labelField: NSTextField
    private let headerIcon: NSImageView
    private let chevron: NSImageView
    private let iconSize: CGFloat
    private let chevronSize: CGFloat
    var showsChevron = true
    private var rows: [Row] = []
    private var rowHeights: [CGFloat] = []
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
        singleExpanded = expanded && diagnostics.count == 1
        self.dark = dark
        self.font = font
        self.toggle = toggle
        self.fix = fix
        labelField = NSTextField(labelWithString: label)
        let size = min(font.pointSize, 14)
        iconSize = expanded ? max(size, 14) : size
        chevronSize = max(8, size - 2)
        let card = expanded
        headerIcon = Self.icon(for: severity, size: size, dark: dark, plain: card)
        let foreground = card ? NSColor.labelColor : Self.foreground(for: severity)
        chevron = Self.chevron(expanded: expanded, size: chevronSize, color: foreground)
        super.init(frame: .zero)
        wantsLayer = true
        if expanded {
            layer?.shadowColor = NSColor.black.cgColor
            layer?.shadowOpacity = dark ? 0.45 : 0.18
            layer?.shadowRadius = 8
            layer?.shadowOffset = NSSize(width: 0, height: -3)
            layer?.masksToBounds = false
        }
        headerIcon.frame = NSRect(x: 6, y: (headerHeight - iconSize) / 2, width: iconSize, height: iconSize)
        addSubview(headerIcon)
        labelField.font = font
        labelField.textColor = foreground
        labelField.lineBreakMode = singleExpanded ? .byWordWrapping : .byTruncatingTail
        labelField.maximumNumberOfLines = singleExpanded ? 0 : 1
        labelField.drawsBackground = false
        labelField.isBezeled = false
        labelField.isSelectable = false
        addSubview(labelField)
        addSubview(chevron)

        guard expanded, !singleExpanded else { return }
        let leading = 6 + iconSize + 5
        for diagnostic in diagnostics {
            let itemIcon = Self.icon(for: diagnostic.severity, size: iconSize, dark: dark, plain: true)
            itemIcon.frame = NSRect(x: 6, y: headerHeight + 2, width: iconSize, height: iconSize)
            addSubview(itemIcon)
            let message = NSTextField(wrappingLabelWithString: diagnostic.message)
            message.font = font
            message.textColor = .labelColor
            message.lineBreakMode = .byWordWrapping
            message.maximumNumberOfLines = 0
            message.drawsBackground = false
            message.isBezeled = false
            message.isSelectable = false
            message.frame = NSRect(x: leading, y: headerHeight + 2, width: 1, height: 1)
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
            rows.append(Row(icon: itemIcon, message: message, button: button))
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    func expandedHeight(forWidth width: CGFloat) -> CGFloat {
        guard expanded else { return 0 }
        let leading = 6 + iconSize + 5
        let trailing = showsChevron ? chevronSize + 4 : 0
        if singleExpanded {
            let wrapWidth = max(1, width - leading - 6 - trailing)
            let textHeight = (labelField.stringValue as NSString).boundingRect(
                with: NSSize(width: wrapWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: font]
            ).height
            return max(headerHeight, ceil(textHeight) + 6)
        }
        var y = headerHeight + 2
        rowHeights = []
        for row in rows {
            let rowTrailing: CGFloat = row.button == nil ? 10 : 56
            let textWidth = max(1, width - leading - rowTrailing)
            let height = ceil((row.message.stringValue as NSString).boundingRect(
                with: NSSize(width: textWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: font]
            ).height)
            rowHeights.append(height)
            y += height + 4
        }
        return max(headerHeight, y - 4 + 6)
    }

    override func layout() {
        super.layout()
        let leading = 6 + iconSize + 5
        let trailing = showsChevron ? chevronSize + 4 : 0
        let lineHeight = ceil(font.ascender - font.descender)
        headerIcon.frame = NSRect(
            x: 6,
            y: singleExpanded ? 3 : expanded ? (headerHeight - iconSize) / 2 : (bounds.height - iconSize) / 2,
            width: iconSize,
            height: iconSize
        )
        labelField.frame = NSRect(
            x: leading,
            y: singleExpanded ? 3 : 2,
            width: max(0, bounds.width - leading - 6 - trailing),
            height: singleExpanded ? max(0, bounds.height - 6) : lineHeight
        )
        chevron.isHidden = !showsChevron
        chevron.frame = NSRect(
            x: bounds.width - 6 - chevronSize,
            y: singleExpanded ? 3 : expanded ? (headerHeight - chevronSize) / 2 : (bounds.height - chevronSize) / 2,
            width: chevronSize,
            height: chevronSize
        )
        if expanded {
            layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: 5, cornerHeight: 5, transform: nil)
        }
        var y = headerHeight + 2
        for (index, row) in rows.enumerated() {
            let height = index < rowHeights.count ? rowHeights[index] : 28
            let rowTrailing: CGFloat = row.button == nil ? 10 : 56
            row.message.frame = NSRect(
                x: leading,
                y: y,
                width: max(0, bounds.width - leading - rowTrailing),
                height: height
            )
            row.icon.frame = NSRect(
                x: 6,
                y: y + (lineHeight - iconSize) / 2,
                width: iconSize,
                height: iconSize
            )
            row.button?.frame = NSRect(
                x: bounds.width - 8 - 44,
                y: y + (height - 20) / 2,
                width: 44,
                height: 20
            )
            y += height + 4
        }
    }

    static func foreground(for severity: Diagnostic.Severity) -> NSColor {
        switch severity {
        case .error, .note: .white
        case .warning: .black
        }
    }

    private static func chevron(expanded: Bool, size: CGFloat, color: NSColor) -> NSImageView {
        let configuration = NSImage.SymbolConfiguration(pointSize: size, weight: .semibold)
            .applying(.init(paletteColors: [color]))
        let view = NSImageView()
        view.image = NSImage(
            systemSymbolName: expanded ? "chevron.up" : "chevron.down",
            accessibilityDescription: nil
        )?.withSymbolConfiguration(configuration)
        view.imageScaling = .scaleProportionallyUpOrDown
        return view
    }

    private static func icon(
        for severity: Diagnostic.Severity,
        size: CGFloat,
        dark: Bool,
        plain: Bool = false
    ) -> NSImageView {
        let name: String = switch severity {
        case .error: "exclamationmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .note: "info.circle.fill"
        }
        let banner = DiagnosticOverlayView.bannerColor(for: severity, dark: dark)
        let disc = DiagnosticOverlayView.color(for: severity, dark: dark)
        let palette: [NSColor] = plain
            ? [.white, disc]
            : [banner, .white]
        let configuration = NSImage.SymbolConfiguration(pointSize: size, weight: .semibold)
            .applying(.init(paletteColors: palette))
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

    private static func cardBackground(dark: Bool) -> NSColor {
        dark
            ? NSColor(srgbRed: 0.169, green: 0.169, blue: 0.18, alpha: 1)
            : NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    }

    override func draw(_ dirtyRect: NSRect) {
        let card = NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5)
        guard expanded else {
            DiagnosticOverlayView.bannerColor(for: severity, dark: dark).setFill()
            card.fill()
            return
        }
        let background = Self.cardBackground(dark: dark)
        let tint = background.blended(
            withFraction: singleExpanded ? 0.18 : 0.22,
            of: DiagnosticOverlayView.bannerColor(for: severity, dark: dark)
        ) ?? background
        if singleExpanded {
            tint.setFill()
            card.fill()
        } else {
            background.setFill()
            card.fill()
            NSGraphicsContext.current?.saveGraphicsState()
            card.addClip()
            tint.setFill()
            NSRect(x: 0, y: 0, width: bounds.width, height: headerHeight).fill()
            NSGraphicsContext.current?.restoreGraphicsState()
            NSColor.separatorColor.setStroke()
            let separator = NSBezierPath()
            separator.move(to: NSPoint(x: 0, y: headerHeight))
            separator.line(to: NSPoint(x: bounds.width, y: headerHeight))
            separator.lineWidth = 1
            separator.stroke()
        }
        NSColor.separatorColor.setStroke()
        let border = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5)
        border.lineWidth = 1
        border.stroke()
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
