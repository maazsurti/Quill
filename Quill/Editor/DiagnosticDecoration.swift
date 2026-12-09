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
        overlay.openPanelAtCaret()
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
final class DiagnosticOverlayView: NSView {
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
    private var appearingLines: Set<Int> = []
    private var fadingOutCapsules: [IssueCapsuleView] = []
    private var barFrames: [(rect: NSRect, severity: Diagnostic.Severity)] = []
    private var panelWindow: NSPanel?
    private weak var panelChrome: IssuePanelChromeView?
    private weak var openContentView: IssuePanelContentView?
    private var openLine: Int?
    private var panelAnchor: NSPoint = NSPoint(x: 0, y: 1)
    private var eventMonitor: Any?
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

    func reload() {
        let previousPanelKeys = openContentView?.rowKeys() ?? []
        let wasOpenLine = openLine
        let previous = placed.map {
            (line: $0.line, capsule: $0.capsule, frame: $0.capsule.frame, hidden: $0.capsule.isHidden)
        }
        for capsule in fadingOutCapsules { capsule.removeFromSuperview() }
        fadingOutCapsules = []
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
                onTap: { [weak self] in self?.togglePanel(line: line) }
            )
            capsule.isHidden = true
            addSubview(capsule)
            placed.append(Placed(line: line, severity: severity, diagnostics: group.diagnostics, capsule: capsule))
        }
        lastActionsSignature = actionsSignature()
        let newLines = Set(placed.map(\.line))
        let previousLines = Set(previous.map(\.line))
        appearingLines = newLines.subtracting(previousLines)
        for item in placed where appearingLines.contains(item.line) {
            item.capsule.layer?.opacity = 0
            if reduceMotion == false {
                item.capsule.layer?.transform = CATransform3DMakeTranslation(0, -IssueMotion.rowRise, 0)
            }
        }
        for old in previous where newLines.contains(old.line) == false && old.hidden == false && old.frame.width > 0 {
            old.capsule.frame = old.frame
            old.capsule.isHidden = false
            old.capsule.layer?.removeAllAnimations()
            old.capsule.layer?.opacity = 1
            old.capsule.layer?.transform = CATransform3DIdentity
            addSubview(old.capsule)
            fadingOutCapsules.append(old.capsule)
            animateCapsuleOut(old.capsule)
        }
        needsLayout = true
        needsDisplay = true
        if let wasOpenLine {
            if placed.contains(where: { $0.line == wasOpenLine }) {
                openLine = wasOpenLine
                rebuildPanelContent(previousKeys: previousPanelKeys)
            } else {
                closePanel(animated: false)
            }
        }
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
            if appearingLines.contains(item.line) {
                appearingLines.remove(item.line)
                animateCapsuleIn(placed[index].capsule)
            }
        }
        barFrames = bars
        if let openLine, let panelWindow, let content = openContentView,
           let item = placed.first(where: { $0.line == openLine }) {
            if item.capsule.isHidden {
                closePanel(animated: false)
            } else if let frame = panelFrame(for: item.capsule, width: content.width, height: min(content.contentHeight, 420)),
                      panelWindow.frame != frame {
                panelWindow.setFrame(frame, display: true)
                panelChrome?.frame = NSRect(origin: .zero, size: frame.size)
            }
        }
        needsDisplay = true
    }

    private func animateCapsuleIn(_ capsule: IssueCapsuleView) {
        guard let layer = capsule.layer else { return }
        layer.removeAllAnimations()
        let duration = reduceMotion ? IssueMotion.reducedFadeDuration : IssueMotion.rowFadeDuration
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = duration
        fade.fillMode = .both
        fade.isRemovedOnCompletion = false
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(fade, forKey: "capsuleInFade")
        if reduceMotion == false {
            let rise = CABasicAnimation(keyPath: "transform")
            rise.fromValue = CATransform3DMakeTranslation(0, -IssueMotion.rowRise, 0)
            rise.toValue = CATransform3DIdentity
            rise.duration = duration
            rise.fillMode = .both
            rise.isRemovedOnCompletion = false
            rise.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(rise, forKey: "capsuleInRise")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak layer] in
            layer?.removeAnimation(forKey: "capsuleInFade")
            layer?.removeAnimation(forKey: "capsuleInRise")
            layer?.opacity = 1
            layer?.transform = CATransform3DIdentity
        }
    }

    private func animateCapsuleOut(_ capsule: IssueCapsuleView) {
        guard let layer = capsule.layer else { return }
        let duration = reduceMotion ? IssueMotion.reducedFadeDuration : IssueMotion.removeDuration
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = duration
        fade.fillMode = .both
        fade.isRemovedOnCompletion = false
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(fade, forKey: "capsuleOutFade")
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak capsule] in
            capsule?.layer?.removeAnimation(forKey: "capsuleOutFade")
            capsule?.removeFromSuperview()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        for bar in barFrames {
            Self.severityColor(for: bar.severity, dark: dark).setFill()
            bar.rect.fill()
        }
    }

    private func togglePanel(line: Int) {
        if openLine == line {
            closePanel()
        } else {
            openPanel(line: line)
        }
    }

    func openPanelAtCaret() {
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
        openPanel(line: target)
    }

    private func editorBackground() -> NSColor {
        EditorTheme.quill(for: dark ? .dark : .light).background
    }

    private func panelFrame(for capsule: IssueCapsuleView, width: CGFloat, height: CGFloat) -> NSRect? {
        guard let scrollView = controller?.scrollView, let window = scrollView.window else { return nil }
        let visible = window.convertToScreen(scrollView.convert(scrollView.bounds, to: nil))
        let capsuleWindow = window.convertToScreen(capsule.convert(capsule.bounds, to: nil))
        var x = capsuleWindow.minX
        x = min(max(x, visible.minX + 8), max(visible.minX + 8, visible.maxX - 8 - width))
        var y = capsuleWindow.minY - 6 - height
        if y < visible.minY + 8 {
            y = capsuleWindow.maxY + 6
        }
        y = min(max(y, visible.minY + 8), max(visible.minY + 8, visible.maxY - 8 - height))
        return NSRect(x: x, y: y, width: width, height: height)
    }

    private func makePanelContent(line: Int, previousKeys: Set<String> = []) -> IssuePanelContentView? {
        guard let item = placed.first(where: { $0.line == line }) else { return nil }
        return IssuePanelContentView(
            diagnostics: item.diagnostics,
            line: line,
            actions: { [weak self] diagnostic in self?.service?.codeActions(for: diagnostic) ?? [] },
            fix: { [weak self] action in
                self?.fix?.apply(action)
                self?.closePanel()
            },
            onSelect: { [weak self] diagnostic in
                self?.select(diagnostic)
                self?.closePanel()
            },
            onEscape: { [weak self] in self?.closePanel() },
            onNavigate: { [weak self] step in self?.navigatePanel(step: step) },
            onTab: { [weak self] backwards in self?.tabPanel(backwards: backwards) }
        )
    }

    private func openPanel(line: Int) {
        guard let item = placed.first(where: { $0.line == line }) else { return }
        if panelWindow != nil, openLine != nil {
            retargetPanel(line: line, item: item)
            return
        }
        closePanel(animated: false)
        guard let content = makePanelContent(line: line),
              let frame = panelFrame(for: item.capsule, width: content.width, height: min(content.contentHeight, 420))
        else { return }
        let window = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.level = .popUpMenu
        let chrome = IssuePanelChromeView(frame: NSRect(origin: .zero, size: frame.size), dark: dark, editorBackground: editorBackground())
        window.contentView = chrome
        panelWindow = window
        panelChrome = chrome
        openLine = line
        chrome.setContent(content)
        openContentView = content
        if let parentWindow = self.window {
            parentWindow.addChildWindow(window, ordered: .above)
        }
        window.orderFrontRegardless()
        animatePanelOpen(capsule: item.capsule, frame: frame)
        content.animateRowsIn(staggered: true)
        installEventMonitor()
        focusFirstRowIfActive()
    }

    private func retargetPanel(line: Int, item: Placed) {
        guard let window = panelWindow, let chrome = panelChrome,
              let content = makePanelContent(line: line),
              let frame = panelFrame(for: item.capsule, width: content.width, height: min(content.contentHeight, 420))
        else { return }
        let oldFrame = window.frame
        openLine = line
        chrome.setContent(content)
        openContentView = content
        window.setFrame(frame, display: true)
        chrome.frame = NSRect(origin: .zero, size: frame.size)
        if reduceMotion {
            content.layer?.opacity = 0
            let animation = CABasicAnimation(keyPath: "opacity")
            animation.fromValue = 0
            animation.toValue = 1
            animation.duration = IssueMotion.reducedFadeDuration
            animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
            content.layer?.add(animation, forKey: "panelRetargetFade")
        } else if let layer = chrome.layer {
            layer.removeAllAnimations()
            var transform = CATransform3DIdentity
            transform = CATransform3DTranslate(transform, oldFrame.minX - frame.minX, oldFrame.minY - frame.minY, 0)
            transform = CATransform3DConcat(transform, CATransform3DMakeScale(oldFrame.width / frame.width, oldFrame.height / frame.height, 1))
            let spring = CASpringAnimation(keyPath: "transform")
            spring.mass = 1
            spring.stiffness = IssueMotion.springStiffness
            spring.damping = IssueMotion.springDamping
            spring.fromValue = transform
            spring.toValue = CATransform3DIdentity
            layer.add(spring, forKey: "panelRetarget")
            content.layer?.opacity = 1
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = IssueMotion.retargetCrossfadeDuration
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            content.layer?.add(fade, forKey: "panelRetargetFade")
        }
        setPanelAnchor(capsule: item.capsule, frame: frame)
        focusFirstRowIfActive()
    }

    private func rebuildPanelContent(previousKeys: Set<String>) {
        guard let line = openLine, let window = panelWindow, let chrome = panelChrome,
              let item = placed.first(where: { $0.line == line }),
              let content = makePanelContent(line: line, previousKeys: previousKeys),
              let frame = panelFrame(for: item.capsule, width: content.width, height: min(content.contentHeight, 420))
        else {
            closePanel(animated: false)
            return
        }
        let oldFrame = window.frame
        chrome.updateAppearance(dark: dark, editorBackground: editorBackground())
        chrome.setContent(content)
        openContentView = content
        window.setFrame(frame, display: true)
        chrome.frame = NSRect(origin: .zero, size: frame.size)
        if reduceMotion == false, let layer = chrome.layer {
            layer.removeAllAnimations()
            var transform = CATransform3DIdentity
            transform = CATransform3DTranslate(transform, oldFrame.minX - frame.minX, oldFrame.minY - frame.minY, 0)
            transform = CATransform3DConcat(transform, CATransform3DMakeScale(oldFrame.width / frame.width, oldFrame.height / frame.height, 1))
            let spring = CASpringAnimation(keyPath: "transform")
            spring.mass = 1
            spring.stiffness = IssueMotion.springStiffness
            spring.damping = IssueMotion.springDamping
            spring.fromValue = transform
            spring.toValue = CATransform3DIdentity
            layer.add(spring, forKey: "panelResize")
        }
        content.animateInsertedRows(previousKeys: previousKeys)
        setPanelAnchor(capsule: item.capsule, frame: frame)
    }

    private func setPanelAnchor(capsule: IssueCapsuleView, frame: NSRect) {
        guard let capsuleScreenWindow = capsule.window else { return }
        let capsuleWindow = capsuleScreenWindow.convertToScreen(capsule.convert(capsule.bounds, to: nil))
        let x = frame.width > 0 ? min(1, max(0, (capsuleWindow.minX - frame.minX) / frame.width)) : 0
        let y = frame.height > 0 ? min(1, max(0, (capsuleWindow.maxY - frame.minY) / frame.height)) : 1
        panelAnchor = NSPoint(x: x, y: y)
    }

    private func animatePanelOpen(capsule: IssueCapsuleView, frame: NSRect) {
        guard let chrome = panelChrome, let layer = chrome.layer else { return }
        setPanelAnchor(capsule: capsule, frame: frame)
        if reduceMotion {
            layer.opacity = 0
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = IssueMotion.reducedFadeDuration
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(fade, forKey: "panelOpenFade")
            return
        }
        guard let capsuleScreenWindow = capsule.window else { return }
        let capsuleWindow = capsuleScreenWindow.convertToScreen(capsule.convert(capsule.bounds, to: nil))
        let oldAnchor = layer.anchorPoint
        layer.anchorPoint = panelAnchor
        layer.position = NSPoint(
            x: layer.position.x + (panelAnchor.x - oldAnchor.x) * frame.width,
            y: layer.position.y + (panelAnchor.y - oldAnchor.y) * frame.height
        )
        layer.removeAllAnimations()
        let startScale = CATransform3DMakeScale(
            max(0.05, capsuleWindow.width / frame.width),
            max(0.05, capsuleWindow.height / frame.height),
            1
        )
        let spring = CASpringAnimation(keyPath: "transform")
        spring.mass = 1
        spring.stiffness = IssueMotion.springStiffness
        spring.damping = IssueMotion.springDamping
        spring.fromValue = startScale
        spring.toValue = CATransform3DIdentity
        layer.add(spring, forKey: "panelOpen")
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 0.25
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(fade, forKey: "panelOpenFade")
    }

    private func closePanel(animated: Bool = true) {
        guard let window = panelWindow else {
            openLine = nil
            return
        }
        removeEventMonitor()
        let line = openLine
        _ = line
        openLine = nil
        let finish = { [weak self] in
            window.orderOut(nil)
            window.parent?.removeChildWindow(window)
            guard let self, self.panelWindow === window else { return }
            self.panelWindow = nil
            self.panelChrome = nil
            self.openContentView = nil
        }
        guard animated, let chrome = panelChrome, let layer = chrome.layer else {
            finish()
            return
        }
        layer.removeAllAnimations()
        if reduceMotion {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = layer.presentation()?.opacity ?? layer.opacity
            fade.toValue = 0
            fade.duration = IssueMotion.reducedFadeDuration
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(fade, forKey: "panelCloseFade")
            DispatchQueue.main.asyncAfter(deadline: .now() + IssueMotion.reducedFadeDuration) { finish() }
        } else {
            let oldAnchor = layer.anchorPoint
            layer.anchorPoint = panelAnchor
            layer.position = NSPoint(
                x: layer.position.x + (panelAnchor.x - oldAnchor.x) * layer.bounds.width,
                y: layer.position.y + (panelAnchor.y - oldAnchor.y) * layer.bounds.height
            )
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = layer.presentation()?.opacity ?? 1
            fade.toValue = 0
            fade.duration = IssueMotion.closeDuration
            fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
            layer.add(fade, forKey: "panelCloseFade")
            let shrink = CABasicAnimation(keyPath: "transform")
            shrink.fromValue = layer.presentation()?.transform ?? CATransform3DIdentity
            shrink.toValue = CATransform3DMakeScale(0.97, 0.97, 1)
            shrink.duration = IssueMotion.closeDuration
            shrink.timingFunction = CAMediaTimingFunction(name: .easeIn)
            layer.add(shrink, forKey: "panelCloseShrink")
            DispatchQueue.main.asyncAfter(deadline: .now() + IssueMotion.closeDuration) { finish() }
        }
    }

    private func focusFirstRowIfActive() {
        guard NSApp.isActive, let row = openContentView?.focusableRow() else { return }
        row.window?.makeFirstResponder(row)
    }

    private func navigatePanel(step: Int) {
        guard let content = openContentView else { return }
        let rows = content.issueRows
        guard rows.isEmpty == false else { return }
        let current = rows.firstIndex(where: { $0.isFocusedRow }) ?? (step > 0 ? -1 : rows.count)
        let next = min(max(current + step, 0), rows.count - 1)
        rows[next].window?.makeFirstResponder(rows[next])
    }

    private func tabPanel(backwards: Bool) {
        guard let content = openContentView else { return }
        let rows = content.issueRows
        guard let currentRow = rows.first(where: { $0.isFocusedRow }) ?? content.focusedRowWithFix() else { return }
        if backwards == false, let button = currentRow.fixButton {
            button.window?.makeFirstResponder(button)
            return
        }
        navigatePanel(step: backwards ? -1 : 1)
    }

    private func installEventMonitor() {
        removeEventMonitor()
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .keyDown]) { [weak self] event in
            guard let self, let window = self.panelWindow else { return event }
            if event.type == .keyDown {
                if event.keyCode == 53 {
                    self.closePanel()
                    return nil
                }
                return event
            }
            let screenLocation = event.window?.convertToScreen(NSRect(origin: event.locationInWindow, size: .zero)).origin
                ?? event.locationInWindow
            if window.frame.contains(screenLocation) {
                return event
            }
            if self.placed.contains(where: { item in
                guard item.capsule.isHidden == false, let capsuleWindow = item.capsule.window else { return false }
                return capsuleWindow.convertToScreen(item.capsule.convert(item.capsule.bounds, to: nil)).contains(screenLocation)
            }) {
                return event
            }
            self.closePanel()
            return event
        }
    }

    private func removeEventMonitor() {
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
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
        togglePanel(line: line)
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
                "appearing": appearingLines.contains(item.line),
                "appearanceOpacity": item.capsule.layer?.presentation()?.opacity ?? item.capsule.layer?.opacity ?? 1,
                "lineEndX": item.lineEndX,
                "frame": [
                    "x": item.capsule.frame.minX,
                    "y": item.capsule.frame.minY,
                    "width": item.capsule.frame.width,
                    "height": item.capsule.frame.height,
                ],
                "panelRows": openLine == item.line ? (openContentView?.rowDetails() ?? []) : [],
                "popoverRows": openLine == item.line ? (openContentView?.rowDetails() ?? []) : [],
                "panelFrame": panelWindow.flatMap { window in ["x": window.frame.minX, "y": window.frame.minY, "width": window.frame.width, "height": window.frame.height] as [String: Any] } ?? NSNull(),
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
    private let fillLayer = CAShapeLayer()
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
        layer?.addSublayer(fillLayer)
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
        fillLayer.frame = bounds
        fillLayer.path = CGPath(
            roundedRect: bounds,
            cornerWidth: bounds.height / 2,
            cornerHeight: bounds.height / 2,
            transform: nil
        )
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

    private var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private func updateFillColor(animated: Bool) {
        let target = DiagnosticOverlayView.severityColor(for: severity, dark: dark)
            .withAlphaComponent(hovering ? 0.18 : 0.12).cgColor
        if animated && reduceMotion == false {
            let animation = CABasicAnimation(keyPath: "fillColor")
            animation.fromValue = fillLayer.presentation()?.fillColor ?? fillLayer.fillColor
            animation.toValue = target
            animation.duration = IssueMotion.hoverDuration
            animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
            fillLayer.add(animation, forKey: "fillHover")
        }
        fillLayer.fillColor = target
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        updateFillColor(animated: true)
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        updateFillColor(animated: true)
    }

    private func setPressed(_ pressed: Bool) {
        guard reduceMotion == false, let layer else { return }
        let target = pressed
            ? CATransform3DMakeScale(IssueMotion.pressScale, IssueMotion.pressScale, 1)
            : CATransform3DIdentity
        let animation = CABasicAnimation(keyPath: "transform")
        animation.fromValue = layer.presentation()?.transform ?? CATransform3DIdentity
        animation.toValue = target
        animation.duration = IssueMotion.hoverDuration
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(animation, forKey: "capsulePress")
        layer.transform = target
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseDown(with event: NSEvent) {
        setPressed(true)
        onTap()
    }

    override func mouseUp(with event: NSEvent) {
        setPressed(false)
        super.mouseUp(with: event)
    }
}

enum IssueMotion {
    static let springStiffness: CGFloat = 341
    static let springDamping: CGFloat = 30.3
    static let closeDuration: CFTimeInterval = 0.14
    static let rowFadeDuration: CFTimeInterval = 0.22
    static let rowStagger: CFTimeInterval = 0.03
    static let rowRise: CGFloat = 4
    static let retargetCrossfadeDuration: CFTimeInterval = 0.12
    static let insertDuration: CFTimeInterval = 0.24
    static let removeDuration: CFTimeInterval = 0.18
    static let hoverDuration: CFTimeInterval = 0.12
    static let pressScale: CGFloat = 0.97
    static let reducedFadeDuration: CFTimeInterval = 0.15
}

@MainActor
final class IssuePanelChromeView: NSView {
    private var dark: Bool
    private var liftedColor: NSColor = .controlBackgroundColor
    private let hairlineLayer = CAShapeLayer()
    private let backgroundLayer = CAShapeLayer()
    private let shadowFarLayer = CAShapeLayer()
    private let shadowNearLayer = CAShapeLayer()
    private let clipContainer = NSView()

    init(frame: NSRect, dark: Bool, editorBackground: NSColor) {
        self.dark = dark
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        layer?.addSublayer(shadowFarLayer)
        layer?.addSublayer(shadowNearLayer)
        layer?.addSublayer(backgroundLayer)
        layer?.addSublayer(hairlineLayer)
        clipContainer.wantsLayer = true
        clipContainer.layer?.masksToBounds = true
        clipContainer.layer?.cornerRadius = 12
        clipContainer.layer?.cornerCurve = .continuous
        clipContainer.autoresizingMask = [.width, .height]
        addSubview(clipContainer)
        updateAppearance(dark: dark, editorBackground: editorBackground)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func updateAppearance(dark: Bool, editorBackground: NSColor) {
        self.dark = dark
        liftedColor = dark
            ? editorBackground.blended(withFraction: 0.07, of: .white) ?? editorBackground
            : editorBackground.blended(withFraction: 0.35, of: .white) ?? editorBackground
        let hairline: NSColor = dark
            ? NSColor.white.withAlphaComponent(0.09)
            : NSColor.black.withAlphaComponent(0.10)
        hairlineLayer.strokeColor = hairline.cgColor
        hairlineLayer.fillColor = NSColor.clear.cgColor
        hairlineLayer.lineWidth = 1
        backgroundLayer.fillColor = liftedColor.cgColor
        shadowFarLayer.fillColor = NSColor.black.cgColor
        shadowFarLayer.shadowColor = NSColor.black.cgColor
        shadowFarLayer.shadowOpacity = dark ? 0.35 : 0.175
        shadowFarLayer.shadowRadius = 30
        shadowFarLayer.shadowOffset = CGSize(width: 0, height: -10)
        shadowNearLayer.fillColor = NSColor.black.cgColor
        shadowNearLayer.shadowColor = NSColor.black.cgColor
        shadowNearLayer.shadowOpacity = dark ? 0.20 : 0.10
        shadowNearLayer.shadowRadius = 3
        shadowNearLayer.shadowOffset = CGSize(width: 0, height: -1)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        clipContainer.frame = bounds
        let path = CGPath(
            roundedRect: bounds,
            cornerWidth: 12,
            cornerHeight: 12,
            transform: nil
        )
        backgroundLayer.path = path
        backgroundLayer.frame = bounds
        hairlineLayer.path = CGPath(
            roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
            cornerWidth: 11.5,
            cornerHeight: 11.5,
            transform: nil
        )
        hairlineLayer.frame = bounds
        shadowFarLayer.path = path
        shadowFarLayer.frame = bounds
        shadowNearLayer.path = path
        shadowNearLayer.frame = bounds
    }

    func setContent(_ content: IssuePanelContentView) {
        for subview in clipContainer.subviews { subview.removeFromSuperview() }
        clipContainer.frame = bounds
        if content.contentHeight > 420 {
            let scrollView = NSScrollView(frame: bounds)
            scrollView.hasVerticalScroller = true
            scrollView.scrollerStyle = .overlay
            scrollView.drawsBackground = false
            scrollView.borderType = .noBorder
            content.frame = NSRect(x: 0, y: 0, width: content.width, height: content.contentHeight)
            scrollView.documentView = content
            clipContainer.addSubview(scrollView)
            let fade = IssueFadeView(frame: NSRect(x: 0, y: 0, width: bounds.width, height: 16))
            fade.background = liftedColor
            fade.autoresizingMask = [.width]
            clipContainer.addSubview(fade)
        } else {
            content.frame = bounds
            content.autoresizingMask = [.width, .height]
            clipContainer.addSubview(content)
        }
    }
}

@MainActor
private final class IssueFadeView: NSView {
    var background: NSColor = .controlBackgroundColor {
        didSet { needsDisplay = true }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override init(frame: NSRect) {
        super.init(frame: frame)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let colors = [
            background.withAlphaComponent(1).cgColor,
            background.withAlphaComponent(0).cgColor,
        ] as CFArray
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) else { return }
        context.drawLinearGradient(gradient, start: NSPoint(x: 0, y: 0), end: NSPoint(x: 0, y: bounds.height), options: [])
    }
}

@MainActor
final class IssueChipView: NSView {
    init(text: String, severity: Diagnostic.Severity, dark: Bool) {
        super.init(frame: .zero)
        wantsLayer = true
        let color = DiagnosticOverlayView.severityColor(for: severity, dark: dark)
        let field = NSTextField(labelWithString: text)
        field.font = .systemFont(ofSize: 11, weight: .semibold)
        field.textColor = color
        field.drawsBackground = false
        field.isBezeled = false
        field.isSelectable = false
        field.lineBreakMode = .byTruncatingTail
        field.maximumNumberOfLines = 1
        addSubview(field)
        let width = ceil((text as NSString).size(withAttributes: [.font: field.font!]).width) + 16
        frame = NSRect(x: 0, y: 0, width: width, height: 20)
        field.frame = NSRect(x: 8, y: floor((20 - ceil(field.font!.ascender - field.font!.descender)) / 2), width: width - 16, height: ceil(field.font!.ascender - field.font!.descender))
        layer?.backgroundColor = color.withAlphaComponent(0.16).cgColor
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

@MainActor
final class IssueFixButton: NSButton {
    var onTabForward: (() -> Void)?

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 48 {
            onTabForward?()
        } else {
            super.keyDown(with: event)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let capsule = NSBezierPath(
            roundedRect: bounds,
            xRadius: bounds.height / 2,
            yRadius: bounds.height / 2
        )
        NSColor.controlAccentColor.withAlphaComponent(isHighlighted ? 0.22 : 0.14).setFill()
        capsule.fill()
        super.draw(dirtyRect)
    }
}

@MainActor
final class IssuePanelRowView: NSView {
    let diagnostic: Diagnostic
    let isIssue: Bool
    weak var fixButton: IssueFixButton?
    private let onSelect: () -> Void
    private let onEscape: () -> Void
    private let onNavigate: (Int) -> Void
    private let onTab: (Bool) -> Void
    private var hovering = false
    private var noteDotCenters: [CGFloat] = []
    private var glyphCenterX: CGFloat = 18

    var isFocusedRow: Bool {
        window?.firstResponder === self
    }

    init(
        diagnostic: Diagnostic,
        isIssue: Bool,
        onSelect: @escaping () -> Void,
        onEscape: @escaping () -> Void,
        onNavigate: @escaping (Int) -> Void,
        onTab: @escaping (Bool) -> Void
    ) {
        self.diagnostic = diagnostic
        self.isIssue = isIssue
        self.onSelect = onSelect
        self.onEscape = onEscape
        self.onNavigate = onNavigate
        self.onTab = onTab
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(diagnostic.message)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    override var acceptsFirstResponder: Bool { true }

    func setThread(dotCenters: [CGFloat], glyphCenterX: CGFloat) {
        noteDotCenters = dotCenters
        self.glyphCenterX = glyphCenterX
    }

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { needsDisplay = true }
        return became
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { needsDisplay = true }
        return resigned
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

    override func mouseDown(with event: NSEvent) {
        onSelect()
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76, 49:
            onSelect()
        case 53:
            onEscape()
        case 125:
            onNavigate(1)
        case 126:
            onNavigate(-1)
        case 48:
            onTab(event.modifierFlags.contains(.shift))
        default:
            super.keyDown(with: event)
        }
    }

    override func accessibilityPerformPress() -> Bool {
        onSelect()
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        let focused = isFocusedRow
        if hovering || focused {
            let fill = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
            NSColor.quaternaryLabelColor.setFill()
            fill.fill()
            if focused {
                NSColor.controlAccentColor.withAlphaComponent(0.6).setStroke()
                fill.lineWidth = 1
                fill.stroke()
            }
        }
        if let lastDotY = noteDotCenters.last {
            let line = NSBezierPath()
            line.move(to: NSPoint(x: glyphCenterX, y: 28))
            line.line(to: NSPoint(x: glyphCenterX, y: lastDotY))
            NSColor.separatorColor.setStroke()
            line.lineWidth = 1
            line.stroke()
            NSColor.tertiaryLabelColor.setFill()
            for centerY in noteDotCenters {
                let dot = NSBezierPath(ovalIn: NSRect(x: glyphCenterX - 2.5, y: centerY - 2.5, width: 5, height: 5))
                dot.fill()
            }
        }
    }
}

@MainActor
final class IssuePanelContentView: NSView {
    var width: CGFloat = 0
    var contentHeight: CGFloat = 0
    private(set) var issueRows: [IssuePanelRowView] = []
    var allRows: [IssuePanelRowView] = []
    private var chipViews: [NSView] = []

    init(
        diagnostics: [Diagnostic],
        line: Int,
        actions: @escaping (Diagnostic) -> [ServerCodeAction],
        fix: @escaping (ServerCodeAction) -> Void,
        onSelect: @escaping (Diagnostic) -> Void,
        onEscape: @escaping () -> Void,
        onNavigate: @escaping (Int) -> Void,
        onTab: @escaping (Bool) -> Void
    ) {
        let headerFont = NSFont.systemFont(ofSize: 11, weight: .semibold)
        let issueFont = NSFont.systemFont(ofSize: 13, weight: .medium)
        let noteFont = NSFont.systemFont(ofSize: 12)
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let actionsByDiagnostic = Dictionary(
            uniqueKeysWithValues: diagnostics.map { ($0, actions($0)) }
        )
        func hasFix(_ diagnostic: Diagnostic) -> Bool {
            !(actionsByDiagnostic[diagnostic]?.isEmpty ?? true)
        }
        func textWidth(_ message: String, font: NSFont) -> CGFloat {
            (message as NSString).size(withAttributes: [.font: font]).width
        }
        func chipText(severity: Diagnostic.Severity, count: Int) -> String {
            let noun: String = switch severity {
            case .error: count == 1 ? "error" : "errors"
            case .warning: count == 1 ? "warning" : "warnings"
            case .note: count == 1 ? "note" : "notes"
            }
            return "\(count) \(noun)"
        }
        let roots = diagnostics.filter { $0.parentID == nil || $0.severity != .note }
        let severities: [Diagnostic.Severity] = [.error, .warning, .note]
        let chips = severities.compactMap { severity -> (text: String, severity: Diagnostic.Severity)? in
            let count = roots.count(where: { $0.severity == severity })
            guard count > 0 else { return nil }
            return (chipText(severity: severity, count: count), severity)
        }
        let lineText = "Line \(line)"
        let lineFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        var headerRight: CGFloat = 16 + textWidth(lineText, font: lineFont) + 16
        var chipsWidth: CGFloat = 0
        for chip in chips {
            chipsWidth += ceil(textWidth(chip.text, font: headerFont)) + 16
        }
        if chips.isEmpty == false {
            chipsWidth += CGFloat(chips.count - 1) * 6
        }
        headerRight = max(headerRight, 16 + chipsWidth + 6 + textWidth(lineText, font: lineFont) + 16)
        var maxRight = headerRight
        for diagnostic in diagnostics {
            if diagnostic.severity == .note {
                maxRight = max(maxRight, 46 + textWidth(diagnostic.message, font: noteFont))
            } else {
                maxRight = max(
                    maxRight,
                    46 + textWidth(diagnostic.message, font: issueFont) + (hasFix(diagnostic) ? 60 : 0)
                )
            }
        }
        width = min(520, max(340, maxRight + 16))
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 1))
        func measuredHeight(_ message: String, font: NSFont, textWidth: CGFloat) -> CGFloat {
            let field = NSTextField(wrappingLabelWithString: message)
            field.font = font
            return ceil(field.cell?.cellSize(
                forBounds: NSRect(x: 0, y: 0, width: max(1, textWidth), height: .greatestFiniteMagnitude)
            ).height ?? ceil(font.ascender - font.descender))
        }
        func symbolImage(_ name: String, pointSize: CGFloat, weight: NSFont.Weight, color: NSColor) -> NSImage? {
            let configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
                .applying(.init(paletteColors: [color]))
            return NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(configuration)
        }
        var chipX: CGFloat = 16
        for chip in chips {
            let chipView = IssueChipView(text: chip.text, severity: chip.severity, dark: dark)
            chipView.frame.origin = NSPoint(x: chipX, y: 14)
            addSubview(chipView)
            chipViews.append(chipView)
            chipX += chipView.frame.width + 6
        }
        let lineLabel = NSTextField(labelWithString: lineText)
        lineLabel.font = lineFont
        lineLabel.textColor = .tertiaryLabelColor
        lineLabel.drawsBackground = false
        lineLabel.isBezeled = false
        lineLabel.isSelectable = false
        let lineLabelWidth = ceil(textWidth(lineText, font: lineFont))
        let lineLabelHeight = ceil(lineFont.ascender - lineFont.descender)
        lineLabel.frame = NSRect(
            x: width - 16 - lineLabelWidth,
            y: 14 + floor((20 - lineLabelHeight) / 2),
            width: lineLabelWidth,
            height: lineLabelHeight
        )
        addSubview(lineLabel)
        let separatorY: CGFloat = 14 + 20 + 10
        var y: CGFloat = separatorY + 1 + 8
        let rowWidth = width - 16
        func layoutIssue(_ diagnostic: Diagnostic) {
            let fixAvailable = hasFix(diagnostic) ? actionsByDiagnostic[diagnostic]?.first : nil
            let messageWidth = rowWidth - 16 - 30 - (fixAvailable != nil ? 60 : 0)
            let messageHeight = measuredHeight(diagnostic.message, font: issueFont, textWidth: messageWidth)
            let blockHeight = max(20, messageHeight)
            var notes: [Diagnostic] = diagnostics.filter {
                $0.severity == .note && $0.parentID == diagnostic.id
            }
            let handled = Set(notes.map(\.id))
            _ = handled
            var contentHeight = blockHeight
            var noteLayouts: [(diagnostic: Diagnostic, y: CGFloat, height: CGFloat)] = []
            var noteY = contentHeight
            for note in notes {
                noteY += 6
                let noteHeight = measuredHeight(
                    note.message,
                    font: noteFont,
                    textWidth: rowWidth - 16 - 30
                )
                noteLayouts.append((note, noteY, noteHeight))
                noteY += noteHeight
            }
            if notes.isEmpty == false {
                contentHeight = noteY
            }
            let rowHeight = contentHeight + 16
            let row = IssuePanelRowView(
                diagnostic: diagnostic,
                isIssue: true,
                onSelect: { onSelect(diagnostic) },
                onEscape: onEscape,
                onNavigate: onNavigate,
                onTab: onTab
            )
            row.frame = NSRect(x: 8, y: y, width: rowWidth, height: rowHeight)
            let glyphColor = DiagnosticOverlayView.severityColor(for: diagnostic.severity, dark: dark)
            let glyph = NSView(frame: NSRect(x: 8, y: 8 + floor((blockHeight - 20) / 2), width: 20, height: 20))
            glyph.wantsLayer = true
            glyph.layer?.backgroundColor = glyphColor.withAlphaComponent(0.18).cgColor
            glyph.layer?.cornerRadius = 10
            glyph.layer?.masksToBounds = true
            let symbolName: String = switch diagnostic.severity {
            case .error: "xmark"
            case .warning: "exclamationmark"
            case .note: "info"
            }
            if let image = symbolImage(symbolName, pointSize: 9, weight: .bold, color: glyphColor) {
                let icon = NSImageView(image: image)
                icon.imageScaling = .scaleProportionallyUpOrDown
                icon.frame = NSRect(
                    x: floor((20 - image.size.width) / 2),
                    y: floor((20 - image.size.height) / 2),
                    width: image.size.width,
                    height: image.size.height
                )
                glyph.addSubview(icon)
            }
            row.addSubview(glyph)
            let field = NSTextField(wrappingLabelWithString: diagnostic.message)
            field.font = issueFont
            field.textColor = .labelColor
            field.lineBreakMode = .byWordWrapping
            field.maximumNumberOfLines = 0
            field.drawsBackground = false
            field.isBezeled = false
            field.isSelectable = false
            field.frame = NSRect(x: 38, y: 8, width: messageWidth, height: messageHeight)
            row.addSubview(field)
            if let fixAvailable {
                let button = IssueFixButton(title: "Fix", target: nil, action: nil)
                button.bezelStyle = .regularSquare
                button.isBordered = false
                button.font = .systemFont(ofSize: 11, weight: .semibold)
                button.contentTintColor = .controlAccentColor
                button.attributedTitle = NSAttributedString(
                    string: "Fix",
                    attributes: [
                        .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
                        .foregroundColor: NSColor.controlAccentColor,
                    ]
                )
                button.frame = NSRect(x: rowWidth - 8 - 52, y: 8 + floor((blockHeight - 20) / 2), width: 52, height: 20)
                button.target = nil
                let fixAction = fixAvailable
                button.action = #selector(IssuePanelContentView.fixButtonPressed(_:))
                button.onTabForward = { [weak self] in self?.focusNextRow(after: row) }
                row.addSubview(button)
                row.fixButton = button
                pendingFixActions[ObjectIdentifier(button)] = { fix(fixAction) }
            }
            var dotCenters: [CGFloat] = []
            for layout in noteLayouts {
                let noteContainer = IssuePanelRowView(
                    diagnostic: layout.diagnostic,
                    isIssue: false,
                    onSelect: { onSelect(layout.diagnostic) },
                    onEscape: onEscape,
                    onNavigate: onNavigate,
                    onTab: onTab
                )
                noteContainer.frame = NSRect(x: 0, y: layout.y + 8, width: rowWidth, height: layout.height)
                let field = NSTextField(wrappingLabelWithString: layout.diagnostic.message)
                field.font = noteFont
                field.textColor = .secondaryLabelColor
                field.lineBreakMode = .byWordWrapping
                field.maximumNumberOfLines = 0
                field.drawsBackground = false
                field.isBezeled = false
                field.isSelectable = false
                field.frame = NSRect(x: 38, y: 0, width: rowWidth - 16 - 30, height: layout.height)
                noteContainer.addSubview(field)
                row.addSubview(noteContainer)
                dotCenters.append(layout.y + 8 + floor((ceil(noteFont.ascender - noteFont.descender) - 5) / 2))
            }
            row.setThread(dotCenters: dotCenters, glyphCenterX: 18)
            addSubview(row)
            issueRows.append(row)
            allRows.append(row)
            y += rowHeight + 2
        }
        var handledNotes: Set<UUID> = []
        for issue in diagnostics where issue.severity != .note {
            layoutIssue(issue)
            for note in diagnostics where note.severity == .note && note.parentID == issue.id {
                handledNotes.insert(note.id)
            }
        }
        for note in diagnostics where note.severity == .note && handledNotes.contains(note.id) == false {
            layoutIssue(note)
        }
        contentHeight = y - 2 + 8
        frame = NSRect(x: 0, y: 0, width: width, height: contentHeight)
        self.separatorY = separatorY
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private var separatorY: CGFloat = 44
    private var pendingFixActions: [ObjectIdentifier: () -> Void] = [:]

    @objc private func fixButtonPressed(_ sender: NSButton) {
        pendingFixActions[ObjectIdentifier(sender)]?()
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        NSRect(x: 16, y: separatorY, width: width - 32, height: 1).fill()
    }

    func focusableRow() -> IssuePanelRowView? {
        issueRows.first
    }

    func focusedRowWithFix() -> IssuePanelRowView? {
        guard let button = window?.firstResponder as? IssueFixButton else { return nil }
        return issueRows.first(where: { $0.fixButton === button })
    }

    func focusNextRow(after row: IssuePanelRowView) {
        guard let index = issueRows.firstIndex(of: row), index + 1 < issueRows.count else { return }
        let next = issueRows[index + 1]
        next.window?.makeFirstResponder(next)
    }

    func animateRowsIn(staggered: Bool) {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        for (index, row) in allRows.enumerated() {
            row.wantsLayer = true
            guard let layer = row.layer else { continue }
            layer.removeAllAnimations()
            let delay = staggered ? (index < 6 ? CFTimeInterval(index) * IssueMotion.rowStagger : CFTimeInterval(5) * IssueMotion.rowStagger) : 0
            if reduceMotion {
                layer.opacity = 0
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0
                fade.toValue = 1
                fade.duration = IssueMotion.reducedFadeDuration
                fade.beginTime = CACurrentMediaTime() + delay
                fade.fillMode = .both
                fade.isRemovedOnCompletion = false
                fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
                layer.add(fade, forKey: "rowIn")
                DispatchQueue.main.asyncAfter(deadline: .now() + delay + IssueMotion.reducedFadeDuration) { [weak layer] in
                    layer?.removeAnimation(forKey: "rowIn")
                    layer?.opacity = 1
                }
            } else {
                layer.opacity = 0
                layer.transform = CATransform3DMakeTranslation(0, -IssueMotion.rowRise, 0)
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0
                fade.toValue = 1
                fade.duration = IssueMotion.rowFadeDuration
                fade.beginTime = CACurrentMediaTime() + delay
                fade.fillMode = .both
                fade.isRemovedOnCompletion = false
                fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
                layer.add(fade, forKey: "rowInFade")
                let rise = CABasicAnimation(keyPath: "transform")
                rise.fromValue = CATransform3DMakeTranslation(0, -IssueMotion.rowRise, 0)
                rise.toValue = CATransform3DIdentity
                rise.duration = IssueMotion.rowFadeDuration
                rise.beginTime = CACurrentMediaTime() + delay
                rise.fillMode = .both
                rise.isRemovedOnCompletion = false
                rise.timingFunction = CAMediaTimingFunction(name: .easeOut)
                layer.add(rise, forKey: "rowInRise")
                DispatchQueue.main.asyncAfter(deadline: .now() + delay + IssueMotion.rowFadeDuration) { [weak layer] in
                    layer?.removeAnimation(forKey: "rowInFade")
                    layer?.removeAnimation(forKey: "rowInRise")
                    layer?.opacity = 1
                    layer?.transform = CATransform3DIdentity
                }
            }
        }
        if staggered {
            for chip in chipViews {
                chip.wantsLayer = true
                guard let layer = chip.layer else { continue }
                layer.removeAllAnimations()
                layer.opacity = 0
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0
                fade.toValue = 1
                fade.duration = reduceMotion ? IssueMotion.reducedFadeDuration : IssueMotion.rowFadeDuration
                fade.fillMode = .both
                fade.isRemovedOnCompletion = false
                fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
                layer.add(fade, forKey: "chipIn")
                DispatchQueue.main.asyncAfter(deadline: .now() + (reduceMotion ? IssueMotion.reducedFadeDuration : IssueMotion.rowFadeDuration)) { [weak layer] in
                    layer?.removeAnimation(forKey: "chipIn")
                    layer?.opacity = 1
                }
            }
        }
    }

    func animateInsertedRows(previousKeys: Set<String>) {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        for row in allRows where previousKeys.contains(rowKey(row.diagnostic)) == false {
            row.wantsLayer = true
            guard let layer = row.layer else { continue }
            layer.removeAllAnimations()
            layer.opacity = 0
            if reduceMotion == false {
                layer.transform = CATransform3DMakeTranslation(0, -IssueMotion.rowRise, 0)
            }
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = reduceMotion ? IssueMotion.reducedFadeDuration : IssueMotion.insertDuration
            fade.fillMode = .both
            fade.isRemovedOnCompletion = false
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(fade, forKey: "rowInsertFade")
            let rise = CABasicAnimation(keyPath: "transform")
            if reduceMotion == false {
                rise.fromValue = CATransform3DMakeTranslation(0, -IssueMotion.rowRise, 0)
                rise.toValue = CATransform3DIdentity
                rise.duration = IssueMotion.insertDuration
                rise.fillMode = .both
                rise.isRemovedOnCompletion = false
                rise.timingFunction = CAMediaTimingFunction(name: .easeOut)
                layer.add(rise, forKey: "rowInsertRise")
            }
            let duration = reduceMotion ? IssueMotion.reducedFadeDuration : IssueMotion.insertDuration
            DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak layer] in
                layer?.removeAnimation(forKey: "rowInsertFade")
                layer?.removeAnimation(forKey: "rowInsertRise")
                layer?.opacity = 1
                layer?.transform = CATransform3DIdentity
            }
        }
    }

    func rowKey(_ diagnostic: Diagnostic) -> String {
        "\(DiagnosticOverlayView.severityWord(diagnostic.severity))|\(diagnostic.message)"
    }

    func rowKeys() -> Set<String> {
        Set(allRows.map { rowKey($0.diagnostic) })
    }

    #if QUILL_AUTOMATION
    func rowDetails() -> [[String: Any]] {
        allRows.map { row in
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
