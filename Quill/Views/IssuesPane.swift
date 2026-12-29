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
    @State private var expandedIssues: Set<String> = []
    @State private var selection: NavigatorRowID?

    private var navigatorSize: NavigatorSize {
        NavigatorSize(fontSize: NavigatorSize.clamp(sidebarFontSize))
    }

    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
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
            let roots = issues.filter { WorkspaceController.isRootIssue($0.diagnostic) }
            let fileRoots = files.flatMap(\.issues).filter { WorkspaceController.isRootIssue($0.diagnostic) }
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
                    title: url.lastPathComponent,
                    url: url,
                    issues: issues
                )
            }

        let title = controller.container?.name ?? controller.selectedScheme ?? controller.projectURL.deletingPathExtension().lastPathComponent
        return [TargetNode(id: title, title: title, files: files, issues: fileBuckets[""] ?? [])]
    }

    var body: some View {
        VStack(spacing: 0) {
            if let suggestion = controller.packageRecoverySuggestion {
                packageRecoveryBanner(suggestion)
            }
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            IssueFilterBar(filter: $filter)
        }
    }

    private func packageRecoveryBanner(_ suggestion: PackageRecoverySuggestion) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .padding(.top, 1)
                Text(suggestion.title)
                    .font(.system(size: chrome.fontSize, weight: .semibold))
                    .foregroundStyle(.primary)
                Spacer(minLength: 4)
                Button {
                    controller.dismissPackageRecoverySuggestion()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("issues.packageRecovery.dismiss")
            }
            Text(suggestion.detail)
                .font(.system(size: max(10, chrome.fontSize - 1)))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                controller.applyPackageRecoverySuggestion()
            } label: {
                HStack(spacing: 5) {
                    if controller.isPackageActionRunning {
                        ProgressView()
                            .controlSize(.mini)
                    }
                    Text(suggestion.actionTitle)
                }
                .font(.system(size: max(10, chrome.fontSize - 1), weight: .medium))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(controller.isPackageActionRunning)
            .accessibilityIdentifier("issues.packageRecovery.action")
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Color.orange.opacity(0.28), lineWidth: 1)
        )
        .padding(.horizontal, 8)
        .padding(.top, 6)
        .accessibilityIdentifier("issues.packageRecovery")
    }

    @ViewBuilder
    private var content: some View {
        if controller.isLoadingProject || !controller.hasDiagnosticsVerdict {
            VStack(spacing: 8) {
                ProgressView()
                Text("Loading…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("issues.loading")
        } else if controller.diagnostics.isEmpty {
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
                ForEach(Array(flatRows.enumerated()), id: \.element.id) { index, row in
                    flatRowView(row, isLast: index == flatRows.count - 1)
                }
            }
            .listStyle(.sidebar)
            .contentMargins(.horizontal, 8, for: .scrollContent)
            .contentMargins(.top, 6, for: .scrollContent)
            .focusable()
            .onKeyPress(.upArrow) {
                moveSelection(by: -1)
                return .handled
            }
            .onKeyPress(.downArrow) {
                moveSelection(by: 1)
                return .handled
            }
        }
    }

    private struct FlatRow: Identifiable {
        enum Kind {
            case target(TargetNode)
            case file(FileNode)
            case issue(IssueNode, fileURL: URL?)
            case note(Diagnostic, parent: Diagnostic)
        }

        let id: String
        let level: Int
        let kind: Kind
        let expansionID: String?
    }

    private func rowID(for row: FlatRow) -> NavigatorRowID? {
        switch row.kind {
        case .target(let target):
            return .target(target.id)
        case .file(let file):
            return .file(file.id)
        case .issue(let issue, _):
            return .issue(issue.id)
        case .note:
            return nil
        }
    }

    private func moveSelection(by delta: Int) {
        let ids = flatRows.compactMap(rowID(for:))
        guard ids.isEmpty == false else { return }
        if let selection, let index = ids.firstIndex(of: selection) {
            let next = max(0, min(ids.count - 1, index + delta))
            self.selection = ids[next]
        } else {
            self.selection = delta >= 0 ? ids.first : ids.last
        }
    }

    private var flatRows: [FlatRow] {
        var rows: [FlatRow] = []
        func appendIssue(_ issue: IssueNode, level: Int, fileURL: URL? = nil) {
            let issueID = "issue:\(issue.id.uuidString)"
            rows.append(FlatRow(
                id: issueID,
                level: level,
                kind: .issue(issue, fileURL: fileURL),
                expansionID: issue.notes.isEmpty ? nil : issueID
            ))
            guard expandedIssues.contains(issueID) else { return }
            for note in issue.notes {
                rows.append(FlatRow(
                    id: "note:\(note.id.uuidString)",
                    level: level + 1,
                    kind: .note(note, parent: issue.diagnostic),
                    expansionID: nil
                ))
            }
        }
        for target in nodes {
            let targetID = "target:\(target.id)"
            let hasChildren = target.files.isEmpty == false || target.issues.isEmpty == false
            rows.append(FlatRow(
                id: targetID,
                level: 0,
                kind: .target(target),
                expansionID: hasChildren ? targetID : nil
            ))
            guard collapsed.contains(targetID) == false else { continue }
            for file in target.files {
                let fileID = "file:\(file.id)"
                rows.append(FlatRow(
                    id: fileID,
                    level: 1,
                    kind: .file(file),
                    expansionID: file.issues.isEmpty ? nil : fileID
                ))
                guard collapsed.contains(fileID) == false else { continue }
                for issue in file.issues {
                    appendIssue(issue, level: 2, fileURL: file.url)
                }
            }
            for issue in target.issues {
                appendIssue(issue, level: 1)
            }
        }
        return rows
    }

    @ViewBuilder
    private func flatRowView(_ row: FlatRow, isLast: Bool) -> some View {
        HStack(alignment: rowAlignment(for: row), spacing: 4) {
            if let expansionID = row.expansionID {
                Image(systemName: isExpanded(expansionID) ? "chevron.down" : "chevron.right")
                    .font(chrome.font(navigatorSize.headerFontSize, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: chrome.scaled(12), alignment: .center)
                    .accessibilityLabel(isExpanded(expansionID) ? "Collapse" : "Expand")
                    .onTapGesture { toggleExpanded(expansionID) }
            } else {
                Image(systemName: "chevron.right")
                    .font(chrome.font(navigatorSize.headerFontSize, weight: .semibold))
                    .frame(width: chrome.scaled(12), alignment: .center)
                    .hidden()
            }
            switch row.kind {
            case .target(let target):
                TargetRow(title: target.title, count: target.count, size: navigatorSize, controller: controller)
                    .tag(NavigatorRowID.target(target.id))
            case .file(let file):
                FileRow(title: file.title, url: file.url, size: navigatorSize)
                    .tag(NavigatorRowID.file(file.id))
                    .onTapGesture {
                        selection = .file(file.id)
                        controller.openDocument(at: file.url)
                    }
            case .issue(let issue, let fileURL):
                IssueRow(
                    diagnostic: issue.diagnostic,
                    size: navigatorSize,
                    id: .issue(issue.id),
                    selection: $selection,
                    open: { open(issue.diagnostic, fileURL: fileURL) }
                )
            case .note(let note, let parent):
                IssueRow(
                    diagnostic: note,
                    size: navigatorSize,
                    id: .issue(note.id),
                    selection: $selection,
                    open: { open(note, fallback: parent) }
                )
            }
        }
        .padding(.leading, CGFloat(row.level) * 14)
        .listRowInsets(EdgeInsets(
            top: 2,
            leading: 6,
            bottom: isLast ? NavigatorFilterBar.reserveHeight(chrome: chrome) + 2 : 2,
            trailing: 6
        ))
    }

    private func rowAlignment(for row: FlatRow) -> VerticalAlignment {
        switch row.kind {
        case .target, .file:
            return .center
        case .issue, .note:
            return .firstTextBaseline
        }
    }

    private func isExpanded(_ id: String) -> Bool {
        if id.hasPrefix("issue:") {
            return expandedIssues.contains(id)
        }
        return collapsed.contains(id) == false
    }

    private func toggleExpanded(_ id: String) {
        if id.hasPrefix("issue:") {
            if expandedIssues.contains(id) {
                expandedIssues.remove(id)
            } else {
                expandedIssues.insert(id)
            }
            return
        }
        if collapsed.contains(id) {
            collapsed.remove(id)
        } else {
            collapsed.insert(id)
        }
    }

    private func open(_ diagnostic: Diagnostic, fallback: Diagnostic? = nil, fileURL: URL? = nil) {
        guard let url = diagnostic.fileURL ?? fallback?.fileURL ?? fileURL else {
            controller.status = "No file for this issue"
            return
        }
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
    let controller: WorkspaceController

    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    var body: some View {
        HStack(spacing: 4) {
            SchemeIcon(
                scheme: controller.selectedScheme,
                kinds: controller.schemeKinds,
                appIcon: controller.selectedScheme.flatMap { controller.schemeAppIcons[$0] },
                size: chrome.scaled(size.iconSize)
            )

            Text(title)
                .font(chrome.font(size.fontSize))
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 4)

            Text(count == 1 ? "1 issue" : "\(count) issues")
                .font(chrome.font(size.headerFontSize, weight: .semibold))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .layoutPriority(1)
        }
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

    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    var body: some View {
        HStack(spacing: 4) {
            FileIconView(spec: FileIcon.spec(for: url, isDirectory: false), size: size.fontSize * chrome.scale)
                .frame(width: chrome.scaled(size.iconSize), height: chrome.scaled(size.iconSize))

            Text(title)
                .font(chrome.font(size.fontSize))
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

    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }
    let id: NavigatorRowID
    let selection: Binding<NavigatorRowID?>
    let open: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: symbolName)
                .font(chrome.font(size.fontSize))
                .foregroundStyle(tint)
                .frame(width: chrome.scaled(size.iconSize), alignment: .center)

            WrappedIssueText(
                text: displayMessage,
                isNote: diagnostic.severity == .note,
                fontSize: size.fontSize * chrome.scale,
                maxLines: diagnostic.severity == .note ? 1 : 3
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .tag(id)
        .onTapGesture {
            selection.wrappedValue = id
            open()
        }
        .help(diagnostic.message)
        .accessibilityLabel("\(severityWord): \(diagnostic.message)")
        .accessibilityIdentifier("issues.row")
    }

    private var displayMessage: String {
        let message: String
        if let first = diagnostic.message.first, first.isLowercase,
           diagnostic.message.dropFirst().first != ":" {
            message = String(first).uppercased() + diagnostic.message.dropFirst()
        } else {
            message = diagnostic.message
        }
        return message
    }

    private var symbolName: String {
        switch diagnostic.severity {
        case .error: "xmark.octagon.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .note: "info.circle.fill"
        }
    }

    private var severityWord: String {
        switch diagnostic.severity {
        case .error: "Error"
        case .warning: "Warning"
        case .note: "Note"
        }
    }

    private var tint: Color {
        switch diagnostic.severity {
        case .error: .red
        case .warning: .yellow
        case .note: .secondary
        }
    }

}

private struct WrappedIssueText: NSViewRepresentable {
    let text: String
    let isNote: Bool
    let fontSize: CGFloat
    var maxLines: Int = 3

    func makeNSView(context: Context) -> NSTextField {
        let field = IssueTextField(wrappingLabelWithString: text)
        field.fontSize = fontSize
        field.sourceText = text
        field.font = .systemFont(ofSize: fontSize)
        field.textColor = isNote ? .secondaryLabelColor : .labelColor
        field.lineBreakMode = .byWordWrapping
        field.maximumNumberOfLines = 0
        field.maxLines = maxLines
        field.drawsBackground = false
        field.isBezeled = false
        field.isSelectable = false
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        field.textColor = isNote ? .secondaryLabelColor : .labelColor
        field.font = .systemFont(ofSize: fontSize)
        if let issueField = field as? IssueTextField {
            issueField.fontSize = fontSize
            issueField.maxLines = maxLines
            issueField.sourceText = text
            issueField.refresh()
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextField, context: Context) -> CGSize? {
        let width = proposal.width ?? 80
        let lines = Self.wrapped(text, width: width - 12, fontSize: fontSize, maxLines: maxLines)
        let font = NSFont.systemFont(ofSize: fontSize)
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        return CGSize(width: width, height: CGFloat(max(1, lines.count)) * lineHeight)
    }

    static func wrapped(_ text: String, width: CGFloat, fontSize: CGFloat, maxLines: Int = 0) -> [String] {
        let font = NSFont.systemFont(ofSize: fontSize)
        func textWidth(_ value: String) -> CGFloat {
            (value as NSString).size(withAttributes: [.font: font]).width
        }
        func chunks(of word: String) -> [String] {
            var result: [String] = []
            var currentChunk = ""
            for character in word {
                let chunkCharacter = String(character)
                if currentChunk.isEmpty {
                    currentChunk = chunkCharacter
                } else if width <= 0 || textWidth(currentChunk + chunkCharacter) > width {
                    result.append(currentChunk)
                    currentChunk = chunkCharacter
                } else {
                    currentChunk += chunkCharacter
                }
            }
            if currentChunk.isEmpty == false {
                result.append(currentChunk)
            }
            return result
        }
        var lines: [String] = []
        var current = ""
        for word in text.split(separator: " ", omittingEmptySubsequences: true).map(String.init) {
            let candidate = current.isEmpty ? word : current + " " + word
            if textWidth(candidate) <= width {
                current = candidate
                continue
            }
            if current.isEmpty == false {
                lines.append(current)
            }
            if textWidth(word) <= width {
                current = word
            } else {
                let wordChunks = chunks(of: word)
                lines.append(contentsOf: wordChunks.dropLast())
                current = wordChunks.last ?? ""
            }
        }
        if current.isEmpty == false {
            lines.append(current)
        }
        guard maxLines > 0, lines.count > maxLines else { return lines }
        var truncated = Array(lines.prefix(maxLines))
        var lastLine = truncated[truncated.count - 1].trimmingCharacters(in: .whitespaces)
        while lastLine.isEmpty == false, textWidth(lastLine + "…") > width {
            lastLine.removeLast()
        }
        truncated[truncated.count - 1] = lastLine + "…"
        return truncated
    }

}

private final class IssueTextField: NSTextField {
    var fontSize: CGFloat = 12
    var maxLines: Int = 3

    var sourceText: String = "" {
        didSet { refresh() }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        return nil
    }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        refresh()
    }

    func refresh() {
        let width = bounds.width
        guard width > 0, stringValue != sourceText || bounds.width > 0 else { return }
        let wrapped = WrappedIssueText.wrapped(sourceText, width: width - 12, fontSize: fontSize, maxLines: maxLines).joined(separator: "\n")
        if stringValue != wrapped {
            stringValue = wrapped
        }
    }
}
