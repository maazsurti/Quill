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
    private var activeObserver: NSObjectProtocol?
    private var resignKeyObserver: NSObjectProtocol?
    private var hoverTask: Task<Void, Never>?
    private var shownRange: NSRange?
    private var optionRange: NSRange?
    private var commandRange: NSRange?
    private var pendingCommandRange: NSRange?
    private var commandTask: Task<Void, Never>?
    private struct Resolution {
        let resolved: Bool
        let serverGeneration: Int
    }
    private var commandResolutions: [ResolutionKey: Resolution] = [:]
    private var resolutionGeneration = 0
    private var consumedCommandClick = false

    private struct ResolutionKey: Hashable {
        let url: URL
        let location: Int
        let length: Int
    }
    private var contextPoint: NSPoint?
    private var consumedClick = false
    private var isExplicitQuickHelp = false
#if DEBUG
    private var simulationObserver: NSObjectProtocol?
#endif
    private(set) static var isCommandHoverVisible = false
    private(set) static var commandHoverRange: NSRange?
    private(set) static var commandHoverRect: NSRect?
    private(set) static var commandHoverPendingRange: NSRange?
    private(set) static var commandHoverResolvedRange: NSRange?
    private let delay: Duration = .milliseconds(600)
    private let optionEmphasis = "quill.quickHelp.option"

    func attach(document: OpenDocument, service: LanguageServerService) {
        if self.document?.url != document.url || self.service !== service {
            dismiss()
        }
        self.document = document
        self.service = service
        refreshCommandAffordance()
    }

    func detach() {
        dismiss()
        clearCommandAffordance()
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
            resolutionGeneration += 1
            commandResolutions.removeAll()
            clearCommandAffordance()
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
        let local = textView.convert(point, from: nil)
        guard textView.bounds.contains(local) else { return false }
        return target(at: local, textView: textView) != nil
    }

    @objc private func jumpToDefinitionFromMenu(_ sender: Any?) {
        guard let textView = controller?.textView, let point = menuPoint(textView: textView) else { return }
        let local = textView.convert(point, from: nil)
        guard textView.bounds.contains(local), let target = target(at: local, textView: textView) else { return }
        controller?.jumpToDefinition(at: target.range)
    }

    @objc private func showQuickHelpFromMenu(_ sender: Any?) {
        guard let textView = controller?.textView, let point = menuPoint(textView: textView) else { return }
        let local = textView.convert(point, from: nil)
        guard textView.bounds.contains(local), let target = target(at: local, textView: textView) else { return }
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
                let consumed = MainActor.assumeIsolated {
                    self.handle(event)
                }
                return consumed ? nil : event
            }
        }
        if activeObserver == nil {
            activeObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didResignActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.dismiss()
                    self?.clearOptionAffordance()
                    self?.clearCommandAffordance()
                }
            }
        }
        if resignKeyObserver == nil, let window = controller.textView?.window {
            let windowNumber = window.windowNumber
            resignKeyObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self,
                          self.controller?.textView?.window?.windowNumber == windowNumber else { return }
                    self.dismiss()
                    self.clearOptionAffordance()
                    self.clearCommandAffordance()
                }
            }
        }
        if scrollObserver == nil, let clipView = controller.scrollView.contentView as NSClipView? {
            scrollObserver = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: clipView,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.dismiss()
                    self?.clearOptionAffordance()
                    self?.clearCommandAffordance()
                }
            }
        }
#if DEBUG
        startSimulation()
#endif
        refreshCommandAffordance()
    }

    private func refreshCommandAffordance() {
        guard let textView = controller?.textView, let window = textView.window else { return }
        guard NSEvent.modifierFlags.contains(.command) else {
            clearCommandAffordance()
            return
        }
        showCommandAffordance(
            at: window.convertPoint(fromScreen: NSEvent.mouseLocation),
            textView: textView
        )
    }

    private func stopObserving() {
        clearCommandAffordance()
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        if let scrollObserver {
            NotificationCenter.default.removeObserver(scrollObserver)
            self.scrollObserver = nil
        }
        if let activeObserver {
            NotificationCenter.default.removeObserver(activeObserver)
            self.activeObserver = nil
        }
        if let resignKeyObserver {
            NotificationCenter.default.removeObserver(resignKeyObserver)
            self.resignKeyObserver = nil
        }
        clearOptionAffordance()
#if DEBUG
        stopSimulation()
#endif
    }

    private func handle(_ event: NSEvent) -> Bool {
        guard let textView = controller?.textView, let window = textView.window else { return false }
        let type = event.type
        let location = event.locationInWindow
        let windowNumber = event.windowNumber
        let option = event.modifierFlags.contains(.option)
        let command = event.modifierFlags.contains(.command)
        if type == .keyDown {
            if event.modifierFlags.contains(.command) {
                return false
            }
            dismiss()
            clearOptionAffordance()
            clearCommandAffordance()
            return false
        }
        if type == .flagsChanged {
            let point = windowNumber == window.windowNumber
                ? location
                : window.convertPoint(fromScreen: NSEvent.mouseLocation)
            if option {
                clearCommandAffordance()
                showOptionAffordance(at: point, textView: textView)
            } else if command {
                dismiss()
                clearOptionAffordance()
                showCommandAffordance(at: point, textView: textView)
            } else {
                clearOptionAffordance()
                clearCommandAffordance()
            }
            return false
        }
        if type == .mouseExited {
            let keeps = pointerKeepsHover(at: event)
            if QuickHelp.isHoverVisible, !keeps, !isExplicitQuickHelp {
                dismiss()
            }
            if !keeps {
                clearOptionAffordance()
                if !commandAffordanceStillApplies(textView: textView) {
                    clearCommandAffordance()
                }
            }
            return false
        }
        if pointerInsideHover(at: event) {
            if type == .mouseMoved {
                if option {
                    clearCommandAffordance()
                    showOptionAffordance(at: location, textView: textView)
                } else if command {
                    showCommandAffordance(at: location, textView: textView)
                } else {
                    clearOptionAffordance()
                    clearCommandAffordance()
                }
            }
            return false
        }
        guard window.windowNumber == windowNumber else {
            if type == .mouseMoved && commandAffordanceStillApplies(textView: textView) {
                return false
            }
            if type == .mouseMoved || type == .leftMouseDown || type == .rightMouseDown || type == .scrollWheel {
                dismiss()
                clearOptionAffordance()
                clearCommandAffordance()
            }
            return false
        }
        switch type {
        case .mouseMoved:
            if isExplicitQuickHelp {
                if option {
                    clearCommandAffordance()
                    showOptionAffordance(at: location, textView: textView)
                } else if command {
                    clearOptionAffordance()
                    showCommandAffordance(at: location, textView: textView)
                } else {
                    clearOptionAffordance()
                    clearCommandAffordance()
                }
                return false
            }
            if pointerKeepsHover(at: event) {
                if option {
                    showOptionAffordance(at: location, textView: textView)
                } else {
                    clearOptionAffordance()
                }
                return false
            }
            if option {
                clearCommandAffordance()
                dismiss()
                showOptionAffordance(at: location, textView: textView)
            } else if command {
                dismiss()
                clearOptionAffordance()
                showCommandAffordance(at: location, textView: textView)
            } else if commandAffordanceStillApplies(textView: textView) {
                return false
            } else {
                clearOptionAffordance()
                clearCommandAffordance()
                pointerMoved(at: location, textView: textView)
            }
            return false
        case .leftMouseDown:
            let local = textView.convert(location, from: nil)
            if command,
               textView.bounds.contains(local),
               let target = target(at: local, textView: textView),
               commandRange == target.range {
                consumedCommandClick = true
                clearCommandAffordance()
                return true
            }
            if option,
               textView.bounds.contains(local),
               let target = target(at: local, textView: textView) {
                dismiss()
                clearOptionAffordance()
                clearCommandAffordance()
                present(target, textView: textView)
                consumedClick = true
                return true
            }
            dismiss()
            clearOptionAffordance()
            clearCommandAffordance()
            return false
        case .leftMouseUp:
            clearCommandAffordance()
            if consumedCommandClick {
                consumedCommandClick = false
                return false
            }
            if consumedClick {
                consumedClick = false
                return true
            }
            return false
        case .rightMouseDown:
            contextPoint = location
            dismiss()
            return false
        case .scrollWheel:
            dismiss()
            clearOptionAffordance()
            clearCommandAffordance()
            return false
        default:
            return false
        }
    }

    private func pointerInsideHover(at event: NSEvent) -> Bool {
        guard let frame = QuickHelp.hoverFrame else { return false }
        return frame.contains(screenPoint(of: event))
    }

    private func pointerKeepsHover(at event: NSEvent) -> Bool {
        guard QuickHelp.isHoverVisible, let textView = controller?.textView, let window = textView.window else {
            return false
        }
        let screen = screenPoint(of: event)
        if QuickHelp.hoverFrame?.contains(screen) == true {
            return true
        }
        guard let shownRange else { return false }
        let point = textView.convert(window.convertPoint(fromScreen: screen), from: nil)
        guard textView.bounds.contains(point) else { return false }
        return textView.layoutManager.rectsFor(range: shownRange).contains {
            $0.insetBy(dx: -2, dy: -4).contains(point)
        }
    }

    private func commandAffordanceStillApplies(textView: TextView) -> Bool {
        guard let commandRange,
              NSEvent.modifierFlags.contains(.command),
              let window = textView.window else { return false }
        let point = textView.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        guard textView.bounds.contains(point) else { return false }
        return textView.layoutManager.rectsFor(range: commandRange).contains {
            $0.insetBy(dx: -4, dy: -4).contains(point)
        }
    }

    private func screenPoint(of event: NSEvent) -> NSPoint {
        if event.type == .mouseExited || event.type == .mouseEntered {
            return NSEvent.mouseLocation
        }
        if let window = event.window ?? NSApp.window(withWindowNumber: event.windowNumber) {
            return window.convertPoint(toScreen: event.locationInWindow)
        }
        return NSEvent.mouseLocation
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
        isExplicitQuickHelp = true
        hoverTask = Task { [weak self] in
            await self?.request(
                target,
                url: document.url,
                service: service,
                text: text,
                timeout: .seconds(10),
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
            isExplicitQuickHelp = false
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
        isExplicitQuickHelp = false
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

    private func showCommandAffordance(at location: NSPoint, textView: TextView) {
        let point = textView.convert(location, from: nil)
        guard textView.bounds.contains(point),
              let target = target(at: point, textView: textView),
              let document, let service else {
            clearCommandAffordance()
            return
        }
        let previousPending = pendingCommandRange
        pendingCommandRange = target.range
        Self.commandHoverPendingRange = target.range
        if commandRange == target.range {
            Self.isCommandHoverVisible = true
            return
        }
        if previousPending == target.range, commandTask != nil {
            return
        }
        let key = ResolutionKey(url: document.url, location: target.range.location, length: target.range.length)
        if let cached = commandResolutions[key], cached.resolved || cached.serverGeneration == service.serverGeneration {
            Self.commandHoverResolvedRange = target.range
            if cached.resolved {
                drawCommandAffordance(target, textView: textView)
            } else {
                hideCommandAffordance()
            }
            return
        }
        hideCommandAffordance()
        Self.commandHoverResolvedRange = nil
        let generation = resolutionGeneration
        let text = textView.string
        let url = document.url
        let range = target.range
        let position = target.position
        commandTask?.cancel()
        let serverGeneration = service.serverGeneration
        commandTask = Task { [weak self] in
            let definitions = await service.definitions(url: url, position: position)
            guard let self, !Task.isCancelled else { return }
            guard generation == self.resolutionGeneration else { return }
            let resolved = !definitions.isEmpty
            self.commandResolutions[key] = Resolution(resolved: resolved, serverGeneration: serverGeneration)
            guard self.pendingCommandRange == range,
                  self.document?.url == url,
                  self.controller?.textView?.string == text else { return }
            Self.commandHoverResolvedRange = range
            self.commandTask = nil
            if resolved, let textView = self.controller?.textView {
                self.drawCommandAffordance(target, textView: textView)
            }
        }
    }

    private func drawCommandAffordance(_ target: Target, textView: TextView) {
        guard let rect = textView.layoutManager.rectsFor(range: target.range).first else {
            hideCommandAffordance()
            return
        }
        var drawRect = rect.insetBy(dx: -2, dy: 1)
        for extra in textView.layoutManager.rectsFor(range: target.range).dropFirst() {
            drawRect = drawRect.union(extra.insetBy(dx: -2, dy: 1))
        }
        drawRect = drawRect.pixelAligned
        commandRange = target.range
        textView.setTokenHighlight(
            path: NSBezierPath(roundedRect: drawRect, xRadius: 3, yRadius: 3),
            color: NSColor.controlAccentColor.withAlphaComponent(0.48)
        )
        textView.setCursorOverride(rect: drawRect, cursor: .pointingHand)
        NSCursor.pointingHand.set()
        Self.isCommandHoverVisible = true
        Self.commandHoverRange = target.range
        Self.commandHoverRect = textView.convert(drawRect, to: nil)
    }

    private func hideCommandAffordance() {
        if commandRange != nil {
            commandRange = nil
            controller?.textView?.setTokenHighlight(path: nil, color: nil)
            controller?.textView?.setCursorOverride(rect: nil, cursor: nil)
            if let textView = controller?.textView, let window = textView.window {
                let point = textView.convert(window.mouseLocationOutsideOfEventStream, from: nil)
                if textView.bounds.contains(point) {
                    NSCursor.iBeam.set()
                }
            }
        }
        Self.isCommandHoverVisible = false
        Self.commandHoverRange = nil
        Self.commandHoverRect = nil
    }

    private func clearCommandAffordance() {
        commandTask?.cancel()
        commandTask = nil
        pendingCommandRange = nil
        Self.commandHoverPendingRange = nil
        Self.commandHoverResolvedRange = nil
        hideCommandAffordance()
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
        if action == "optionkeydown" || action == "optionkeyup"
            || action == "commandkeydown" || action == "commandkeyup" {
            let modifiers: NSEvent.ModifierFlags = action == "optionkeydown" ? [.option]
                : action == "commandkeydown" ? [.command] : []
            guard let event = NSEvent.keyEvent(
                with: .flagsChanged,
                location: textView.convert(point, to: nil),
                modifierFlags: modifiers,
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber,
                context: nil,
                characters: "",
                charactersIgnoringModifiers: "",
                isARepeat: false,
                keyCode: action?.hasPrefix("command") == true ? 55 : 58
            ) else { return }
            NSApp.sendEvent(event)
            return
        }
        let modifiers: NSEvent.ModifierFlags = action == "option" || action == "optionclick"
            ? [.option]
            : action == "cmdclick" || action == "command" ? [.command] : []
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
        if action == "optionclick",
           let up = NSEvent.mouseEvent(
               with: .leftMouseUp,
               location: textView.convert(point, to: nil),
               modifierFlags: modifiers,
               timestamp: ProcessInfo.processInfo.systemUptime,
               windowNumber: window.windowNumber,
               context: nil,
               eventNumber: 0,
               clickCount: 1,
               pressure: 0
           ) {
            NSApp.sendEvent(up)
        }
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
                guard let range = PositionMap.identifierRange(in: text, at: candidate),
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
