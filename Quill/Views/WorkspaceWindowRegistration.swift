import SwiftUI
import AppKit

struct WorkspaceWindowRegistration: NSViewRepresentable {
    let url: URL
    let controller: WorkspaceController

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.url = url
        context.coordinator.controller = controller
        context.coordinator.attach(to: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.url = url
        context.coordinator.controller = controller
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    @MainActor
    final class Coordinator {
        var url: URL?
        weak var controller: WorkspaceController?
        private var observer: NSObjectProtocol?

        init() {}

        func attach(to view: NSView) {
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, let window = view?.window, let url = self.url, let controller = self.controller else { return }
                WorkspaceWindows.shared.register(url, window: window, controller: controller)
                self.observer = NotificationCenter.default.addObserver(
                    forName: NSWindow.willCloseNotification,
                    object: window,
                    queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self, let url = self.url else { return }
                        WorkspaceWindows.shared.unregister(url, window: window)
                    }
                }
            }
        }
    }
}
