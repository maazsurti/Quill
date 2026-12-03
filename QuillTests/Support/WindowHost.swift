import AppKit
import SwiftUI

@MainActor
final class WindowHost<Content: View> {
    let window: NSWindow
    let box = MetricBox()
    let hostingView: NSHostingView<LayoutMetricsReader<AnyView>>

    init(size: CGSize, @ViewBuilder content: () -> Content) {
        let reader = LayoutMetricsReader(onMetrics: { [box] values in box.values = values }) {
            AnyView(content())
        }
        hostingView = NSHostingView(rootView: reader)
        window = NSWindow(
            contentRect: NSRect(origin: CGPoint(x: 0, y: 0), size: size),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.toolbar = NSToolbar(identifier: "QuillTestToolbar")
        window.toolbarStyle = .unified
        window.titlebarAppearsTransparent = true
        window.contentView = hostingView
        window.setFrame(NSRect(origin: CGPoint(x: -4000, y: -4000), size: size), display: false)
        window.orderBack(nil)
    }

    var metrics: [String: CGRect] { box.values }

    func metric(_ name: String) -> CGRect? { box.values[name] }

    func close() {
        window.orderOut(nil)
    }
}
