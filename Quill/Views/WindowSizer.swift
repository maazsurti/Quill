import SwiftUI
import AppKit

struct WindowSizer: NSViewRepresentable {
    let size: NSSize
    var minimumSize: NSSize?
    var maximumSize: NSSize?
    var hidesTitleBar = false

    final class Coordinator {
        var didApply = false
        var appliedMinimum: NSSize?
        var latestMinimum: NSSize?
        var hasLatestMinimum = false
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let coordinator = context.coordinator
        DispatchQueue.main.async { [weak view] in
            guard let view, let window = view.window, !coordinator.didApply else { return }
            coordinator.didApply = true
            let minimum = coordinator.hasLatestMinimum ? coordinator.latestMinimum : minimumSize
            coordinator.appliedMinimum = minimum
            if let minimum {
                window.contentMinSize = minimum
            }
            if hidesTitleBar {
                window.styleMask.insert(.fullSizeContentView)
                window.titlebarAppearsTransparent = true
                window.titleVisibility = .hidden
                window.isMovableByWindowBackground = true
                window.contentMinSize = minimum ?? size
                if let maximumSize {
                    window.contentMaxSize = maximumSize
                } else if minimum == nil {
                    window.contentMaxSize = size
                }
                window.setFrame(NSRect(origin: window.frame.origin, size: size), display: true)
            } else {
                window.setContentSize(size)
            }
            if let minimum {
                let current = window.contentView?.bounds.size ?? window.frame.size
                let grown = NSSize(width: max(current.width, minimum.width), height: max(current.height, minimum.height))
                if grown != current {
                    window.setContentSize(grown)
                }
            }
            window.center()
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        let coordinator = context.coordinator
        coordinator.latestMinimum = minimumSize
        coordinator.hasLatestMinimum = true
        guard coordinator.didApply, minimumSize != coordinator.appliedMinimum else { return }
        coordinator.appliedMinimum = minimumSize
        guard let newMinimum = minimumSize else { return }
        DispatchQueue.main.async { [weak nsView] in
            guard let nsView, let window = nsView.window else { return }
            window.contentMinSize = newMinimum
            let current = window.contentView?.bounds.size ?? window.frame.size
            let grown = NSSize(width: max(current.width, newMinimum.width), height: max(current.height, newMinimum.height))
            if grown != current {
                window.setContentSize(grown)
            }
        }
    }
}
