import AppKit
import SwiftUI

struct SelectionKeyMonitor: NSViewRepresentable {
    var onMove: (Int, Bool) -> Void
    var onSelectAll: (() -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(onMove: onMove, onSelectAll: onSelectAll)
    }

    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        view.coordinator = context.coordinator
        return view
    }

    func updateNSView(_ nsView: MonitorView, context: Context) {
        context.coordinator.onMove = onMove
        context.coordinator.onSelectAll = onSelectAll
        nsView.coordinator = context.coordinator
    }

    static func dismantleNSView(_ nsView: MonitorView, coordinator: Coordinator) {
        coordinator.stop()
    }

    final class MonitorView: NSView {
        weak var coordinator: Coordinator?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            coordinator?.attach(to: window)
        }
    }

    @MainActor
    final class Coordinator {
        var onMove: (Int, Bool) -> Void
        var onSelectAll: (() -> Void)?
        private weak var hostWindow: NSWindow?
        private var monitor: Any?

        init(onMove: @escaping (Int, Bool) -> Void, onSelectAll: (() -> Void)?) {
            self.onMove = onMove
            self.onSelectAll = onSelectAll
        }

        func attach(to window: NSWindow?) {
            hostWindow = window
            if window == nil {
                stop()
                return
            }
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, self.handle(event) else { return event }
                return nil
            }
        }

        func stop() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }

        private func handle(_ event: NSEvent) -> Bool {
            guard let window = hostWindow, event.window === window else { return false }
            guard window.attachedSheet == nil else { return false }
            if window.firstResponder is NSText { return false }

            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let relevantFlags = flags.intersection([.command, .option, .control, .shift])

            if relevantFlags == .command, event.charactersIgnoringModifiers?.lowercased() == "a" {
                guard let onSelectAll else { return false }
                onSelectAll()
                return true
            }

            if relevantFlags.isEmpty || relevantFlags == .shift {
                let extending = relevantFlags == .shift
                if event.keyCode == 126 {
                    onMove(-1, extending)
                    return true
                }
                if event.keyCode == 125 {
                    onMove(1, extending)
                    return true
                }
            }

            return false
        }
    }
}
