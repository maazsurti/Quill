import SwiftUI

struct LayoutMetricsKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

extension View {
    func layoutMetric(_ name: String) -> some View {
        background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: LayoutMetricsKey.self,
                    value: [name: proxy.frame(in: .named(LayoutMetricsSpace.name))]
                )
            }
        }
    }
}

enum LayoutMetricsSpace {
    static let name = "layout-metrics"
}

struct LayoutMetricsReader<Content: View>: View {
    let content: Content
    let onMetrics: ([String: CGRect]) -> Void

    init(onMetrics: @escaping ([String: CGRect]) -> Void, @ViewBuilder content: () -> Content) {
        self.onMetrics = onMetrics
        self.content = content()
    }

    var body: some View {
        content
            .coordinateSpace(name: LayoutMetricsSpace.name)
            .onPreferenceChange(LayoutMetricsKey.self, perform: onMetrics)
    }
}
