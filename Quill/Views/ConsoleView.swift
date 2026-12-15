import SwiftUI

struct ConsoleView: View {
    let controller: WorkspaceController
    @Binding var autoScroll: Bool
    @State private var scrollPosition = ScrollPosition(edge: .bottom)
    @State private var bottomOffset: CGFloat = 0
    @State private var viewportHeight: CGFloat = 0

    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    private static let scrollSpace = "quill.console.scroll"

    var body: some View {
        body(in: controller.logLines)
    }

    private func body(in lines: [LogLine]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(lines) { line in
                            LogRow(line: line)
                                .id(line.id)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    GeometryReader { geometry in
                        Color.clear.preference(
                            key: BottomAnchor.self,
                            value: geometry.frame(in: .named(Self.scrollSpace)).minY
                        )
                    }
                    .frame(height: 1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .coordinateSpace(name: Self.scrollSpace)
            .contentMargins(.horizontal, 14, for: .scrollContent)
            .contentMargins(.vertical, 8, for: .scrollContent)
            .scrollEdgeEffectStyle(.automatic, for: .top)
            .scrollPosition($scrollPosition)
            .overlay {
                GeometryReader { geometry in
                    Color.clear.preference(key: ViewportHeight.self, value: geometry.size.height)
                }
            }
            .onPreferenceChange(BottomAnchor.self) { if bottomOffset != $0 { bottomOffset = $0 } }
            .onPreferenceChange(ViewportHeight.self) { if viewportHeight != $0 { viewportHeight = $0 } }
            .onChange(of: scrollPosition) { _, position in
                guard position.isPositionedByUser else { return }
                autoScroll = bottomOffset <= viewportHeight + 2
            }
            .onChange(of: autoScroll) { _, following in
                guard following, let last = lines.last else { return }
                proxy.scrollTo(last.id, anchor: .bottom)
            }
            .onChange(of: lines.last?.id) {
                guard autoScroll, let last = lines.last else { return }
                proxy.scrollTo(last.id, anchor: .bottom)
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .overlay(alignment: .topLeading) {
            if lines.isEmpty {
                Text("No Output")
                    .font(chrome.font(11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .allowsHitTesting(false)
            }
        }
    }
}

private struct BottomAnchor: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

private struct ViewportHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

private struct LogRow: View {
    let line: LogLine

    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    var body: some View {
        HStack(spacing: 6) {
            if let time = line.time {
                Text(time)
                    .foregroundStyle(.tertiary)
            }
            if let category = line.category {
                Text("[\(category)]")
                    .foregroundStyle(.tertiary)
            }
            Text(line.message ?? line.text)
                .foregroundStyle(foreground)
            Spacer(minLength: 0)
        }
        .font(chrome.font(11, design: .monospaced))
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            background.padding(.horizontal, -8)
        }
        .overlay(alignment: .leading) {
            if let bar {
                Rectangle()
                    .fill(bar)
                    .frame(width: 2)
                    .offset(x: -8)
            }
        }
        .padding(.vertical, 1)
    }

    private var foreground: AnyShapeStyle {
        if line.source == .system { return AnyShapeStyle(.secondary) }
        switch line.level {
        case .debug: return AnyShapeStyle(.secondary)
        case .default, .info, .warning, .error, .fault: return AnyShapeStyle(.primary)
        }
    }

    private var background: Color {
        guard line.source != .system else { return .clear }
        switch line.level {
        case .error: return Color.yellow.opacity(0.14)
        case .warning: return Color.orange.opacity(0.14)
        case .fault: return Color.red.opacity(0.14)
        case .default, .info, .debug: return .clear
        }
    }

    private var bar: Color? {
        guard line.source != .system else { return nil }
        switch line.level {
        case .error: return .yellow
        case .warning: return .orange
        case .fault: return .red
        case .default, .info, .debug: return nil
        }
    }
}
