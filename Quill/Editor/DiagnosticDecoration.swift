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
        let rows: Int
    }

    private struct LineGeometry {
        let rect: NSRect
        let end: CGFloat?
    }

    private var placed: [Placed] = []
    private var lastActionsSignature: [String] = []
    private var expandedLine: Int?
    private var fadedLines: Set<Int> = []
    private var frameAnimations: [Int: BannerFrameAnimation] = [:]
    private var observedClipView: NSView?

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
        toggle(line)
    }

    func frames(forLine line: Int) -> [BannerFrame] {
        placed.filter { $0.line == line && !$0.banner.isHidden }.map { item in
            BannerFrame(
                label: item.label,
                rows: item.rows,
                expanded: expandedLine == item.line,
                frame: item.banner.frame,
                windowFrame: item.banner.convert(item.banner.bounds, to: nil)
            )
        }
    }

    func issueRows(forLine line: Int) -> [[String: Any]] {
        placed.filter { $0.line == line }.map { item in
            [
                "label": item.label,
                "rows": item.rows,
                "expanded": expandedLine == item.line,
                "frame": [
                    "x": item.banner.frame.minX,
                    "y": item.banner.frame.minY,
                    "width": item.banner.frame.width,
                    "height": item.banner.frame.height,
                ],
                "rowDetails": item.banner.rowDetails(),
            ]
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
        let visible = placed.map(\.banner).filter { !$0.isHidden && $0.alphaValue > 0.05 }
        var ordered = visible.filter { $0.expanded }
        ordered.append(contentsOf: visible.filter { !$0.expanded }.reversed())
        for banner in ordered {
            if let hit = banner.hitTest(convert(local, to: banner)) { return hit }
        }
        return nil
    }

    @objc private func scrollDidChange() {
        needsLayout = true
        needsDisplay = true
    }

    @objc private func codeActionsDidChange() {
        guard actionsSignature() != lastActionsSignature else { return }
        reload()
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

    private func labelFont() -> NSFont {
        let font = controller?.textView.font ?? NSFont.systemFont(ofSize: 12)
        return font.withSize(font.pointSize * 0.92)
    }

    private func toggle(_ line: Int) {
        if expandedLine == line {
            collapse(line)
        } else {
            expand(line)
        }
    }

    func reload() {
        for animation in frameAnimations.values { animation.stop() }
        frameAnimations = [:]
        for item in placed { item.banner.removeFromSuperview() }
        placed = []
        fadedLines = []
        let labelFont = labelFont()
        let attributes: [NSAttributedString.Key: Any] = [.font: labelFont]
        for group in grouped() {
            let severity = group.diagnostics.first?.severity ?? .note
            let label = group.diagnostics.count > 1
                ? "\(group.diagnostics.count) Issues"
                : group.diagnostics[0].message.replacingOccurrences(of: "\n", with: " ")
            let expanded = expandedLine == group.line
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
                    .map { diagnostic in
                        let groupIDs = Set(group.diagnostics.map(\.id))
                        let indent: CGFloat = diagnostic.severity == .note
                            && diagnostic.parentID.flatMap { groupIDs.contains($0) } == true
                            ? IssueBannerView.Metric.noteIndent : 0
                        return (diagnostic.message as NSString).size(withAttributes: attributes).width + indent
                    }
                    .max() ?? 0,
                hasFixes: actions.values.contains { !$0.isEmpty },
                rows: group.diagnostics.count
            ))
        }
        if let line = expandedLine, let item = placed.first(where: { $0.line == line }) {
            addSubview(item.banner, positioned: .above, relativeTo: nil)
        } else {
            expandedLine = nil
        }
        lastActionsSignature = actionsSignature()
        needsLayout = true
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

    private func targetFrame(for item: Placed, expanded: Bool, geometry: LineGeometry) -> NSRect {
        guard let controller, let scrollView = controller.scrollView else { return item.banner.frame }
        let lineRect = geometry.rect
        let rightEdge = scrollView.frame.maxX - IssueBannerView.inset
        let leadingEdge = max(
            scrollView.frame.minX + IssueBannerView.inset,
            (geometry.end ?? scrollView.frame.minX) + 12
        )
        let available = max(0, rightEdge - leadingEdge)
        let truncated = item.textWidth + IssueBannerView.textInset + IssueBannerView.headerTrailing > available
        let showsChevron = expanded || item.rows > 1 || truncated
        item.banner.showsChevron = showsChevron
        if expanded {
            let headerNeeded = item.textWidth
                + IssueBannerView.textInset
                + IssueBannerView.headerTrailing
                + IssueBannerView.textSlack
            let rowTrailing = item.hasFixes ? IssueBannerView.fixTrailing : IssueBannerView.inset
            let rowNeeded = item.rows > 1
                ? item.rowTextWidth + IssueBannerView.textInset + rowTrailing + IssueBannerView.textSlack
                : 0
            let dropBelow = available < 260
            let cardLeading = dropBelow ? lineRect.minX : leadingEdge
            let cardAvailable = max(0, rightEdge - cardLeading)
            let width = min(cardAvailable, min(520, max(260, max(headerNeeded, rowNeeded))))
            return NSRect(
                x: cardLeading,
                y: dropBelow ? lineRect.maxY : lineRect.minY,
                width: width,
                height: item.banner.expandedHeight(forWidth: width)
            )
        }
        let trailing = showsChevron ? IssueBannerView.headerTrailing : IssueBannerView.inset
        let width = min(
            available,
            max(64, item.textWidth + IssueBannerView.textInset + trailing + IssueBannerView.textSlack)
        )
        let height = item.banner.collapsedHeight
        return NSRect(
            x: leadingEdge,
            y: lineRect.minY + (lineRect.height - height) / 2,
            width: width,
            height: height
        )
    }

    override func layout() {
        super.layout()
        guard let controller, controller.scrollView != nil else {
            for item in placed { item.banner.isHidden = true }
            return
        }
        for item in placed {
            guard let geometry = geometry(for: item.line) else {
                item.banner.isHidden = true
                continue
            }
            guard geometry.rect.maxY > 0, geometry.rect.minY < bounds.maxY else {
                item.banner.isHidden = true
                continue
            }
            let target = targetFrame(for: item, expanded: expandedLine == item.line, geometry: geometry)
            if !fadedLines.contains(item.line) {
                item.banner.isHidden = false
            }
            if frameAnimations[item.line] == nil {
                item.banner.frame = target
            }
        }
        if frameAnimations.isEmpty {
            updateFadedBanners(animated: false)
        }
    }

    private func updateFadedBanners(animated: Bool, card: NSRect? = nil) {
        guard let expandedLine,
              let expanded = placed.first(where: { $0.line == expandedLine }) else {
            fadedLines = []
            for item in placed {
                item.banner.isHidden = false
                if animated {
                    NSAnimationContext.runAnimationGroup { context in
                        context.duration = 0.16
                        context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                        item.banner.animator().alphaValue = 1
                    }
                } else {
                    item.banner.alphaValue = 1
                }
            }
            return
        }
        let cardFrame = card ?? frameAnimations[expandedLine]?.target ?? expanded.banner.frame
        var faded: Set<Int> = []
        for item in placed where item.line != expandedLine {
            if item.banner.frame.intersects(cardFrame) { faded.insert(item.line) }
        }
        fadedLines = faded
        let fadingLine = expandedLine
        for item in placed where item.line != expandedLine {
            let alpha: CGFloat = faded.contains(item.line) ? 0 : 1
            if animated {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.16
                    context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    item.banner.animator().alphaValue = alpha
                } completionHandler: {
                    guard self.expandedLine == fadingLine, self.fadedLines.contains(item.line) else { return }
                    item.banner.isHidden = true
                }
            } else {
                item.banner.alphaValue = alpha
                item.banner.isHidden = alpha == 0
            }
        }
    }

    private func expand(_ line: Int) {
        guard let item = placed.first(where: { $0.line == line }),
              let geometry = geometry(for: line) else { return }
        if let previous = expandedLine, previous != line {
            collapseImmediately(previous)
        }
        expandedLine = line
        addSubview(item.banner, positioned: .above, relativeTo: nil)
        item.banner.setExpanded(true, animated: !reduceMotion)
        let target = targetFrame(for: item, expanded: true, geometry: geometry)
        if reduceMotion {
            item.banner.frame = target
            item.banner.alphaValue = 0
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.14
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                item.banner.animator().alphaValue = 1
            }
            updateFadedBanners(animated: true, card: target)
        } else {
            item.banner.setLayoutWidth(target.width)
            animate(item, to: target, duration: 0.22, expanding: true)
            updateFadedBanners(animated: true, card: target)
        }
    }

    private func collapse(_ line: Int) {
        guard let item = placed.first(where: { $0.line == line }),
              let geometry = geometry(for: line) else { return }
        expandedLine = nil
        let target = targetFrame(for: item, expanded: false, geometry: geometry)
        item.banner.setExpanded(false, animated: !reduceMotion)
        if reduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                item.banner.animator().alphaValue = 0
            } completionHandler: {
                item.banner.frame = target
                item.banner.finishCollapse()
                item.banner.alphaValue = 0
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.12
                    item.banner.animator().alphaValue = 1
                }
            }
            updateFadedBanners(animated: true)
        } else {
            item.banner.setLayoutWidth(item.banner.frame.width)
            animate(item, to: target, duration: 0.16, expanding: false)
            updateFadedBanners(animated: true)
        }
    }

    private func collapseImmediately(_ line: Int) {
        guard let item = placed.first(where: { $0.line == line }) else { return }
        frameAnimations[line]?.stop()
        frameAnimations[line] = nil
        item.banner.setExpanded(false, animated: false)
        item.banner.setLayoutWidth(nil)
        item.banner.finishCollapse()
        if let geometry = geometry(for: line) {
            item.banner.frame = targetFrame(for: item, expanded: false, geometry: geometry)
        }
    }

    private func animate(_ item: Placed, to target: NSRect, duration: TimeInterval, expanding: Bool) {
        frameAnimations[item.line]?.stop()
        let animation = BannerFrameAnimation(from: item.banner.frame, to: target, duration: duration) { [weak banner = item.banner] frame in
            banner?.frame = frame
        }
        animation.onEnd { [weak self] in
            self?.finish(animation, item: item, target: target, expanding: expanding)
        }
        frameAnimations[item.line] = animation
        animation.start()
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64((duration + 0.08) * 1_000_000_000))
            self?.finish(animation, item: item, target: target, expanding: expanding)
        }
    }

    private func finish(
        _ animation: BannerFrameAnimation,
        item: Placed,
        target: NSRect,
        expanding: Bool
    ) {
        guard frameAnimations[item.line] === animation else { return }
        frameAnimations[item.line] = nil
        let banner = item.banner
        banner.frame = target
        banner.setLayoutWidth(nil)
        banner.layoutSubtreeIfNeeded()
        if !expanding { banner.finishCollapse() }
        needsLayout = true
    }
}

@MainActor
fileprivate final class BannerFrameAnimation: NSAnimation {
    private let from: NSRect
    private let to: NSRect
    private let apply: (NSRect) -> Void
    let target: NSRect
    private var completion: (() -> Void)?
    private var finished = false

    init(from: NSRect, to: NSRect, duration: TimeInterval, apply: @escaping (NSRect) -> Void) {
        self.from = from
        self.to = to
        self.target = to
        self.apply = apply
        super.init(duration: duration, animationCurve: .linear)
        animationBlockingMode = .nonblocking
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var currentProgress: NSAnimation.Progress {
        get { super.currentProgress }
        set {
            super.currentProgress = newValue
            let progress = CGFloat(newValue)
            let eased = 1 - pow(1 - progress, 3)
            apply(NSRect(
                x: from.minX + (to.minX - from.minX) * eased,
                y: from.minY + (to.minY - from.minY) * eased,
                width: from.width + (to.width - from.width) * eased,
                height: from.height + (to.height - from.height) * eased
            ))
            if newValue >= 1, !finished {
                finished = true
                let body = completion
                completion = nil
                body?()
            }
        }
    }

    func onEnd(_ body: @escaping () -> Void) {
        completion = body
    }

    override func stop() {
        finished = true
        completion = nil
        super.stop()
    }
}

@MainActor
final class IssueBannerView: NSView {
    enum Metric {
        static let inset: CGFloat = 12
        static let topInset: CGFloat = 8
        static let bottomInset: CGFloat = 8
        static let headerBottomPadding: CGFloat = 8
        static let separatorGap: CGFloat = 6
        static let issueTopPadding: CGFloat = 4
        static let groupGap: CGFloat = 6
        static let noteTopPadding: CGFloat = 2
        static let noteIndent: CGFloat = 22
        static let lineSpacing: CGFloat = 2
        static let gap: CGFloat = 4
        static let icon: CGFloat = 14
        static let iconText: CGFloat = 8
        static let chevron: CGFloat = 12
        static let corner: CGFloat = 6
        static let fix: CGFloat = 44
        static let textSlack: CGFloat = 4
    }

    static let inset = Metric.inset
    static let chevronSize = Metric.chevron
    static let textInset = Metric.inset + Metric.icon + Metric.iconText
    static let headerTrailing = Metric.inset + Metric.chevron + Metric.gap
    static let fixTrailing = Metric.inset + Metric.fix + Metric.gap
    static let textSlack = Metric.textSlack

    private struct Row {
        let icon: NSImageView
        let message: NSTextField
        let button: NSButton?
        let indent: CGFloat
        let topGap: CGFloat
    }

    private struct DisplayRow {
        let diagnostic: Diagnostic
        let indent: CGFloat
        let topGap: CGFloat
    }

    private static func displayRows(_ diagnostics: [Diagnostic]) -> [DisplayRow] {
        var result: [DisplayRow] = []
        var handledNotes: Set<UUID> = []
        var firstGroup = true
        func groupTopGap() -> CGFloat {
            firstGroup ? 0 : Metric.issueTopPadding + Metric.groupGap
        }
        for issue in diagnostics where issue.severity != .note {
            result.append(DisplayRow(diagnostic: issue, indent: 0, topGap: groupTopGap()))
            firstGroup = false
            var firstNote = true
            for note in diagnostics where note.severity == .note && note.parentID == issue.id {
                result.append(DisplayRow(
                    diagnostic: note,
                    indent: Metric.noteIndent,
                    topGap: firstNote ? Metric.issueTopPadding : Metric.noteTopPadding
                ))
                firstNote = false
                handledNotes.insert(note.id)
            }
        }
        for note in diagnostics where note.severity == .note && handledNotes.contains(note.id) == false {
            result.append(DisplayRow(diagnostic: note, indent: 0, topGap: groupTopGap()))
            firstGroup = false
        }
        return result
    }

    private let severity: Diagnostic.Severity
    private let single: Bool
    private let dark: Bool
    private let font: NSFont
    private let lineHeight: CGFloat
    private let toggle: () -> Void
    private let fix: (ServerCodeAction) -> Void
    private let content = FlippedView()
    private let labelField: NSTextField
    private let headerIcon: NSImageView
    private let chevron: NSImageView
    private var rows: [Row] = []
    private var rowHeights: [CGFloat] = []
    private var layoutWidth: CGFloat?
    private var fadeToken = 0
    var showsChevron = true
    private(set) var expanded: Bool
    private var cardAppearance: Bool
    let collapsedHeight: CGFloat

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
        single = diagnostics.count == 1
        self.dark = dark
        self.font = font
        lineHeight = ceil(font.ascender - font.descender)
        collapsedHeight = max(20, lineHeight + 2)
        self.expanded = expanded
        cardAppearance = expanded
        self.toggle = toggle
        self.fix = fix
        labelField = NSTextField(labelWithString: label)
        headerIcon = Self.icon(for: severity, size: Metric.icon, dark: dark, plain: expanded)
        chevron = Self.chevron(size: Metric.chevron, color: expanded ? .labelColor : Self.foreground(for: severity))
        super.init(frame: .zero)
        wantsLayer = true
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = expanded ? (dark ? 0.45 : 0.18) : 0
        layer?.shadowRadius = 8
        layer?.shadowOffset = NSSize(width: 0, height: -3)
        layer?.masksToBounds = false
        content.wantsLayer = true
        content.layer?.masksToBounds = true
        addSubview(content)
        content.addSubview(headerIcon)
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineSpacing = Metric.lineSpacing
        labelField.attributedStringValue = NSAttributedString(
            string: label,
            attributes: [.font: font, .paragraphStyle: paragraphStyle]
        )
        labelField.font = font
        labelField.textColor = expanded ? .labelColor : Self.foreground(for: severity)
        labelField.lineBreakMode = single && !expanded ? .byTruncatingTail : .byWordWrapping
        labelField.maximumNumberOfLines = single && expanded ? 0 : 1
        labelField.drawsBackground = false
        labelField.isBezeled = false
        labelField.isSelectable = false
        content.addSubview(labelField)
        content.addSubview(chevron)

        for displayRow in Self.displayRows(diagnostics) where !single {
            let diagnostic = displayRow.diagnostic
            let itemIcon = Self.icon(for: diagnostic.severity, size: Metric.icon, dark: dark, plain: true)
            itemIcon.isHidden = !expanded
            content.addSubview(itemIcon)
            let message = NSTextField(wrappingLabelWithString: diagnostic.message)
            message.attributedStringValue = NSAttributedString(
                string: diagnostic.message,
                attributes: [.font: font, .paragraphStyle: paragraphStyle]
            )
            message.font = font
            message.textColor = .labelColor
            message.lineBreakMode = .byWordWrapping
            message.maximumNumberOfLines = 0
            message.drawsBackground = false
            message.isBezeled = false
            message.isSelectable = false
            message.isHidden = !expanded
            content.addSubview(message)
            var button: NSButton?
            if let available = actions[diagnostic], !available.isEmpty {
                let fixButton = FixActionButton(codeAction: available[0]) { [weak self] action in
                    self?.fix(action)
                }
                fixButton.font = NSFont.systemFont(ofSize: 11)
                fixButton.bezelStyle = .rounded
                fixButton.isHidden = !expanded
                content.addSubview(fixButton)
                button = fixButton
            }
            rows.append(Row(
                icon: itemIcon,
                message: message,
                button: button,
                indent: displayRow.indent,
                topGap: displayRow.topGap
            ))
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

#if QUILL_AUTOMATION
    func rowDetails() -> [[String: Any]] {
        rows.map { row in
            let width = max(1, row.message.frame.width)
            let bounding = (row.message.stringValue as NSString).boundingRect(
                with: NSSize(width: width, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: font]
            ).height
            let cell = row.message.cell?.cellSize(
                forBounds: NSRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)
            ).height ?? -1
            return [
                "message": row.message.stringValue,
                "frame": [
                    "x": row.message.frame.minX,
                    "y": row.message.frame.minY,
                    "width": row.message.frame.width,
                    "height": row.message.frame.height,
                ],
                "boundingHeight": bounding,
                "cellHeight": cell,
            ]
        }
    }
#endif

    func setLayoutWidth(_ width: CGFloat?) {
        layoutWidth = width
        needsLayout = true
    }

    func setExpanded(_ expanded: Bool, animated: Bool) {
        self.expanded = expanded
        fadeToken += 1
        let token = fadeToken
        if expanded { cardAppearance = true }
        labelField.lineBreakMode = single && expanded ? .byWordWrapping : .byTruncatingTail
        labelField.maximumNumberOfLines = single && expanded ? 0 : 1
        updateAppearance()
        updateChevron(animated: animated)
        if expanded {
            for row in rows {
                row.icon.isHidden = false
                row.message.isHidden = false
                row.button?.isHidden = false
                row.icon.alphaValue = 1
                row.message.alphaValue = 1
                row.button?.alphaValue = 1
            }
            if animated {
                for row in rows {
                    row.icon.alphaValue = 0
                    row.message.alphaValue = 0
                    row.button?.alphaValue = 0
                }
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 150_000_000)
                    guard let self, self.fadeToken == token else { return }
                    NSAnimationContext.beginGrouping()
                    NSAnimationContext.current.duration = 0.12
                    NSAnimationContext.current.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    for row in self.rows {
                        row.icon.animator().alphaValue = 1
                        row.message.animator().alphaValue = 1
                        row.button?.animator().alphaValue = 1
                    }
                    NSAnimationContext.endGrouping()
                }
            }
        } else {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = animated ? 0.06 : 0
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                for row in rows {
                    row.icon.animator().alphaValue = 0
                    row.message.animator().alphaValue = 0
                    row.button?.animator().alphaValue = 0
                }
            }
        }
        needsDisplay = true
        needsLayout = true
    }

    func finishCollapse() {
        guard !expanded else { return }
        cardAppearance = false
        for row in rows {
            row.icon.isHidden = true
            row.message.isHidden = true
            row.button?.isHidden = true
        }
        updateAppearance()
        updateChevron(animated: false)
        needsDisplay = true
        needsLayout = true
    }

    private func updateAppearance() {
        labelField.textColor = cardAppearance ? .labelColor : Self.foreground(for: severity)
        headerIcon.image = Self.iconImage(for: severity, size: Metric.icon, dark: dark, plain: cardAppearance)
        chevron.image = Self.chevronImage(
            size: Metric.chevron,
            color: cardAppearance ? .labelColor : Self.foreground(for: severity)
        )
        layer?.shadowOpacity = cardAppearance ? (dark ? 0.45 : 0.18) : 0
        needsDisplay = true
    }

    private func updateChevron(animated: Bool) {
        needsLayout = true
        guard let layer = chevron.layer else { return }
        let angle = cardAppearance ? CGFloat.pi : 0
        layer.removeAnimation(forKey: "chevron")
        if animated {
            let animation = CABasicAnimation(keyPath: "transform.rotation.z")
            animation.fromValue = layer.presentation()?.value(forKeyPath: "transform.rotation.z") ?? angle
            animation.toValue = angle
            animation.duration = 0.18
            animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(animation, forKey: "chevron")
        }
    }

    private var separatorY: CGFloat {
        Metric.topInset + lineHeight + Metric.headerBottomPadding
    }

    private func measuredRowHeight(_ row: Row, bannerWidth width: CGFloat) -> CGFloat {
        let rowTrailing = row.button == nil ? Metric.inset : Self.fixTrailing
        let rowTextWidth = max(1, width - Self.textInset - row.indent - rowTrailing)
        return ceil(row.message.cell?.cellSize(
            forBounds: NSRect(x: 0, y: 0, width: rowTextWidth, height: .greatestFiniteMagnitude)
        ).height ?? lineHeight)
    }

    private func rowPlacements(forWidth width: CGFloat) -> [(y: CGFloat, height: CGFloat)] {
        var y = separatorY + 1 + Metric.separatorGap
        var placements: [(y: CGFloat, height: CGFloat)] = []
        for row in rows {
            y += row.topGap
            let height = measuredRowHeight(row, bannerWidth: width)
            placements.append((y: y, height: height))
            y += height
        }
        return placements
    }

    func expandedHeight(forWidth width: CGFloat) -> CGFloat {
        guard expanded else { return collapsedHeight }
        let trailing = Metric.inset + (showsChevron ? Metric.chevron + Metric.gap : 0)
        let textWidth = max(1, width - Self.textInset - trailing - Metric.textSlack)
        if single {
            let textHeight = ceil(labelField.cell?.cellSize(
                forBounds: NSRect(x: 0, y: 0, width: textWidth, height: .greatestFiniteMagnitude)
            ).height ?? lineHeight)
            return max(collapsedHeight, Metric.topInset + textHeight + Metric.bottomInset)
        }
        let placements = rowPlacements(forWidth: width)
        rowHeights = placements.map(\.height)
        let contentBottom = placements.last.map { $0.y + $0.height }
            ?? (separatorY + 1 + Metric.separatorGap)
        return contentBottom + Metric.bottomInset
    }

    override func layout() {
        super.layout()
        content.frame = bounds
        let width = layoutWidth ?? bounds.width
        let headerTextWidth = max(
            0,
            width - Self.textInset - (showsChevron ? IssueBannerView.headerTrailing : Metric.inset)
        )
        let textY = floor((collapsedHeight - lineHeight) / 2)
        let headerTextY = expanded ? Metric.topInset : textY
        headerIcon.frame = NSRect(
            x: Metric.inset,
            y: headerTextY + floor((lineHeight - Metric.icon) / 2),
            width: Metric.icon,
            height: Metric.icon
        )
        labelField.frame = single && expanded
            ? NSRect(
                x: Self.textInset,
                y: headerTextY,
                width: headerTextWidth,
                height: max(0, bounds.height - headerTextY - Metric.bottomInset)
            )
            : NSRect(x: Self.textInset, y: headerTextY, width: headerTextWidth, height: lineHeight)
        chevron.isHidden = !showsChevron
        chevron.frame = NSRect(
            x: bounds.width - Metric.inset - Metric.chevron,
            y: headerTextY + floor((lineHeight - Metric.chevron) / 2),
            width: Metric.chevron,
            height: Metric.chevron
        )
        if let layer = chevron.layer {
            layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            layer.position = CGPoint(x: chevron.frame.midX, y: chevron.frame.midY)
            layer.transform = CATransform3DMakeRotation(cardAppearance ? .pi : 0, 0, 0, 1)
        }
        if expanded {
            layer?.shadowPath = CGPath(
                roundedRect: bounds,
                cornerWidth: Metric.corner,
                cornerHeight: Metric.corner,
                transform: nil
            )
        }
        let placements = rowPlacements(forWidth: width)
        for (index, row) in rows.enumerated() {
            let placement = index < placements.count
                ? placements[index]
                : (y: separatorY, height: lineHeight)
            let rowTrailing = row.button == nil ? Metric.inset : Self.fixTrailing
            row.message.frame = NSRect(
                x: Self.textInset + row.indent,
                y: placement.y,
                width: max(0, width - Self.textInset - row.indent - rowTrailing),
                height: placement.height
            )
            row.icon.frame = NSRect(
                x: Metric.inset + row.indent,
                y: placement.y + floor((lineHeight - Metric.icon) / 2),
                width: Metric.icon,
                height: Metric.icon
            )
            row.button?.frame = NSRect(
                x: width - Metric.inset - Metric.fix,
                y: placement.y + floor((placement.height - 22) / 2),
                width: Metric.fix,
                height: 22
            )
        }
    }

    static func foreground(for severity: Diagnostic.Severity) -> NSColor {
        switch severity {
        case .error, .note: .white
        case .warning: .black
        }
    }

    private static func chevron(size: CGFloat, color: NSColor) -> NSImageView {
        let view = NSImageView()
        view.image = chevronImage(size: size, color: color)
        view.imageScaling = .scaleProportionallyUpOrDown
        view.wantsLayer = true
        return view
    }

    private static func chevronImage(size: CGFloat, color: NSColor) -> NSImage? {
        let configuration = NSImage.SymbolConfiguration(pointSize: size, weight: .semibold)
            .applying(.init(paletteColors: [color]))
        return NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration)
    }

    private static func icon(
        for severity: Diagnostic.Severity,
        size: CGFloat,
        dark: Bool,
        plain: Bool = false
    ) -> NSImageView {
        let view = NSImageView()
        view.image = iconImage(for: severity, size: size, dark: dark, plain: plain)
        view.imageScaling = .scaleProportionallyUpOrDown
        return view
    }

    private static func iconImage(
        for severity: Diagnostic.Severity,
        size: CGFloat,
        dark: Bool,
        plain: Bool = false
    ) -> NSImage? {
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
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard bounds.contains(point) else { return nil }
        if expanded {
            for row in rows {
                if let button = row.button,
                   !button.isHidden,
                   button.alphaValue > 0.05,
                   button.frame.contains(point) {
                    return button
                }
            }
        }
        return self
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
        let card = NSBezierPath(roundedRect: bounds, xRadius: Metric.corner, yRadius: Metric.corner)
        guard cardAppearance else {
            DiagnosticOverlayView.bannerColor(for: severity, dark: dark).setFill()
            card.fill()
            return
        }
        let background = Self.cardBackground(dark: dark)
        let tint = background.blended(
            withFraction: single ? 0.18 : 0.22,
            of: DiagnosticOverlayView.bannerColor(for: severity, dark: dark)
        ) ?? background
        if single {
            tint.setFill()
            card.fill()
        } else {
            background.setFill()
            card.fill()
            NSGraphicsContext.current?.saveGraphicsState()
            card.addClip()
            tint.setFill()
            NSRect(x: 0, y: 0, width: bounds.width, height: separatorY).fill()
            NSGraphicsContext.current?.restoreGraphicsState()
            NSColor.separatorColor.setStroke()
            let separator = NSBezierPath()
            separator.move(to: NSPoint(x: 0, y: separatorY))
            separator.line(to: NSPoint(x: bounds.width, y: separatorY))
            separator.lineWidth = 1
            separator.stroke()
        }
        NSColor.separatorColor.setStroke()
        let border = NSBezierPath(
            roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
            xRadius: Metric.corner,
            yRadius: Metric.corner
        )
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

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
