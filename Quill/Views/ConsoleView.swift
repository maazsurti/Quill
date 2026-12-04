import SwiftUI

struct ConsoleView: View {
    let controller: WorkspaceController
    @Binding var filter: Filter
    @Binding var autoScroll: Bool

    enum Filter: String, CaseIterable, Identifiable {
        case all = "All"
        case build = "Build"
        case app = "App"

        var id: String { rawValue }

        var symbol: String {
            switch self {
            case .all: "list.bullet"
            case .build: "hammer"
            case .app: "app"
            }
        }

        var help: String {
            switch self {
            case .all: "Show all output"
            case .build: "Show build output"
            case .app: "Show app output"
            }
        }
    }

    private var visibleLines: [LogLine] {
        switch filter {
        case .all: controller.logLines
        case .build: controller.logLines.filter { $0.source == .build }
        case .app: controller.logLines.filter { $0.source == .app }
        }
    }

    var body: some View {
        body(in: visibleLines)
    }

    private func body(in lines: [LogLine]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(lines) { line in
                        LogRow(line: line)
                            .id(line.id)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentMargins(.horizontal, 14, for: .scrollContent)
            .contentMargins(.vertical, 8, for: .scrollContent)
            .scrollEdgeEffectStyle(.automatic, for: .top)
            .onChange(of: lines.last?.id) {
                guard autoScroll, let last = lines.last else { return }
                proxy.scrollTo(last.id, anchor: .bottom)
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
}

private struct LogRow: View {
    let line: LogLine

    var body: some View {
        Text(line.text)
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(style)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var style: AnyShapeStyle {
        switch BuildOutputParser.severity(of: line.text) {
        case .error: return AnyShapeStyle(.red)
        case .warning: return AnyShapeStyle(.orange)
        case .note, nil: return AnyShapeStyle(.tertiary)
        }
    }
}
