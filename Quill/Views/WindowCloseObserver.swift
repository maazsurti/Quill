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
        weak var window: NSWindow?
        nonisolated(unsafe) private var observer: NSObjectProtocol?
        private var didClose = false

        init(onClose: @escaping () -> Void) {
            self.onClose = onClose
        }

        deinit {
            if let observer {
                NotificationCenter.default.removeObserver(observer)
            }
        }

        func attach(to view: NSView) {
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, let window = view?.window else { return }
                guard self.window !== window || self.observer == nil else { return }
                if let observer = self.observer {
                    NotificationCenter.default.removeObserver(observer)
                    self.observer = nil
                }
                self.window = window
                self.observer = NotificationCenter.default.addObserver(
                    forName: NSWindow.willCloseNotification,
                    object: window,
                    queue: .main
                ) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        guard let self, !self.didClose else { return }
                        self.didClose = true
                        self.onClose()
                    }
                }
            }
        }
    }
}
