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
                            IssueRow(diagnostic: diagnostic) {
                                guard let url = diagnostic.fileURL else { return }
                                controller.openDocument(at: url, line: diagnostic.line, column: diagnostic.column)
                            }
                        }
                    } header: {
                        HStack {
                            Text(group.title)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .help(group.fileURL?.path ?? group.title)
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
    let open: () -> Void

    @State private var isExcerptExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button(action: open) {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: iconName)
                        .foregroundStyle(iconColor)
                        .font(.callout)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(diagnostic.message)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .help(diagnostic.message)
                        if let location = locationText {
                            Text(location)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(diagnostic.fileURL == nil)

            if diagnostic.excerpt.isEmpty == false {
                DisclosureGroup(isExpanded: $isExcerptExpanded) {
                    Text(diagnostic.excerpt.joined(separator: "\n"))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 2)
                } label: {
                    Text("Compiler output")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.leading, 22)
            }
        }
        .padding(.vertical, 3)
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
