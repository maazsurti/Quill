import SwiftUI

struct IssuesPane: View {
    let controller: WorkspaceController

    private struct Group: Identifiable {
        let id: String
        let title: String
        let fileURL: URL?
        let items: [Diagnostic]
    }

    private var groups: [Group] {
        var order: [String] = []
        var buckets: [String: [Diagnostic]] = [:]

        for diagnostic in controller.diagnostics {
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

    var body: some View {
        if controller.diagnostics.isEmpty {
            ContentUnavailableView("No Issues", systemImage: "checkmark.circle")
        } else {
            List {
                ForEach(groups) { group in
                    Section {
                        ForEach(group.items) { diagnostic in
                            Button {
                                guard let url = diagnostic.fileURL else { return }
                                controller.openDocument(at: url, line: diagnostic.line, column: diagnostic.column)
                            } label: {
                                IssueRow(diagnostic: diagnostic)
                            }
                            .buttonStyle(.plain)
                            .disabled(diagnostic.fileURL == nil)
                        }
                    } header: {
                        HStack {
                            Text(group.title)
                            Spacer()
                            Text(counts(for: group.items))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .listStyle(.sidebar)
        }
    }

    private func counts(for items: [Diagnostic]) -> String {
        let errors = items.count { $0.severity == .error }
        let warnings = items.count { $0.severity == .warning }
        var parts: [String] = []
        if errors > 0 { parts.append(pluralized(errors, "error")) }
        if warnings > 0 { parts.append(pluralized(warnings, "warning")) }
        return parts.joined(separator: ", ")
    }

    private func pluralized(_ count: Int, _ word: String) -> String {
        count == 1 ? "1 \(word)" : "\(count) \(word)s"
    }
}

private struct IssueRow: View {
    let diagnostic: Diagnostic

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: iconName)
                .foregroundStyle(iconColor)
                .font(.callout)
            VStack(alignment: .leading, spacing: 2) {
                Text(diagnostic.message)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                if let location = locationText {
                    Text(location)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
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

    private var locationText: String? {
        guard let line = diagnostic.line else { return nil }
        return "\(line):\(diagnostic.column ?? 1)"
    }
}
