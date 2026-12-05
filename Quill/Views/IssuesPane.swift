import SwiftUI

private enum NavigatorRowID: Hashable {
    case target(String)
    case file(String)
    case issue(UUID)
}

struct IssuesPane: View {
    let controller: WorkspaceController
    @Binding var filter: IssueFilter

    @AppStorage(NavigatorSize.storageKey) private var sidebarFontSize: Double = NavigatorSize.defaultSize
    @State private var collapsed: Set<String> = []
    @State private var selection: NavigatorRowID?

    private var navigatorSize: NavigatorSize {
        NavigatorSize(fontSize: NavigatorSize.clamp(sidebarFontSize))
    }

    private struct IssueNode: Identifiable {
        let id: UUID
        let diagnostic: Diagnostic
        let notes: [Diagnostic]
    }

    private struct FileNode: Identifiable {
        let id: String
        let title: String
        let url: URL
        let issues: [IssueNode]
    }

    private struct TargetNode: Identifiable {
        let id: String
        let title: String
        let files: [FileNode]
        let issues: [IssueNode]

        var count: Int {
            let roots = issues.filter { $0.diagnostic.severity != .note }
            let fileRoots = files.flatMap(\.issues).filter { $0.diagnostic.severity != .note }
            return roots.count + fileRoots.count
        }
    }

    private var nodes: [TargetNode] {
        let all = controller.diagnostics
        let allIDs = Set(all.map(\.id))
        let notes = all.filter { $0.severity == .note && filter.allowsTime($0) }

        func children(of parent: Diagnostic) -> [Diagnostic] {
            var seen: Set<String> = []
            return notes.filter { note in
                guard note.parentID == parent.id, filter.matchesText(note) else { return false }
                let key = [note.message, note.fileURL?.path ?? "", "(note.line ?? 0)", "(note.column ?? 0)"]
                    .joined(separator: "|")
                return seen.insert(key).inserted
            }
        }

        let parents = all.filter { $0.severity != .note && filter.allows($0) }
        let visibleParents = parents.filter { filter.matchesText($0) || children(of: $0).isEmpty == false }
        let orphans = notes.filter { note in
            guard let parentID = note.parentID else { return true }
            return allIDs.contains(parentID) == false
        }

        let entries = visibleParents.map { IssueNode(id: $0.id, diagnostic: $0, notes: children(of: $0)) }
            + orphans.filter { filter.matches($0) }.map { IssueNode(id: $0.id, diagnostic: $0, notes: []) }

        var targetOrder: [String] = []
        var targetBuckets: [String: [IssueNode]] = [:]
        for entry in entries {
            let key = entry.diagnostic.target ?? ""
            if targetBuckets[key] == nil {
                targetBuckets[key] = []
                targetOrder.append(key)
            }
            targetBuckets[key]?.append(entry)
        }

        let orderedTargets = targetOrder.filter { $0.isEmpty == false }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            + targetOrder.filter { $0.isEmpty }

        return orderedTargets.compactMap { key in
            let entries = targetBuckets[key] ?? []
            var fileOrder: [String] = []
            var fileBuckets: [String: [IssueNode]] = [:]
            for entry in entries {
                let fileKey = entry.diagnostic.fileURL?.path ?? ""
                if fileBuckets[fileKey] == nil {
                    fileBuckets[fileKey] = []
                    fileOrder.append(fileKey)
                }
                fileBuckets[fileKey]?.append(entry)
            }
            let files = fileOrder.filter { $0.isEmpty == false }
                .sorted {
                    ($0 as NSString).lastPathComponent.localizedStandardCompare(($1 as NSString).lastPathComponent)
                        == .orderedAscending
                }
                .compactMap { path -> FileNode? in
                    guard let issues = fileBuckets[path] else { return nil }
                    let url = URL(fileURLWithPath: path)
                    return FileNode(
                        id: path,
                        title: url.deletingPathExtension().lastPathComponent,
                        url: url,
                        issues: issues
                    )
                }
            return TargetNode(
                id: key,
                title: key.isEmpty ? "Build" : key,
                files: files,
                issues: fileBuckets[""] ?? []
            )
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            IssueFilterBar(filter: $filter)
        }
    }

    @ViewBuilder
    private var content: some View {
        if controller.diagnostics.isEmpty {
            PaneEmptyState(title: "No Issues", systemImage: "checkmark.circle")
                .accessibilityIdentifier("issues.empty")
        } else if nodes.isEmpty {
            PaneEmptyState(
                title: "No Matching Issues",
                systemImage: "line.3.horizontal.decrease",
                message: "Try a different filter."
            )
            .accessibilityIdentifier("issues.filter.empty")
        } else {
            List(selection: $selection) {
                ForEach(nodes) { target in
                    DisclosureGroup(isExpanded: expansion(for: "target:\(target.id)")) {
                        ForEach(target.files) { file in
                            DisclosureGroup(isExpanded: expansion(for: "file:\(file.id)")) {
                                ForEach(file.issues) { issue in
                                    issueBranch(issue)
                                }
                            } label: {
                                FileRow(title: file.title, url: file.url, size: navigatorSize)
                                    .tag(NavigatorRowID.file(file.id))
                            }
                        }
                        ForEach(target.issues) { issue in
                            issueBranch(issue)
                        }
                    } label: {
                        TargetRow(title: target.title, count: target.count, size: navigatorSize)
                            .tag(NavigatorRowID.target(target.id))
                    }
                }
            }
            .listStyle(.sidebar)
        }
    }

    @ViewBuilder
    private func issueBranch(_ issue: IssueNode) -> some View {
        let row = IssueRow(
            diagnostic: issue.diagnostic,
            size: navigatorSize,
            id: .issue(issue.id),
            selection: $selection,
            open: { open(issue.diagnostic) }
        )
        if issue.notes.isEmpty {
            row
        } else {
            DisclosureGroup(isExpanded: expansion(for: "issue:\(issue.id.uuidString)")) {
                ForEach(issue.notes) { note in
                    IssueRow(
                        diagnostic: note,
                        size: navigatorSize,
                        id: .issue(note.id),
                        selection: $selection,
                        open: { open(note, fallback: issue.diagnostic) }
                    )
                }
            } label: {
                row
            }
        }
    }

    private func expansion(for id: String) -> Binding<Bool> {
        Binding(
            get: { collapsed.contains(id) == false },
            set: { isExpanded in
                if isExpanded {
                    collapsed.remove(id)
                } else {
                    collapsed.insert(id)
                }
            }
        )
    }

    private func open(_ diagnostic: Diagnostic, fallback: Diagnostic? = nil) {
        guard let url = diagnostic.fileURL ?? fallback?.fileURL else { return }
        controller.openDocument(
            at: url,
            line: diagnostic.line ?? fallback?.line,
            column: diagnostic.column ?? fallback?.column
        )
    }
}

private struct TargetRow: View {
    let title: String
    let count: Int
    let size: NavigatorSize

    var body: some View {
        HStack(spacing: 6) {
            Group {
                if let image = XcodeIconProvider.templateImage(for: .framework, platform: .iOS) {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                } else {
                    Image(systemName: "shippingbox.fill")
                        .foregroundStyle(.yellow)
                }
            }
            .frame(width: size.iconSize, height: size.iconSize)

            Text(title)
                .font(.system(size: size.fontSize))
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 0)
        }
        .badge(count)
        .help(title)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue("\(count) \(count == 1 ? "issue" : "issues")")
        .accessibilityIdentifier("issues.group")
    }
}

private struct FileRow: View {
    let title: String
    let url: URL
    let size: NavigatorSize

    var body: some View {
        HStack(spacing: 6) {
            FileIconView(spec: FileIcon.spec(for: url, isDirectory: false), size: size.fontSize)
                .frame(width: size.iconSize, height: size.iconSize)

            Text(title)
                .font(.system(size: size.fontSize))
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 0)
        }
        .help(url.path)
        .accessibilityIdentifier("issues.group")
    }
}

private struct IssueRow: View {
    let diagnostic: Diagnostic
    let size: NavigatorSize
    let id: NavigatorRowID
    let selection: Binding<NavigatorRowID?>
    let open: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbolName)
                .font(.system(size: diagnostic.isFixIt ? 6 : size.fontSize))
                .foregroundStyle(tint)
                .frame(width: size.iconSize, alignment: .center)

            Text(displayMessage)
                .font(.system(size: size.fontSize))
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .tag(id)
        .onTapGesture {
            selection.wrappedValue = id
            open()
        }
        .help(helpText)
        .accessibilityIdentifier("issues.row")
    }

    private var displayMessage: String {
        guard let first = diagnostic.message.first, first.isLowercase,
              diagnostic.message.dropFirst().first != ":" else {
            return diagnostic.message
        }
        return String(first).uppercased() + diagnostic.message.dropFirst()
    }

    private var symbolName: String {
        switch diagnostic.severity {
        case .error: "xmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .note: diagnostic.isFixIt ? "circle.fill" : "exclamationmark.circle.fill"
        }
    }

    private var tint: Color {
        switch diagnostic.severity {
        case .error: .red
        case .warning: .yellow
        case .note: .secondary
        }
    }

    private var helpText: String {
        var parts: [String] = []
        if let line = diagnostic.line {
            parts.append("Line \(line), column \(diagnostic.column ?? 1)")
        }
        parts.append(diagnostic.target ?? "Compiler output")
        return parts.joined(separator: " · ") + "\n" + diagnostic.message
    }
}
