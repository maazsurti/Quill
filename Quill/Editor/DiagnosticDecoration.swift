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
    var onResetPackageCaches: (() -> Void)?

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
            let height = max(20, geometry.rect.height + 4)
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
        service?.requestCodeActions(for: item.diagnostics)
        return IssuePanelContentView(
            diagnostics: item.diagnostics,
            actions: { [weak self] diagnostic in self?.service?.codeActions(for: diagnostic) ?? [] },
            fix: { [weak self] action in
                self?.fix?.apply(action)
                self?.closePanel()
            },
            onResetPackageCaches: fix?.onResetPackageCaches.map { handler in
                { [weak self] in
                    self?.closePanel()
                    handler()
                }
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
        window.hasShadow = true
        window.level = .popUpMenu
        let chrome = IssuePanelChromeView(frame: NSRect(origin: .zero, size: frame.size), dark: dark, editorBackground: editorBackground())
        chrome.autoresizingMask = [.width, .height]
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
        content.animateRowsIn()
        installEventMonitor()
        focusFirstRowIfActive()
    }

    private func retargetPanel(line: Int, item: Placed) {
        guard let window = panelWindow, let chrome = panelChrome,
              let content = makePanelContent(line: line),
              let frame = panelFrame(for: item.capsule, width: content.width, height: min(content.contentHeight, 420))
        else { return }
        openLine = line
        chrome.setContent(content)
        openContentView = content
        content.wantsLayer = true
        if reduceMotion {
            window.setFrame(frame, display: true)
            chrome.frame = NSRect(origin: .zero, size: frame.size)
            content.layer?.opacity = 0
            let animation = CABasicAnimation(keyPath: "opacity")
            animation.fromValue = 0
            animation.toValue = 1
            animation.duration = IssueMotion.reducedFadeDuration
            animation.fillMode = .both
            animation.isRemovedOnCompletion = false
            animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
            content.layer?.add(animation, forKey: "panelRetargetFade")
            DispatchQueue.main.asyncAfter(deadline: .now() + IssueMotion.reducedFadeDuration) { [weak layer = content.layer] in
                layer?.removeAnimation(forKey: "panelRetargetFade")
                layer?.opacity = 1
            }
        } else {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = IssueMotion.retargetDuration
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                window.animator().setFrame(frame, display: true)
            }
            content.layer?.opacity = 0
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = IssueMotion.retargetCrossfadeDuration
            fade.fillMode = .both
            fade.isRemovedOnCompletion = false
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            content.layer?.add(fade, forKey: "panelRetargetFade")
            DispatchQueue.main.asyncAfter(deadline: .now() + IssueMotion.retargetCrossfadeDuration) { [weak layer = content.layer] in
                layer?.removeAnimation(forKey: "panelRetargetFade")
                layer?.opacity = 1
            }
        }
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
        if reduceMotion || oldFrame == frame {
            window.setFrame(frame, display: true)
            chrome.frame = NSRect(origin: .zero, size: frame.size)
        } else {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = IssueMotion.retargetDuration
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                window.animator().setFrame(frame, display: true)
            }
        }
        content.animateInsertedRows(previousKeys: previousKeys)
    }

    private func capsuleDirection(capsule: IssueCapsuleView, panelFrame: NSRect, distance: CGFloat) -> CGVector {
        guard let capsuleScreenWindow = capsule.window else { return CGVector(dx: 0, dy: distance) }
        let capsuleWindow = capsuleScreenWindow.convertToScreen(capsule.convert(capsule.bounds, to: nil))
        let dx = NSMidX(capsuleWindow) - NSMidX(panelFrame)
        let dy = NSMidY(capsuleWindow) - NSMidY(panelFrame)
        let length = max(1, (dx * dx + dy * dy).squareRoot())
        return CGVector(dx: dx / length * distance, dy: dy / length * distance)
    }

    private func animatePanelOpen(capsule: IssueCapsuleView, frame: NSRect) {
        guard let chrome = panelChrome, let layer = chrome.layer else { return }
        layer.removeAllAnimations()
        let duration = reduceMotion ? IssueMotion.reducedFadeDuration : IssueMotion.panelOpenDuration
        layer.opacity = 0
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = duration
        fade.fillMode = .both
        fade.isRemovedOnCompletion = false
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(fade, forKey: "panelOpenFade")
        if reduceMotion == false {
            let direction = capsuleDirection(capsule: capsule, panelFrame: frame, distance: 3)
            layer.transform = CATransform3DMakeTranslation(direction.dx, direction.dy, 0)
            let slide = CABasicAnimation(keyPath: "transform")
            slide.fromValue = CATransform3DMakeTranslation(direction.dx, direction.dy, 0)
            slide.toValue = CATransform3DIdentity
            slide.duration = duration
            slide.fillMode = .both
            slide.isRemovedOnCompletion = false
            slide.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(slide, forKey: "panelOpenSlide")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak layer] in
            layer?.removeAnimation(forKey: "panelOpenFade")
            layer?.removeAnimation(forKey: "panelOpenSlide")
            layer?.opacity = 1
            layer?.transform = CATransform3DIdentity
        }
    }

    private func closePanel(animated: Bool = true) {
        guard let window = panelWindow else {
            openLine = nil
            return
        }
        removeEventMonitor()
        let line = openLine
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
            fade.fillMode = .both
            fade.isRemovedOnCompletion = false
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(fade, forKey: "panelCloseFade")
            DispatchQueue.main.asyncAfter(deadline: .now() + IssueMotion.reducedFadeDuration) { finish() }
        } else {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = layer.presentation()?.opacity ?? 1
            fade.toValue = 0
            fade.duration = IssueMotion.closeDuration
            fade.fillMode = .both
            fade.isRemovedOnCompletion = false
            fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
            layer.add(fade, forKey: "panelCloseFade")
            let direction: CGVector
            if let line, let capsule = placed.first(where: { $0.line == line })?.capsule {
                direction = capsuleDirection(capsule: capsule, panelFrame: window.frame, distance: 2)
            } else {
                direction = CGVector(dx: 0, dy: 2)
            }
            layer.transform = CATransform3DMakeTranslation(direction.dx, direction.dy, 0)
            let slide = CABasicAnimation(keyPath: "transform")
            slide.fromValue = CATransform3DIdentity
            slide.toValue = CATransform3DMakeTranslation(direction.dx, direction.dy, 0)
            slide.duration = IssueMotion.closeDuration
            slide.fillMode = .both
            slide.isRemovedOnCompletion = false
            slide.timingFunction = CAMediaTimingFunction(name: .easeIn)
            layer.add(slide, forKey: "panelCloseSlide")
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
        let target = rows[next]
        target.showsKeyboardFocus = true
        target.needsDisplay = true
        target.window?.makeFirstResponder(target)
    }

    private func tabPanel(backwards: Bool) {
        guard let content = openContentView else { return }
        let rows = content.issueRows
        guard let currentRow = rows.first(where: { $0.isFocusedRow }) else { return }
        if backwards == false, let button = currentRow.actionButtons.first {
            currentRow.showsKeyboardFocus = false
            currentRow.needsDisplay = true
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
    static let panelOpenDuration: CFTimeInterval = 0.16
    static let closeDuration: CFTimeInterval = 0.12
    static let rowFadeDuration: CFTimeInterval = 0.12
    static let rowRise: CGFloat = 4
    static let retargetDuration: CFTimeInterval = 0.18
    static let retargetCrossfadeDuration: CFTimeInterval = 0.10
    static let insertDuration: CFTimeInterval = 0.15
    static let removeDuration: CFTimeInterval = 0.18
    static let hoverDuration: CFTimeInterval = 0.12
    static let pressScale: CGFloat = 0.97
    static let reducedFadeDuration: CFTimeInterval = 0.12
}

@MainActor
final class IssuePanelChromeView: NSView {
    private var dark: Bool
    private var liftedColor: NSColor = .controlBackgroundColor
    private let backgroundLayer = CALayer()
    private let hairlineLayer = CALayer()
    private let clipContainer = NSView()

    init(frame: NSRect, dark: Bool, editorBackground: NSColor) {
        self.dark = dark
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        backgroundLayer.cornerRadius = 12
        backgroundLayer.cornerCurve = .continuous
        hairlineLayer.cornerRadius = 12
        hairlineLayer.cornerCurve = .continuous
        hairlineLayer.borderWidth = 1
        layer?.addSublayer(backgroundLayer)
        clipContainer.wantsLayer = true
        clipContainer.layer?.masksToBounds = true
        clipContainer.layer?.cornerRadius = 12
        clipContainer.layer?.cornerCurve = .continuous
        clipContainer.autoresizingMask = [.width, .height]
        addSubview(clipContainer)
        layer?.addSublayer(hairlineLayer)
        updateAppearance(dark: dark, editorBackground: editorBackground)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func updateAppearance(dark: Bool, editorBackground: NSColor) {
        self.dark = dark
        liftedColor = dark
            ? editorBackground.blended(withFraction: 0.08, of: .white) ?? editorBackground
            : editorBackground.blended(withFraction: 0.35, of: .white) ?? editorBackground
        let hairline: NSColor = dark
            ? NSColor.white.withAlphaComponent(0.11)
            : NSColor.black.withAlphaComponent(0.12)
        backgroundLayer.backgroundColor = liftedColor.cgColor
        hairlineLayer.borderColor = hairline.cgColor
        needsLayout = true
    }

    override func layout() {
        super.layout()
        clipContainer.frame = bounds
        backgroundLayer.frame = bounds
        hairlineLayer.frame = bounds
    }

    func setContent(_ content: IssuePanelContentView) {
        for subview in clipContainer.subviews { subview.removeFromSuperview() }
        clipContainer.frame = bounds
        if content.contentHeight > 420 {
            let scrollView = NSScrollView(frame: bounds)
            scrollView.autoresizingMask = [.width, .height]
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
final class IssueFixButton: NSButton {
    var onTab: ((Bool) -> Void)?
    private var hovering = false

    override var acceptsFirstResponder: Bool { true }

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

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 48 {
            onTab?(event.modifierFlags.contains(.shift))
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
        let alpha: CGFloat = isHighlighted ? 0.72 : (hovering ? 1.0 : 0.90)
        NSColor.controlAccentColor.withAlphaComponent(alpha).setFill()
        capsule.fill()
        super.draw(dirtyRect)
    }
}

@MainActor
final class IssuePanelRowView: NSView {
    let diagnostic: Diagnostic
    let isIssue: Bool
    var highlightHeight: CGFloat = 32
    var actionButtons: [IssueFixButton] = []
    var showsKeyboardFocus = false
    private let onSelect: () -> Void
    private let onEscape: () -> Void
    private let onNavigate: (Int) -> Void
    private let onTab: (Bool) -> Void
    private var hovering = false
    private var noteDotCenters: [CGFloat] = []
    private var glyphCenterX: CGFloat = 20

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
        showsKeyboardFocus = false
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
        let highlight = NSRect(x: 0, y: 0, width: bounds.width, height: min(highlightHeight, bounds.height))
        if isFocusedRow && showsKeyboardFocus {
            NSColor.controlAccentColor.withAlphaComponent(0.14).setFill()
            NSBezierPath(roundedRect: highlight, xRadius: 6, yRadius: 6).fill()
        } else if hovering {
            NSColor.labelColor.withAlphaComponent(0.06).setFill()
            NSBezierPath(roundedRect: highlight, xRadius: 6, yRadius: 6).fill()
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

    init(
        diagnostics: [Diagnostic],
        actions: @escaping (Diagnostic) -> [ServerCodeAction],
        fix: @escaping (ServerCodeAction) -> Void,
        onResetPackageCaches: (() -> Void)? = nil,
        onSelect: @escaping (Diagnostic) -> Void,
        onEscape: @escaping () -> Void,
        onNavigate: @escaping (Int) -> Void,
        onTab: @escaping (Bool) -> Void
    ) {
        let issueFont = NSFont.systemFont(ofSize: 13, weight: .medium)
        let noteFont = NSFont.systemFont(ofSize: 12)
        let actionFont = NSFont.systemFont(ofSize: 12, weight: .medium)
        let applyFont = NSFont.systemFont(ofSize: 11, weight: .semibold)
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let actionsByDiagnostic = Dictionary(
            uniqueKeysWithValues: diagnostics.map { ($0, actions($0)) }
        )
        struct SuggestionEntry {
            let title: String
            let buttonTitle: String
            let symbol: String
            let identifier: String
            let accessibilityLabel: String
            let handler: () -> Void
        }
        func suggestions(for diagnostic: Diagnostic) -> [SuggestionEntry] {
            var entries = (actionsByDiagnostic[diagnostic] ?? []).map { action in
                SuggestionEntry(
                    title: action.title,
                    buttonTitle: "Apply",
                    symbol: "pencil",
                    identifier: "issue.action.apply",
                    accessibilityLabel: "Apply \(action.title)",
                    handler: { fix(action) }
                )
            }
            if let onResetPackageCaches, Self.isMissingModuleError(diagnostic.message) {
                entries.append(SuggestionEntry(
                    title: "Reset Package Caches",
                    buttonTitle: "Reset",
                    symbol: "arrow.clockwise",
                    identifier: "issue.action.resetPackageCaches",
                    accessibilityLabel: "Reset Package Caches",
                    handler: onResetPackageCaches
                ))
            }
            return entries
        }
        let suggestionsByDiagnostic = Dictionary(
            uniqueKeysWithValues: diagnostics.map { ($0, suggestions(for: $0)) }
        )
        func textWidth(_ message: String, font: NSFont) -> CGFloat {
            (message as NSString).size(withAttributes: [.font: font]).width
        }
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
        let iconX: CGFloat = 10
        let iconSize: CGFloat = 20
        let textX: CGFloat = 38
        let trailingInset: CGFloat = 10
        let buttonHeight: CGFloat = 22
        let buttonHorizontalPadding: CGFloat = 24
        var maxRight: CGFloat = 32
        for diagnostic in diagnostics {
            let font = diagnostic.severity == .note ? noteFont : issueFont
            maxRight = max(maxRight, textX + textWidth(diagnostic.message, font: font) + trailingInset)
            for entry in suggestionsByDiagnostic[diagnostic] ?? [] {
                let buttonWidth = max(52, ceil(textWidth(entry.buttonTitle, font: applyFont)) + buttonHorizontalPadding)
                maxRight = max(
                    maxRight,
                    textX + min(textWidth(entry.title, font: actionFont), 320) + 16 + buttonWidth + trailingInset
                )
            }
        }
        width = min(520, max(320, maxRight + 12))
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 1))
        let rowWidth = width - 12
        let messageWidth = rowWidth - textX - trailingInset
        var y: CGFloat = 6
        func layoutIssue(_ diagnostic: Diagnostic) {
            let diagnosticActions = actionsByDiagnostic[diagnostic] ?? []
            let diagnosticSuggestions = suggestionsByDiagnostic[diagnostic] ?? []
            let messageHeight = measuredHeight(diagnostic.message, font: issueFont, textWidth: messageWidth)
            let blockHeight = max(20, messageHeight)
            let highlightHeight = blockHeight + 16
            var notes = diagnostics.filter {
                $0.severity == .note && $0.parentID == diagnostic.id
            }
            if diagnosticActions.isEmpty == false {
                notes.removeAll { $0.isFixIt }
            }
            var suggestionLayouts: [(entry: SuggestionEntry, y: CGFloat, height: CGFloat, buttonWidth: CGFloat)] = []
            var separatorY: CGFloat?
            var cursor = highlightHeight
            if diagnosticSuggestions.isEmpty == false {
                separatorY = cursor + 2
                cursor += 8
            }
            for (index, entry) in diagnosticSuggestions.enumerated() {
                if index > 0 {
                    cursor += 2
                }
                let buttonWidth = max(52, ceil(textWidth(entry.buttonTitle, font: applyFont)) + buttonHorizontalPadding)
                let titleWidth = rowWidth - textX - 12 - buttonWidth - trailingInset
                let titleHeight = measuredHeight(entry.title, font: actionFont, textWidth: titleWidth)
                let height = max(24, titleHeight) + 8
                suggestionLayouts.append((entry, cursor, height, buttonWidth))
                cursor += height
            }
            var noteLayouts: [(diagnostic: Diagnostic, y: CGFloat, height: CGFloat)] = []
            for note in notes {
                cursor += 4
                let noteHeight = measuredHeight(note.message, font: noteFont, textWidth: rowWidth - textX - trailingInset)
                noteLayouts.append((note, cursor, noteHeight))
                cursor += noteHeight
            }
            let contentHeight = cursor
            let row = IssuePanelRowView(
                diagnostic: diagnostic,
                isIssue: true,
                onSelect: { onSelect(diagnostic) },
                onEscape: onEscape,
                onNavigate: onNavigate,
                onTab: onTab
            )
            row.frame = NSRect(x: 6, y: y, width: rowWidth, height: contentHeight)
            row.highlightHeight = highlightHeight
            let glyphColor = DiagnosticOverlayView.severityColor(for: diagnostic.severity, dark: dark)
            let glyph = NSView(frame: NSRect(x: iconX, y: 8 + floor((blockHeight - iconSize) / 2), width: iconSize, height: iconSize))
            glyph.wantsLayer = true
            glyph.layer?.backgroundColor = glyphColor.withAlphaComponent(0.18).cgColor
            glyph.layer?.cornerRadius = iconSize / 2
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
                    x: floor((iconSize - image.size.width) / 2),
                    y: floor((iconSize - image.size.height) / 2),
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
            field.frame = NSRect(x: textX, y: 8 + floor((blockHeight - messageHeight) / 2), width: messageWidth, height: messageHeight)
            row.addSubview(field)
            if let separatorY {
                let divider = NSView(frame: NSRect(x: iconX, y: separatorY, width: rowWidth - iconX - trailingInset, height: 1))
                divider.wantsLayer = true
                divider.layer?.backgroundColor = (dark ? NSColor.white.withAlphaComponent(0.08) : NSColor.black.withAlphaComponent(0.08)).cgColor
                row.addSubview(divider)
            }
            var actionButtons: [IssueFixButton] = []
            for layout in suggestionLayouts {
                let container = NSView(frame: NSRect(x: 0, y: layout.y, width: rowWidth, height: layout.height))
                if let image = symbolImage(layout.entry.symbol, pointSize: 11, weight: .medium, color: .secondaryLabelColor) {
                    let icon = NSImageView(image: image)
                    icon.imageScaling = .scaleProportionallyUpOrDown
                    let symbolSize: CGFloat = 14
                    icon.frame = NSRect(
                        x: iconX + floor((iconSize - symbolSize) / 2),
                        y: floor((layout.height - symbolSize) / 2),
                        width: symbolSize,
                        height: symbolSize
                    )
                    container.addSubview(icon)
                }
                let titleWidth = rowWidth - textX - 12 - layout.buttonWidth - trailingInset
                let titleHeight = measuredHeight(layout.entry.title, font: actionFont, textWidth: titleWidth)
                let title = NSTextField(wrappingLabelWithString: layout.entry.title)
                title.font = actionFont
                title.textColor = .labelColor
                title.lineBreakMode = .byWordWrapping
                title.maximumNumberOfLines = 2
                title.drawsBackground = false
                title.isBezeled = false
                title.isSelectable = false
                title.frame = NSRect(
                    x: textX,
                    y: floor((layout.height - titleHeight) / 2),
                    width: titleWidth,
                    height: titleHeight
                )
                container.addSubview(title)
                let button = IssueFixButton(title: layout.entry.buttonTitle, target: self, action: #selector(IssuePanelContentView.fixButtonPressed(_:)))
                button.bezelStyle = .regularSquare
                button.isBordered = false
                button.font = applyFont
                button.attributedTitle = NSAttributedString(
                    string: layout.entry.buttonTitle,
                    attributes: [
                        .font: applyFont,
                        .foregroundColor: NSColor.white,
                    ]
                )
                button.frame = NSRect(
                    x: container.frame.width - trailingInset - layout.buttonWidth,
                    y: floor((layout.height - buttonHeight) / 2),
                    width: layout.buttonWidth,
                    height: buttonHeight
                )
                button.setAccessibilityIdentifier(layout.entry.identifier)
                button.setAccessibilityLabel(layout.entry.accessibilityLabel)
                container.addSubview(button)
                actionButtons.append(button)
                let handler = layout.entry.handler
                pendingFixActions[ObjectIdentifier(button)] = handler
                row.addSubview(container)
            }
            row.actionButtons = actionButtons
            for button in actionButtons {
                button.onTab = { [weak self, weak button] backwards in
                    guard let self, let button else { return }
                    self.focusAction(button, in: row, backwards: backwards)
                }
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
                noteContainer.frame = NSRect(x: 0, y: layout.y, width: rowWidth, height: layout.height)
                let field = NSTextField(wrappingLabelWithString: layout.diagnostic.message)
                field.font = noteFont
                field.textColor = .secondaryLabelColor
                field.lineBreakMode = .byWordWrapping
                field.maximumNumberOfLines = 0
                field.drawsBackground = false
                field.isBezeled = false
                field.isSelectable = false
                field.frame = NSRect(x: textX, y: 0, width: rowWidth - textX - trailingInset, height: layout.height)
                noteContainer.addSubview(field)
                row.addSubview(noteContainer)
                dotCenters.append(layout.y + floor((ceil(noteFont.ascender - noteFont.descender) - 5) / 2))
            }
            row.setThread(dotCenters: dotCenters, glyphCenterX: iconX + iconSize / 2)
            addSubview(row)
            issueRows.append(row)
            allRows.append(row)
            y += contentHeight + 6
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
        contentHeight = y - 6 + 6
        frame = NSRect(x: 0, y: 0, width: width, height: contentHeight)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private var pendingFixActions: [ObjectIdentifier: () -> Void] = [:]

    @objc private func fixButtonPressed(_ sender: NSButton) {
        pendingFixActions[ObjectIdentifier(sender)]?()
    }

    override var isFlipped: Bool { true }

    private static func isMissingModuleError(_ message: String) -> Bool {
        let lower = message.lowercased()
        return lower.contains("no such module ")
            || (lower.contains("module '") && lower.contains("' not found"))
            || lower.contains("unable to resolve module dependency")
            || lower.contains("no xcframework found")
    }

    func focusableRow() -> IssuePanelRowView? {
        issueRows.first
    }

    func focusNextRow(after row: IssuePanelRowView) {
        guard let index = issueRows.firstIndex(of: row), index + 1 < issueRows.count else { return }
        let next = issueRows[index + 1]
        next.window?.makeFirstResponder(next)
    }

    private func focusAction(_ button: IssueFixButton, in row: IssuePanelRowView, backwards: Bool) {
        guard let index = row.actionButtons.firstIndex(of: button) else { return }
        if backwards {
            if index > 0 {
                let target = row.actionButtons[index - 1]
                target.window?.makeFirstResponder(target)
            } else {
                row.window?.makeFirstResponder(row)
            }
        } else if index + 1 < row.actionButtons.count {
            let target = row.actionButtons[index + 1]
            target.window?.makeFirstResponder(target)
        } else {
            focusNextRow(after: row)
        }
    }

    func animateRowsIn() {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let duration = reduceMotion ? IssueMotion.reducedFadeDuration : IssueMotion.rowFadeDuration
        for row in allRows {
            row.wantsLayer = true
            guard let layer = row.layer else { continue }
            layer.removeAllAnimations()
            layer.opacity = 0
            layer.transform = CATransform3DIdentity
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = duration
            fade.fillMode = .both
            fade.isRemovedOnCompletion = false
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(fade, forKey: "rowInFade")
            DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak layer] in
                layer?.removeAnimation(forKey: "rowInFade")
                layer?.opacity = 1
            }
        }
    }

    func animateInsertedRows(previousKeys: Set<String>) {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let duration = reduceMotion ? IssueMotion.reducedFadeDuration : IssueMotion.insertDuration
        for row in allRows where previousKeys.contains(rowKey(row.diagnostic)) == false {
            row.wantsLayer = true
            guard let layer = row.layer else { continue }
            layer.removeAllAnimations()
            layer.opacity = 0
            layer.transform = CATransform3DIdentity
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = duration
            fade.fillMode = .both
            fade.isRemovedOnCompletion = false
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(fade, forKey: "rowInsertFade")
            DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak layer] in
                layer?.removeAnimation(forKey: "rowInsertFade")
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
