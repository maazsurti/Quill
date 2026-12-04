import AppKit
import SwiftUI

struct TabStripScrollView: NSViewRepresentable {
    let contentWidth: CGFloat
    let activeOffset: CGFloat?
    let content: AnyView

    init<C: View>(contentWidth: CGFloat, activeOffset: CGFloat?, @ViewBuilder content: () -> C) {
        self.contentWidth = contentWidth
        self.activeOffset = activeOffset
        self.content = AnyView(content())
    }

    @Environment(\.layoutMetricsStore) private var metricsStore

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        scrollView.drawsBackground = false
        scrollView.horizontalScrollElasticity = .none
        scrollView.verticalScrollElasticity = .none
        let hostedView = NSHostingView(rootView: hostedContent)
        hostedView.frame = NSRect(x: 0, y: 0, width: contentWidth, height: 28)
        hostedView.autoresizingMask = [.width]
        scrollView.documentView = hostedView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let hostedView = scrollView.documentView as? NSHostingView<AnyView> else { return }
        hostedView.rootView = hostedContent
        let width = max(contentWidth, scrollView.bounds.width)
        hostedView.frame = NSRect(x: 0, y: 0, width: width, height: 28)
        guard let activeOffset else { return }
        let visible = scrollView.contentView.bounds
        if activeOffset < visible.minX {
            scrollView.contentView.scroll(to: NSPoint(x: activeOffset, y: visible.minY))
        } else if activeOffset + TabChromeMetrics.width > visible.maxX {
            let target = activeOffset + TabChromeMetrics.width - visible.width
            scrollView.contentView.scroll(to: NSPoint(x: target, y: visible.minY))
        }
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    private var hostedContent: AnyView {
        AnyView(
            content
                .environment(\.layoutMetricsStore, metricsStore)
                .coordinateSpace(name: LayoutMetricsSpace.name)
        )
    }
}
