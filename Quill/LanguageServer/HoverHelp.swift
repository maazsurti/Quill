import AppKit
import CodeEditSourceEditor
import CodeEditTextView
import LanguageServerProtocol

@MainActor
final class HoverHelp: NSObject, TextViewCoordinator, EditorContextMenuDelegate, NSMenuItemValidation {
    private struct Target {
        let range: NSRange
        let position: Position
        let anchor: NSRect
    }

    private weak var controller: TextViewController?
    private weak var service: LanguageServerService?
    private var document: OpenDocument?
    private var monitor: Any?
    private var scrollObserver: NSObjectProtocol?
    private var hoverTask: Task<Void, Never>?
    private var shownRange: NSRange?
    private var optionRange: NSRange?
    private var contextPoint: NSPoint?
    private var consumedClick = false
#if DEBUG
    private var simulationObserver: NSObjectProtocol?
#endif
    private let delay: Duration = .milliseconds(600)
    private let optionEmphasis = "quill.quickHelp.option"

    func attach(document: OpenDocument, service: LanguageServerService) {
        if self.document?.url != document.url || self.service !== service {
            dismiss()
        }
        self.document = document
        self.service = service
    }

    func detach() {
        dismiss()
        stopObserving()
        if controller?.contextMenuDelegate === self {
            controller?.contextMenuDelegate = nil
        }
        controller = nil
        document = nil
        service = nil
    }

    nonisolated func prepareCoordinator(controller: TextViewController) {
        MainActor.assumeIsolated {
            self.controller = controller
            controller.contextMenuDelegate = self
        }
    }

    nonisolated func controllerDidAppear(controller: TextViewController) {
        MainActor.assumeIsolated {
            start(controller)
        }
    }

    nonisolated func controllerDidDisappear(controller: TextViewController) {
        MainActor.assumeIsolated {
            dismiss()
            stopObserving()
        }
    }

    nonisolated func textViewDidChangeText(controller: TextViewController) {
        MainActor.assumeIsolated {
            dismiss()
            clearOptionAffordance()
        }
    }

    nonisolated func destroy() {
        MainActor.assumeIsolated {
            detach()
        }
    }

    public func contextMenuItems(for event: NSEvent) -> [NSMenuItem] {
        contextPoint = event.locationInWindow
        let jump = NSMenuItem(title: "Jump to Definition", action: #selector(jumpToDefinitionFromMenu(_:)), keyEquivalent: "")
        jump.target = self
        let help = NSMenuItem(title: "Show Quick Help", action: #selector(showQuickHelpFromMenu(_:)), keyEquivalent: "")
        help.target = self
        return [jump, help]
    }

    public func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard let textView = controller?.textView, let point = menuPoint(textView: textView) else { return false }
        return target(at: textView.convert(point, from: nil), textView: textView) != nil
    }

    @objc private func jumpToDefinitionFromMenu(_ sender: Any?) {
        guard let textView = controller?.textView, let point = menuPoint(textView: textView) else { return }
        let local = textView.convert(point, from: nil)
        guard let target = target(at: local, textView: textView) else { return }
        controller?.jumpToDefinition(at: target.range)
    }

    @objc private func showQuickHelpFromMenu(_ sender: Any?) {
        guard let textView = controller?.textView, let point = menuPoint(textView: textView) else { return }
        guard let target = target(at: textView.convert(point, from: nil), textView: textView) else { return }
        dismiss()
        present(target, textView: textView)
    }

    private func menuPoint(textView: TextView) -> NSPoint? {
        if let contextPoint {
            return contextPoint
        }
        guard let window = textView.window else { return nil }
        return window.mouseLocationOutsideOfEventStream
    }

    private func start(_ controller: TextViewController) {
        self.controller = controller
        controller.contextMenuDelegate = self
        controller.view.window?.acceptsMouseMovedEvents = true
        if monitor == nil {
            monitor = NSEvent.addLocalMonitorForEvents(
                matching: [
                    .mouseMoved, .mouseExited, .leftMouseDown, .rightMouseDown,
                    .leftMouseUp, .keyDown, .scrollWheel, .flagsChanged
                ]
            ) { [weak self] event in
                guard let self else { return event }
                let type = event.type
                let location = event.locationInWindow
                let windowNumber = event.windowNumber
                let modifiers = event.modifierFlags
                let consumed = MainActor.assumeIsolated {
                    self.handle(
                        type: type,
                        location: location,
                        windowNumber: windowNumber,
                        modifiers: modifiers
                    )
                }
                return consumed ? nil : event
            }
        }
        if scrollObserver == nil, let clipView = controller.scrollView.contentView as NSClipView? {
            scrollObserver = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: clipView,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.dismiss()
                    self?.clearOptionAffordance()
                }
            }
        }
#if DEBUG
        startSimulation()
#endif
    }

    private func stopObserving() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        if let scrollObserver {
            NotificationCenter.default.removeObserver(scrollObserver)
            self.scrollObserver = nil
        }
        clearOptionAffordance()
#if DEBUG
        stopSimulation()
#endif
    }

    private func handle(
        type: NSEvent.EventType,
        location: NSPoint,
        windowNumber: Int,
        modifiers: NSEvent.ModifierFlags
    ) -> Bool {
        guard let textView = controller?.textView, let window = textView.window else { return false }
        let option = modifiers.contains(.option)
        if type == .keyDown {
            dismiss()
            clearOptionAffordance()
            return false
        }
        if type == .flagsChanged {
            if option {
                let point = window.convertPoint(fromScreen: NSEvent.mouseLocation)
                showOptionAffordance(at: point, textView: textView)
            } else {
                clearOptionAffordance()
            }
            return false
        }
        guard window.windowNumber == windowNumber else {
            if type == .mouseExited {
                clearOptionAffordance()
            }
            return false
        }
        switch type {
        case .mouseMoved:
            if option {
                dismiss()
                showOptionAffordance(at: location, textView: textView)
            } else {
                clearOptionAffordance()
                pointerMoved(at: location, textView: textView)
            }
            return false
        case .leftMouseDown:
            if option, let target = target(at: textView.convert(location, from: nil), textView: textView) {
                dismiss()
                clearOptionAffordance()
                present(target, textView: textView)
                consumedClick = true
                return true
            }
            dismiss()
            clearOptionAffordance()
            return false
        case .leftMouseUp:
            if consumedClick, option {
                consumedClick = false
                return true
            }
            consumedClick = false
            dismiss()
            return false
        case .rightMouseDown:
            contextPoint = location
            dismiss()
            return false
        case .mouseExited, .scrollWheel:
            dismiss()
            clearOptionAffordance()
            return false
        default:
            return false
        }
    }

    private func pointerMoved(at location: NSPoint, textView: TextView) {
        let point = textView.convert(location, from: nil)
        guard textView.bounds.contains(point),
              let target = target(at: point, textView: textView),
              let document,
              let service else {
            dismiss()
            return
        }
        if QuickHelp.isHoverVisible, shownRange == target.range {
            return
        }
        dismiss()
        let text = textView.string
        let delay = self.delay
        hoverTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.request(target, url: document.url, service: service, text: text)
        }
    }

    private func present(_ target: Target, textView: TextView) {
        guard let document, let service else { return }
        let text = textView.string
        hoverTask?.cancel()
        hoverTask = Task { [weak self] in
            await self?.request(
                target,
                url: document.url,
                service: service,
                text: text,
                timeout: .seconds(3),
                beepOnFailure: true
            )
        }
    }

    private func request(
        _ target: Target,
        url: URL,
        service: LanguageServerService,
        text: String,
        timeout: Duration = .seconds(60),
        beepOnFailure: Bool = false
    ) async {
        let hover = await service.hoverWhenReady(url: url, position: target.position, timeout: timeout)
        guard !Task.isCancelled else { return }
        guard self.service === service,
              document?.url == url,
              let controller,
              let textView = controller.textView,
              textView.string == text,
              textView.window != nil,
              let hover,
              !QuickHelp.markdown(from: hover).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            if beepOnFailure {
                NSSound.beep()
            }
            return
        }
        QuickHelp.presentHover(hover: hover, anchor: target.anchor, anchorView: textView, controller: controller)
        shownRange = target.range
    }

    private func dismiss() {
        hoverTask?.cancel()
        hoverTask = nil
        shownRange = nil
        QuickHelp.closeHover()
    }

    private func showOptionAffordance(at location: NSPoint, textView: TextView) {
        let point = textView.convert(location, from: nil)
        guard textView.bounds.contains(point), let target = target(at: point, textView: textView) else {
            clearOptionAffordance()
            return
        }
        guard optionRange != target.range else { return }
        optionRange = target.range
        textView.emphasisManager?.removeEmphases(for: optionEmphasis)
        textView.emphasisManager?.addEmphasis(
            Emphasis(range: target.range, style: .dottedUnderline(color: NSColor.secondaryLabelColor)),
            for: optionEmphasis
        )
    }

    private func clearOptionAffordance() {
        guard optionRange != nil else { return }
        optionRange = nil
        controller?.textView?.emphasisManager?.removeEmphases(for: optionEmphasis)
    }

#if DEBUG
    private func startSimulation() {
        guard simulationObserver == nil else { return }
        simulationObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("Quill.e2e.hover"),
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let offset = notification.userInfo?["offset"] as? Int
            let action = notification.userInfo?["key"] as? String
            MainActor.assumeIsolated {
                self?.simulateHover(offset: offset, action: action)
            }
        }
    }

    private func stopSimulation() {
        if let simulationObserver {
            DistributedNotificationCenter.default().removeObserver(simulationObserver)
            self.simulationObserver = nil
        }
    }

    private func simulateHover(offset: Int?, action: String?) {
        guard let textView = controller?.textView,
              let window = textView.window else { return }
        let point: NSPoint
        if let offset, let rect = textView.layoutManager.rectForOffset(offset) {
            point = NSPoint(x: rect.midX, y: rect.midY)
        } else {
            point = NSPoint(x: -40, y: -40)
        }
        let modifiers: NSEvent.ModifierFlags = action == "option" || action == "optionclick"
            ? [.option]
            : action == "cmdclick" ? [.command] : []
        let mouseType: NSEvent.EventType = switch action {
        case "optionclick": .leftMouseDown
        case "cmdclick": .leftMouseUp
        default: .mouseMoved
        }
        guard let event = NSEvent.mouseEvent(
            with: mouseType,
            location: textView.convert(point, to: nil),
            modifierFlags: modifiers,
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: action == "optionclick" ? 1 : 0,
            pressure: 0
        ) else { return }
        NSApp.sendEvent(event)
    }
#endif

    private func target(at point: NSPoint, textView: TextView) -> Target? {
        let text = textView.string as NSString
        guard text.length > 0,
              let offset = textView.layoutManager.textOffsetAtPoint(point) else {
            return nil
        }
        var probes = [point]
        for candidate in [offset, offset + 1, offset - 1] where candidate >= 0 && candidate < text.length {
            if let rect = textView.layoutManager.rectForOffset(candidate) {
                probes.append(NSPoint(x: point.x, y: rect.midY))
            }
        }
        for probe in probes {
            guard let probeOffset = textView.layoutManager.textOffsetAtPoint(probe) else { continue }
            for candidate in [probeOffset, probeOffset - 1, probeOffset + 1] where candidate >= 0 && candidate < text.length {
                guard let range = Self.identifierRange(in: text, at: candidate),
                      let anchor = Self.anchor(for: range, point: probe, textView: textView) else {
                    continue
                }
                let position = PositionMap.position(of: range.location, starts: Self.lineStarts(in: text))
                return Target(range: range, position: position, anchor: anchor)
            }
        }
        return nil
    }

    private static func anchor(for range: NSRange, point: NSPoint, textView: TextView) -> NSRect? {
        let rects = textView.layoutManager.rectsFor(range: range)
        return rects.min { abs($0.midY - point.y) < abs($1.midY - point.y) }
    }

    private static func identifierRange(in text: NSString, at offset: Int) -> NSRange? {
        guard offset >= 0, offset < text.length, isIdentifier(text.character(at: offset)) else { return nil }
        var start = offset
        var end = offset + 1
        while start > 0, isIdentifier(text.character(at: start - 1)) {
            start -= 1
        }
        while end < text.length, isIdentifier(text.character(at: end)) {
            end += 1
        }
        return NSRange(location: start, length: end - start)
    }

    private static func isIdentifier(_ value: UInt16) -> Bool {
        (value >= 97 && value <= 122)
            || (value >= 65 && value <= 90)
            || (value >= 48 && value <= 57)
            || value == 95
    }

    private static func lineStarts(in text: NSString) -> [Int] {
        var starts = [0]
        var index = 0
        while index < text.length {
            if text.character(at: index) == 0x0A {
                starts.append(index + 1)
            }
            index += 1
        }
        return starts
    }
}
