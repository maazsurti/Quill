import AppKit
import CodeEditSourceEditor
import CodeEditTextView
import LanguageServerProtocol

@MainActor
final class HoverHelp: NSObject, TextViewCoordinator {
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
#if DEBUG
    private var simulationObserver: NSObjectProtocol?
#endif
    private let delay: Duration = .milliseconds(600)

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
        controller = nil
        document = nil
        service = nil
    }

    nonisolated func prepareCoordinator(controller: TextViewController) {
        MainActor.assumeIsolated {
            start(controller)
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
        }
    }

    nonisolated func destroy() {
        MainActor.assumeIsolated {
            detach()
        }
    }

    private func start(_ controller: TextViewController) {
        self.controller = controller
        controller.view.window?.acceptsMouseMovedEvents = true
        if monitor == nil {
            monitor = NSEvent.addLocalMonitorForEvents(
                matching: [.mouseMoved, .mouseExited, .leftMouseDown, .rightMouseDown, .leftMouseUp, .keyDown, .scrollWheel]
            ) { [weak self] event in
                guard let self else { return event }
                let type = event.type
                let location = event.locationInWindow
                let windowNumber = event.windowNumber
                MainActor.assumeIsolated {
                    self.handle(type: type, location: location, windowNumber: windowNumber)
                }
                return event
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
#if DEBUG
        stopSimulation()
#endif
    }

    private func handle(type: NSEvent.EventType, location: NSPoint, windowNumber: Int) {
        guard let textView = controller?.textView, let window = textView.window else { return }
        if type == .keyDown {
            dismiss()
            return
        }
        guard window.windowNumber == windowNumber else { return }
        switch type {
        case .mouseMoved:
            pointerMoved(at: location, textView: textView)
        case .mouseExited, .leftMouseDown, .rightMouseDown, .leftMouseUp, .scrollWheel:
            dismiss()
        default:
            break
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

    private func request(_ target: Target, url: URL, service: LanguageServerService, text: String) async {
        let hover = await service.hoverWhenReady(url: url, position: target.position)
        guard !Task.isCancelled,
              self.service === service,
              document?.url == url,
              let controller,
              let textView = controller.textView,
              textView.string == text,
              textView.window != nil,
              let hover,
              !QuickHelp.markdown(from: hover).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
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

#if DEBUG
    private func startSimulation() {
        guard simulationObserver == nil else { return }
        simulationObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("Quill.e2e.hover"),
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let offset = notification.userInfo?["offset"] as? Int
            MainActor.assumeIsolated {
                self?.simulateHover(offset: offset)
            }
        }
    }

    private func stopSimulation() {
        if let simulationObserver {
            DistributedNotificationCenter.default().removeObserver(simulationObserver)
            self.simulationObserver = nil
        }
    }

    private func simulateHover(offset: Int?) {
        guard let textView = controller?.textView,
              let window = textView.window else { return }
        let point: NSPoint
        if let offset, let rect = textView.layoutManager.rectForOffset(offset) {
            point = NSPoint(x: rect.midX, y: rect.midY)
        } else {
            point = NSPoint(x: -40, y: -40)
        }
        guard let event = NSEvent.mouseEvent(
            with: .mouseMoved,
            location: textView.convert(point, to: nil),
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 0,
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
        var candidates = [offset]
        if offset > 0 {
            candidates.append(offset - 1)
        }
        for candidate in candidates where candidate >= 0 && candidate < text.length {
            guard let range = Self.identifierRange(in: text, at: candidate),
                  let anchor = Self.anchor(for: range, point: point, textView: textView) else {
                continue
            }
            let position = PositionMap.position(of: range.location, starts: Self.lineStarts(in: text))
            return Target(range: range, position: position, anchor: anchor)
        }
        return nil
    }

    private static func anchor(for range: NSRange, point: NSPoint, textView: TextView) -> NSRect? {
        let rects = textView.layoutManager.rectsFor(range: range)
        guard let rect = rects.first(where: { $0.insetBy(dx: -0.5, dy: -0.5).contains(point) }) else {
            return nil
        }
        return rect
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
