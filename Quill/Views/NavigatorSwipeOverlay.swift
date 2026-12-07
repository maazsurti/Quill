import AppKit
import SwiftUI

struct NavigatorSwipeOverlay: NSViewRepresentable {
    let onSwipe: (Int) -> Void

    func makeNSView(context: Context) -> NavigatorSwipeView {
        let view = NavigatorSwipeView()
        view.onSwipe = onSwipe
        return view
    }

    func updateNSView(_ view: NavigatorSwipeView, context: Context) {
        view.onSwipe = onSwipe
    }
}

final class NavigatorSwipeView: NSView {
    var onSwipe: ((Int) -> Void)?
    private var total: CGFloat = 0
    private var lastFire = Date.distantPast

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let event = NSApp.currentEvent else { return nil }
        if event.type == .swipe {
            return isEditingText ? nil : self
        }
        guard event.type == .scrollWheel else { return nil }
        let x = event.scrollingDeltaX
        let y = event.scrollingDeltaY
        guard abs(x) > 0, abs(x) > abs(y) else { return nil }
        return isEditingText ? nil : self
    }

    override func swipe(with event: NSEvent) {
        guard abs(event.deltaX) > 0.5, !isEditingText else {
            super.swipe(with: event)
            return
        }
        fire(event.deltaX > 0 ? 1 : -1)
    }

    override func scrollWheel(with event: NSEvent) {
        if event.phase == .began {
            total = 0
        }
        total += event.scrollingDeltaX
        let finished = event.phase == .ended || event.phase == .cancelled
        let wheel = event.phase == [] && event.momentumPhase == []
        guard finished || wheel else { return }
        let distance = total
        total = 0
        guard abs(distance) > 50 else { return }
        fire(distance < 0 ? 1 : -1)
    }

    private var isEditingText: Bool {
        NSApp.keyWindow?.firstResponder is NSTextView
    }

    private func fire(_ direction: Int) {
        let now = Date()
        guard now.timeIntervalSince(lastFire) > 0.35 else { return }
        lastFire = now
        onSwipe?(direction)
    }
}
