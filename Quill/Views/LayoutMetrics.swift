import SwiftUI

struct LayoutMetricsKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

@MainActor
@Observable
final class LayoutMetricsStore {
    var values: [String: CGRect] = [:]
}

private struct LayoutMetricsStoreKey: EnvironmentKey {
    static let defaultValue: LayoutMetricsStore? = nil
}

extension EnvironmentValues {
    var layoutMetricsStore: LayoutMetricsStore? {
        get { self[LayoutMetricsStoreKey.self] }
        set { self[LayoutMetricsStoreKey.self] = newValue }
    }
}

extension View {
    func layoutMetric(_ name: String) -> some View {
        background {
            LayoutMetricWriter(name: name)
        }
    }
}

private struct LayoutMetricWriter: View {
    let name: String
    @Environment(\.layoutMetricsStore) private var store

    var body: some View {
        GeometryReader { proxy in
            let frame = proxy.frame(in: .named(LayoutMetricsSpace.name))
            Color.clear
                .preference(key: LayoutMetricsKey.self, value: [name: frame])
                .task(id: frame) { store?.values[name] = frame }
        }
    }
}

enum LayoutMetricsSpace {
    static let name = "layout-metrics"
}

struct LayoutMetricsReader<Content: View>: View {
    let content: Content
    let onMetrics: ([String: CGRect]) -> Void

    @State private var store = LayoutMetricsStore()
    @State private var outerMetrics: [String: CGRect] = [:]

    init(onMetrics: @escaping ([String: CGRect]) -> Void, @ViewBuilder content: () -> Content) {
        self.onMetrics = onMetrics
        self.content = content()
    }

    var body: some View {
        content
            .environment(\.layoutMetricsStore, store)
            .coordinateSpace(name: LayoutMetricsSpace.name)
            .onPreferenceChange(LayoutMetricsKey.self) { outerMetrics = $0 }
            .onChange(of: outerMetrics) { _, _ in publish() }
            .onChange(of: store.values) { _, _ in publish() }
    }

    private func publish() {
        onMetrics(outerMetrics.merging(store.values) { _, new in new })
    }
}
