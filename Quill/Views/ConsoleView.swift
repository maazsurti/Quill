import SwiftUI

struct ConsoleView: View {
    let controller: WorkspaceController

    enum Filter: String, CaseIterable, Identifiable {
        case all = "All"
        case build = "Build"
        case app = "App"

        var id: String { rawValue }
    }

    @State private var filter: Filter = .all
    @State private var autoScroll = true

    private var visibleLines: [LogLine] {
        switch filter {
        case .all: controller.logLines
        case .build: controller.logLines.filter { $0.source == .build }
        case .app: controller.logLines.filter { $0.source == .app }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            body(in: visibleLines)
        }
        .background(.background)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Picker("Filter", selection: $filter) {
                ForEach(Filter.allCases) { value in
                    Text(value.rawValue).tag(value)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            Spacer()

            Toggle(isOn: $autoScroll) {
                Image(systemName: "arrow.down.to.line")
            }
            .toggleStyle(.button)
            .buttonStyle(.borderless)
            .help("Keep the newest line in view")

            Button {
                controller.logLines.removeAll()
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("Clear the console")
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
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
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: lines.last?.id) {
                guard autoScroll, let last = lines.last else { return }
                proxy.scrollTo(last.id, anchor: .bottom)
            }
        }
    }
}

private struct LogRow: View {
    let line: LogLine

    var body: some View {
        Text(line.text)
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(color)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var color: Color {
        guard let diagnostic = DiagnosticParser.parse(line.text) else { return .primary }
        switch diagnostic.severity {
        case .error: return .red
        case .warning: return .orange
        case .note: return .primary
        }
    }
}
