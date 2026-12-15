import AppKit
import SwiftUI

enum DiffStyle: String, CaseIterable, Identifiable {
    case unified
    case split

    var id: String { rawValue }

    var title: String {
        switch self {
        case .unified: "Unified"
        case .split: "Split"
        }
    }
}

enum DiffMetrics {
    static let advance: CGFloat = {
        let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        return ("x" as NSString).size(withAttributes: [.font: font]).width
    }()
    static let gutter: CGFloat = 44
    static let sign: CGFloat = 14
    static let rowHeight: CGFloat = 18
}

struct DiffDetailView: View {
    let repo: URL
    let selection: DiffSelection

    @AppStorage("diffStyle") private var style: DiffStyle = .unified
    @State private var diffs: [FileDiff] = []
    @State private var errorMessage: String?
    @State private var isLoading = false
    @State private var expanded: [String: Bool] = [:]

    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    private let service = GitService()

    var body: some View {
        VStack(spacing: 0) {
            headerBar
                .layoutMetric("diff.header")
            if case let .commit(commit) = selection {
                CommitHeader(commit: commit, width: nil)
                    .layoutMetric("diff.commitHeader")
                Divider()
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .layoutMetric("diff.content")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .task(id: selection) {
            await load()
        }
    }

    private var isCommit: Bool {
        if case .commit = selection { return true }
        return false
    }

    private var totals: (added: Int, removed: Int) {
        diffs.reduce(into: (0, 0)) { result, diff in
            let counts = Self.counts(diff)
            result.0 += counts.added
            result.1 += counts.removed
        }
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            title
                .lineLimit(1)
                .truncationMode(.middle)
                .accessibilityIdentifier("git.diff.title")
            CountsLabel(added: totals.added, removed: totals.removed)
            Spacer(minLength: 8)
            Picker("Diff layout", selection: $style) {
                ForEach(DiffStyle.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(minWidth: chrome.scaled(132))
            .controlSize(.small)
        }
        .padding(.horizontal, 8)
        .frame(height: chrome.height(28))
    }

    @ViewBuilder
    private var title: some View {
        switch selection {
        case let .workingTree(path):
            Text(path)
                .font(chrome.font(12, weight: .medium))
                .help(path)
        case let .commit(commit):
            Text(commit.shortHash)
                .font(chrome.font(12, weight: .medium, design: .monospaced))
                .help(commit.subject)
        }
    }

    @ViewBuilder
    private var content: some View {
        if isLoading && diffs.isEmpty {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let errorMessage {
            LoadFailureView(title: "Couldn't load the diff", message: errorMessage) {
                Task { await load() }
            }
        } else if diffs.isEmpty {
            PaneEmptyState(title: "No Differences", systemImage: "equal")
                .accessibilityIdentifier("git.diff.empty")
        } else {
            diffScroll
                .opacity(isLoading && !diffs.isEmpty ? 0.5 : 1)
                .overlay {
                    if isLoading && !diffs.isEmpty {
                        ProgressView()
                            .controlSize(.small)
                            .allowsHitTesting(false)
                    }
                }
        }
    }

    private var diffScroll: some View {
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(rows) { row in
                    DiffRowView(row: row) { toggle($0) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
        }
        .scrollEdgeEffectStyle(.automatic, for: .top)
    }

    private var rows: [DiffRow] {
        var result: [DiffRow] = []
        for diff in diffs {
            if isCommit {
                result.append(.header(diff: diff, isExpanded: isExpanded(diff)))
            }
            guard !isCommit || isExpanded(diff) else { continue }
            if diff.isBinary {
                result.append(.message(id: "\(diff.id)#binary", text: "Binary file. No preview."))
                continue
            }
            if diff.hunks.isEmpty {
                result.append(.message(id: "\(diff.id)#renamed", text: "Renamed, no content changes."))
                continue
            }
            for hunk in diff.hunks {
                result.append(.hunk(id: hunk.id, header: hunk.header))
                switch style {
                case .unified:
                    for line in hunk.lines {
                        result.append(.unified(id: "\(diff.id)#\(line.id)#u", line: line))
                    }
                case .split:
                    for row in splitRows(for: hunk) {
                        result.append(.split(id: "\(diff.id)#\(row.id)#s", row: row))
                    }
                }
            }
        }
        return result
    }

    private func isExpanded(_ diff: FileDiff) -> Bool {
        expanded[diff.id] ?? (Self.lineCount(diff) <= 1000)
    }

    private func toggle(_ diff: FileDiff) {
        expanded[diff.id] = !isExpanded(diff)
    }

    private func splitRows(for hunk: DiffHunk) -> [SplitRow] {
        var rows: [SplitRow] = []
        var index = 0
        var offset = 0
        let lines = hunk.lines

        while index < lines.count {
            let line = lines[index]
            if line.kind == .context {
                rows.append(SplitRow(id: hunk.id * 100_000 + offset, left: line, right: line))
                offset += 1
                index += 1
                continue
            }

            if line.kind == .deletion {
                var deletions: [DiffLine] = []
                while index < lines.count, lines[index].kind == .deletion {
                    deletions.append(lines[index])
                    index += 1
                }
                var additions: [DiffLine] = []
                while index < lines.count, lines[index].kind == .addition {
                    additions.append(lines[index])
                    index += 1
                }
                let count = max(deletions.count, additions.count)
                for position in 0..<count {
                    rows.append(
                        SplitRow(
                            id: hunk.id * 100_000 + offset,
                            left: position < deletions.count ? deletions[position] : nil,
                            right: position < additions.count ? additions[position] : nil
                        )
                    )
                    offset += 1
                }
                continue
            }

            var additions: [DiffLine] = []
            while index < lines.count, lines[index].kind == .addition {
                additions.append(lines[index])
                index += 1
            }
            for addition in additions {
                rows.append(SplitRow(id: hunk.id * 100_000 + offset, left: nil, right: addition))
                offset += 1
            }
        }

        return rows
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        do {
            let result: [FileDiff]
            switch selection {
            case let .workingTree(path):
                result = try await service.workingTreeDiff(repo: repo, path: path)
            case let .commit(commit):
                result = try await service.commitDiff(repo: repo, commit: commit.id)
            }
            if Task.isCancelled { return }
            diffs = result
            expanded = [:]
        } catch {
            if Task.isCancelled { return }
            diffs = []
            errorMessage = gitErrorFirstLine(error)
        }
        isLoading = false
    }

    static func lineCount(_ diff: FileDiff) -> Int {
        diff.hunks.reduce(0) { $0 + $1.lines.count }
    }

    static func counts(_ diff: FileDiff) -> (added: Int, removed: Int) {
        var added = 0
        var removed = 0
        for hunk in diff.hunks {
            for line in hunk.lines {
                switch line.kind {
                case .addition: added += 1
                case .deletion: removed += 1
                case .context: break
                }
            }
        }
        return (added, removed)
    }
}

private struct CommitHeader: View {
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }
    let commit: GitCommit
    let width: CGFloat?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(commit.subject)
                .font(.title3)
                .textSelection(.enabled)
                .accessibilityIdentifier("git.diff.commitSubject")
            HStack(spacing: 6) {
                Text(commit.id)
                    .font(chrome.font(11, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("git.diff.commitHash")
                Text("·")
                Text(commit.author)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .accessibilityIdentifier("git.diff.author")
                Text("·")
                Text(commit.date.formatted(date: .abbreviated, time: .shortened))
                    .lineLimit(1)
                    .accessibilityIdentifier("git.diff.date")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .help("\(commit.subject) · \(commit.author)")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct CountsLabel: View {
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }
    let added: Int
    let removed: Int

    var body: some View {
        HStack(spacing: 6) {
            if added > 0 {
                Text("+\(added)")
                    .foregroundStyle(.green)
                    .accessibilityIdentifier("git.diff.added")
            }
            if removed > 0 {
                Text("−\(removed)")
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("git.diff.removed")
            }
        }
        .font(chrome.font(11, design: .monospaced))
        .help("\(added) added, \(removed) removed")
    }
}

private enum DiffRow: Identifiable {
    case header(diff: FileDiff, isExpanded: Bool)
    case message(id: String, text: String)
    case hunk(id: Int, header: String)
    case unified(id: String, line: DiffLine)
    case split(id: String, row: SplitRow)

    var id: String {
        switch self {
        case let .header(diff, _): "\(diff.id)#header"
        case let .message(id, _): id
        case let .hunk(id, _): "hunk#\(id)"
        case let .unified(id, _): id
        case let .split(id, _): id
        }
    }
}

private struct DiffRowView: View {
    let row: DiffRow
    let onToggle: (FileDiff) -> Void

    var body: some View {
        switch row {
        case let .header(diff, isExpanded):
            FileHeader(diff: diff, isExpanded: isExpanded) { onToggle(diff) }
        case let .message(id, text):
            MessageRow(text: text)
                .accessibilityIdentifier("git.diff.message.\(id)")
        case let .hunk(id, header):
            HunkHeaderRow(header: header)
                .accessibilityIdentifier("git.diff.hunk.\(id)")
        case let .unified(_, line):
            UnifiedDiffRow(line: line)
        case let .split(_, splitRow):
            SplitDiffRow(row: splitRow)
        }
    }
}

private struct FileHeader: View {
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }
    let diff: FileDiff
    let isExpanded: Bool
    let toggle: () -> Void

    private var path: String {
        if let old = diff.oldPath, let new = diff.newPath, old != new {
            return "\(old) → \(new)"
        }
        return diff.newPath ?? diff.oldPath ?? ""
    }

    var body: some View {
        let counts = DiffDetailView.counts(diff)
        Button(action: toggle) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .foregroundStyle(.secondary)
                    .frame(width: 10)
                Text(path)
                    .font(chrome.font(11, weight: .medium, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                CountsLabel(added: counts.added, removed: counts.removed)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: chrome.height(26), alignment: .leading)
            .background(.quaternary.opacity(0.3))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
        .help(path)
        .accessibilityIdentifier("git.diff.file.\(diff.id)")
    }
}

private struct MessageRow: View {
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }
    let text: String

    var body: some View {
        Text(text)
            .font(chrome.font(12))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: chrome.height(28))
    }
}

private struct HunkHeaderRow: View {
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }
    let header: String

    var body: some View {
        Text(header)
            .font(chrome.font(11, design: .monospaced))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: chrome.height(20), alignment: .leading)
            .background(Color(nsColor: .quaternaryLabelColor).opacity(0.12))
    }
}

private struct DiffLineMarker: View {
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }
    let number: String
    let sign: String
    let signColor: Color
    let identifier: String

    var body: some View {
        HStack(spacing: 0) {
            Text(number)
                .font(chrome.font(11, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: chrome.scaled(DiffMetrics.gutter - 4), alignment: .trailing)
                .padding(.trailing, 4)
                .accessibilityIdentifier(identifier)
            Text(sign)
                .font(chrome.font(12, design: .monospaced))
                .foregroundStyle(signColor)
                .frame(width: chrome.scaled(DiffMetrics.sign), alignment: .center)
        }
        .frame(height: chrome.height(DiffMetrics.rowHeight), alignment: .top)
    }
}

private struct DiffTextColumn: View {
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }
    let text: String

    var body: some View {
        Text(text)
            .font(chrome.font(12, design: .monospaced))
            .lineLimit(nil)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, 4)
            .padding(.trailing, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: chrome.height(DiffMetrics.rowHeight), alignment: .top)
    }
}

private struct UnifiedDiffRow: View {
    let line: DiffLine

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            DiffLineMarker(
                number: line.oldNumber.map(String.init) ?? "",
                sign: "",
                signColor: .clear,
                identifier: "git.diff.oldNumber.\(line.id)"
            )
            DiffLineMarker(
                number: line.newNumber.map(String.init) ?? "",
                sign: sign,
                signColor: signColor,
                identifier: "git.diff.newNumber.\(line.id)"
            )
            DiffTextColumn(text: line.text.isEmpty ? " " : line.text)
                .accessibilityIdentifier("git.diff.line.\(line.id)")
        }
        .background(background)
    }

    private var sign: String {
        switch line.kind {
        case .addition: "+"
        case .deletion: "−"
        case .context: " "
        }
    }

    private var signColor: Color {
        switch line.kind {
        case .addition: Color.green
        case .deletion: Color.red
        case .context: Color.clear
        }
    }

    private var background: Color {
        switch line.kind {
        case .addition: Color.green.opacity(0.15)
        case .deletion: Color.red.opacity(0.15)
        case .context: Color.clear
        }
    }
}

private struct SplitRow: Identifiable {
    let id: Int
    let left: DiffLine?
    let right: DiffLine?
}

private struct SplitDiffRow: View {
    let row: SplitRow

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            SplitCell(line: row.left, side: .old)
            Rectangle()
                .fill(.separator)
                .frame(width: 1)
            SplitCell(line: row.right, side: .new)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SplitCell: View {
    enum Side {
        case old
        case new
    }

    let line: DiffLine?
    let side: Side

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            DiffLineMarker(number: number, sign: sign, signColor: signColor, identifier: "git.diff.splitNumber")
            DiffTextColumn(text: text)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(background)
        .clipped()
    }

    private var number: String {
        guard let line else { return "" }
        let value = side == .old ? line.oldNumber : line.newNumber
        return value.map(String.init) ?? ""
    }

    private var sign: String {
        guard let line else { return "" }
        return switch line.kind {
        case .addition: "+"
        case .deletion: "−"
        case .context: " "
        }
    }

    private var signColor: Color {
        guard let line else { return Color.clear }
        return switch line.kind {
        case .addition: Color.green
        case .deletion: Color.red
        case .context: Color.clear
        }
    }

    private var text: String {
        guard let line else { return "" }
        return line.text.isEmpty ? " " : line.text
    }

    private var background: Color {
        guard let line else { return Color.secondary.opacity(0.06) }
        return switch line.kind {
        case .addition: Color.green.opacity(0.15)
        case .deletion: Color.red.opacity(0.15)
        case .context: Color.clear
        }
    }
}
