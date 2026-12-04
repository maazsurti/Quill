import SwiftUI

struct IssuesPane: View {
    let controller: WorkspaceController
    @Binding var filter: IssueFilter

    @State private var collapsedGroups: Set<String> = []
    @State private var metrics = IssuesMetrics()

    fileprivate struct Group: Identifiable {
        let id: String
        let title: String
        let fileURL: URL?
        let items: [Diagnostic]
    }

    private var groups: [Group] {
        var order: [String] = []
        var buckets: [String: [Diagnostic]] = [:]

        for diagnostic in visibleDiagnostics {
            let key = diagnostic.fileURL?.path ?? ""
            if buckets[key] == nil {
                buckets[key] = []
                order.append(key)
            }
            buckets[key]?.append(diagnostic)
        }

        let withFiles = order
            .filter { !$0.isEmpty }
            .sorted { ($0 as NSString).lastPathComponent.localizedStandardCompare(($1 as NSString).lastPathComponent) == .orderedAscending }
        let ordered = withFiles + order.filter { $0.isEmpty }

        return ordered.compactMap { key in
            guard let items = buckets[key] else { return nil }
            if key.isEmpty {
                return Group(id: key, title: "Build", fileURL: nil, items: items)
            }
            return Group(
                id: key,
                title: URL(fileURLWithPath: key).lastPathComponent,
                fileURL: URL(fileURLWithPath: key),
                items: items
            )
        }
    }

    private var visibleDiagnostics: [Diagnostic] {
        controller.diagnostics.filter { filter.matches($0) }
    }

    var body: some View {
        VStack(spacing: 0) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            IssueFilterBar(filter: $filter)
        }
        .accessibilityIdentifier("issues.pane")
    }

    @ViewBuilder
    private var content: some View {
        if controller.diagnostics.isEmpty {
            PaneEmptyState(title: "No Issues", systemImage: "checkmark.circle")
                .accessibilityIdentifier("issues.empty")
        } else if visibleDiagnostics.isEmpty {
            PaneEmptyState(
                title: "No Matching Issues",
                systemImage: "line.3.horizontal.decrease",
                message: "Try a different filter."
            )
            .accessibilityIdentifier("issues.filter.empty")
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(groups) { group in
                        let isExpanded = !collapsedGroups.contains(group.id)
                        IssueGroupHeader(
                            group: group,
                            rootURL: controller.rootURL,
                            isExpanded: isExpanded
                        ) {
                            toggle(group.id)
                        }

                        if isExpanded {
                            ForEach(group.items) { diagnostic in
                                IssueRow(diagnostic: diagnostic, metrics: metrics) {
                                    guard let url = diagnostic.fileURL else { return }
                                    controller.openDocument(at: url, line: diagnostic.line, column: diagnostic.column)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { width in
                metrics.width = width
            }
        }
    }

    private func toggle(_ id: String) {
        if collapsedGroups.contains(id) {
            collapsedGroups.remove(id)
        } else {
            collapsedGroups.insert(id)
        }
    }
}

@Observable
private final class IssuesMetrics {
    var width: CGFloat = 0

    var isNarrow: Bool { width < 340 }
}

private struct IssueGroupHeader: View {
    let group: IssuesPane.Group
    let rootURL: URL
    let isExpanded: Bool
    let toggle: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .frame(width: 10)

                Group {
                    if let url = group.fileURL {
                        FileIconView(spec: FileIcon.spec(for: url, isDirectory: false), size: 12)
                    } else {
                        Color.clear
                    }
                }
                .frame(width: 16)

                Text(group.title)
                    .font(.body)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundStyle(.primary)

                Spacer(minLength: 6)

                Text("\(group.items.count)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(.quaternary, in: .capsule)
            }
            .padding(.trailing, 6)
            .frame(height: 22)
            .contentShape(Rectangle())
            .background(isHovering ? Color.primary.opacity(0.06) : .clear, in: .rect(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(group.fileURL?.path ?? group.title)
        .accessibilityIdentifier("issues.group")
    }
}

private struct IssueRow: View {
    let diagnostic: Diagnostic
    let metrics: IssuesMetrics
    let open: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: open) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: iconName)
                    .font(.system(size: 13))
                    .foregroundStyle(iconColor)
                    .frame(width: 16, alignment: .leading)
                Text(diagnostic.message)
                    .font(.body)
                    .lineLimit(metrics.isNarrow ? 1 : 3)
                    .truncationMode(.tail)
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(.primary)
                if metrics.isNarrow == false, let line = diagnostic.line {
                    Spacer(minLength: 2)
                    Text("\(line)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.leading, 16)
            .padding(.trailing, 6)
            .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
            .contentShape(Rectangle())
            .background(isHovering ? Color.primary.opacity(0.06) : .clear, in: .rect(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .disabled(diagnostic.fileURL == nil)
        .onHover { isHovering = $0 }
        .help(helpText)
        .accessibilityIdentifier("issues.row")
    }

    private var helpText: String {
        var parts: [String] = []
        if let line = diagnostic.line {
            parts.append("Line \(line), column \(diagnostic.column ?? 1)")
        }
        parts.append(diagnostic.target ?? "Compiler output")
        return parts.joined(separator: " · ") + "\n" + diagnostic.message
    }

    private var iconName: String {
        switch diagnostic.severity {
        case .error: "xmark.octagon.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .note: "info.circle"
        }
    }

    private var iconColor: Color {
        switch diagnostic.severity {
        case .error: .red
        case .warning: .yellow
        case .note: .secondary
        }
    }
}
