import SwiftUI
import AppKit

struct WindowKeyObserver: NSViewRepresentable {
    let onBecomeKey: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onBecomeKey: onBecomeKey)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.attach(to: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onBecomeKey = onBecomeKey
    }

    @MainActor
    final class Coordinator {
        var onBecomeKey: () -> Void
        weak var window: NSWindow?
        private var observer: NSObjectProtocol?

        init(onBecomeKey: @escaping () -> Void) {
            self.onBecomeKey = onBecomeKey
        }

        func attach(to view: NSView) {
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, let window = view?.window else { return }
                self.window = window
                self.observer = NotificationCenter.default.addObserver(
                    forName: NSWindow.didBecomeKeyNotification,
                    object: window,
                    queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.onBecomeKey()
                    }
                }
            }
        }
    }
}
