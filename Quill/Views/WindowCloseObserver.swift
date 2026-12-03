import AppKit
import SwiftUI

struct WindowCloseObserver: NSViewRepresentable {
    let onClose: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onClose: onClose)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.attach(to: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onClose = onClose
    }

    @MainActor
    final class Coordinator {
        var onClose: () -> Void
        private var observer: NSObjectProtocol?
        private var didClose = false

        init(onClose: @escaping () -> Void) {
            self.onClose = onClose
        }

        func attach(to view: NSView) {
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, let window = view?.window else { return }
                self.observer = NotificationCenter.default.addObserver(
                    forName: NSWindow.willCloseNotification,
                    object: window,
                    queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self, !self.didClose else { return }
                        self.didClose = true
                        self.onClose()
                    }
                }
            }
        }
    }
}
