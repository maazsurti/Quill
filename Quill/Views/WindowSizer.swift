import SwiftUI
import AppKit

struct WindowSizer: NSViewRepresentable {
    let size: NSSize
    var minimumSize: NSSize?
    var hidesTitleBar = false

    final class Coordinator {
        var didApply = false
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let coordinator = context.coordinator
        let minimum = minimumSize
        DispatchQueue.main.async { [weak view] in
            guard let view, let window = view.window, !coordinator.didApply else { return }
            coordinator.didApply = true
            if let minimum {
                window.contentMinSize = minimum
            }
            if hidesTitleBar {
                window.styleMask.insert(.fullSizeContentView)
                window.titlebarAppearsTransparent = true
                window.titleVisibility = .hidden
                window.isMovableByWindowBackground = true
                window.contentMinSize = minimum ?? size
                if minimum == nil {
                    window.contentMaxSize = size
                }
                window.setFrame(NSRect(origin: window.frame.origin, size: size), display: true)
            } else {
                window.setContentSize(size)
            }
            window.center()
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
