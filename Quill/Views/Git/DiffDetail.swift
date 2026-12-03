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

    private let service = GitService()

    var body: some View {
        VStack(spacing: 0) {
            headerBar
                .layoutMetric("diff.header")
            Divider()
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
            CountsLabel(added: totals.added, removed: totals.removed)
            Spacer(minLength: 8)
            Picker("Diff layout", selection: $style) {
                ForEach(DiffStyle.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 132)
            .controlSize(.small)
        }
        .padding(.horizontal, 8)
        .frame(height: 36)
        .background(.bar, ignoresSafeAreaEdges: [])
    }

    @ViewBuilder
    private var title: some View {
        switch selection {
        case let .workingTree(path):
            Text(path)
                .font(.system(size: 12, weight: .medium))
                .help(path)
        case let .commit(commit):
            Text(commit.shortHash)
                .font(.system(size: 12, weight: .medium, design: .monospaced))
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
            ContentUnavailableView("No Differences", systemImage: "equal")
        } else {
            diffScroll
        }
    }

    private var diffScroll: some View {
        GeometryReader { geometry in
            let width = max(measuredWidth, geometry.size.width)
            ScrollView([.vertical, .horizontal]) {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    if isCommit {
                        ForEach(diffs) { diff in
                            Section {
                                if isExpanded(diff) {
                                    fileBody(diff, width: width)
                                }
                            } header: {
                                FileHeader(diff: diff, width: width, isExpanded: isExpanded(diff)) {
                                    toggle(diff)
                                }
                            }
                        }
                    } else {
                        ForEach(diffs) { diff in
                            fileBody(diff, width: width)
                        }
                    }
                }
                .frame(width: width, alignment: .leading)
                .textSelection(.enabled)
            }
        }
    }

    private var measuredWidth: CGFloat {
        let longest = diffs
            .flatMap(\.hunks)
            .flatMap(\.lines)
            .reduce(0) { max($0, $1.text.count) }
        let text = CGFloat(longest) * DiffMetrics.advance + 24
        let header = diffs.reduce(0) { max($0, $1.newPath?.count ?? $1.oldPath?.count ?? 0) }
        let headerWidth = CGFloat(header) * DiffMetrics.advance + 120
        switch style {
        case .unified:
            return max(headerWidth, DiffMetrics.gutter * 2 + 8 + DiffMetrics.sign + text)
        case .split:
            let side = DiffMetrics.gutter + 6 + DiffMetrics.sign + text
            return max(headerWidth, side * 2 + 1)
        }
    }

    @ViewBuilder
    private func fileBody(_ diff: FileDiff, width: CGFloat) -> some View {
        if diff.isBinary {
            MessageRow(text: "Binary file. No preview.", width: width)
        } else if diff.hunks.isEmpty {
            MessageRow(text: "Renamed, no content changes.", width: width)
        } else {
            ForEach(diff.hunks) { hunk in
                HunkHeaderRow(header: hunk.header, width: width)
                switch style {
                case .unified:
                    ForEach(hunk.lines) { line in
                        UnifiedDiffRow(line: line, width: width)
                    }
                case .split:
                    ForEach(splitRows(for: hunk)) { row in
                        SplitDiffRow(row: row, width: width)
                    }
                }
            }
        }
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
    let commit: GitCommit
    let width: CGFloat?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(commit.subject)
                .font(.title3)
                .textSelection(.enabled)
            HStack(spacing: 6) {
                Text(commit.id)
                    .font(.system(size: 11, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                Text("·")
                Text(commit.author)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("·")
                Text(commit.date.formatted(date: .abbreviated, time: .shortened))
                    .lineLimit(1)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .help("\(commit.subject) · \(commit.author)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct CountsLabel: View {
    let added: Int
    let removed: Int

    var body: some View {
        HStack(spacing: 6) {
            if added > 0 {
                Text("+\(added)").foregroundStyle(.green)
            }
            if removed > 0 {
                Text("−\(removed)").foregroundStyle(.red)
            }
        }
        .font(.system(size: 11, design: .monospaced))
        .help("\(added) added, \(removed) removed")
    }
}

private struct FileHeader: View {
    let diff: FileDiff
    let width: CGFloat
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
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                CountsLabel(added: counts.added, removed: counts.removed)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(width: width, height: 28, alignment: .leading)
            .background(.bar)
            .overlay(alignment: .top) { Rectangle().fill(.separator).frame(height: 1) }
            .overlay(alignment: .bottom) { Rectangle().fill(.separator).frame(height: 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(path)
    }
}

private struct MessageRow: View {
    let text: String
    let width: CGFloat

    var body: some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .frame(width: width, alignment: .leading)
            .frame(minHeight: 28)
    }
}

private struct HunkHeaderRow: View {
    let header: String
    let width: CGFloat

    var body: some View {
        Text(header)
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .frame(width: width, height: 20, alignment: .leading)
            .background(Color(nsColor: .quaternaryLabelColor).opacity(0.12))
    }
}

private struct UnifiedDiffRow: View {
    let line: DiffLine
    let width: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            Text(line.oldNumber.map(String.init) ?? "")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: DiffMetrics.gutter - 4, alignment: .trailing)
                .padding(.trailing, 4)
            Text(line.newNumber.map(String.init) ?? "")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: DiffMetrics.gutter - 4, alignment: .trailing)
                .padding(.trailing, 4)
            Text(sign)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(signColor)
                .frame(width: DiffMetrics.sign, alignment: .center)
            Text(line.text.isEmpty ? " " : line.text)
                .font(.system(size: 12, design: .monospaced))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.leading, 4)
                .padding(.trailing, 12)
            Spacer(minLength: 0)
        }
        .frame(width: width, height: DiffMetrics.rowHeight, alignment: .leading)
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
    let width: CGFloat

    var body: some View {
        let side = (width - 1) / 2
        HStack(spacing: 0) {
            SplitCell(line: row.left, side: .old, width: side)
            Rectangle()
                .fill(.separator)
                .frame(width: 1)
            SplitCell(line: row.right, side: .new, width: side)
        }
        .frame(width: width, height: DiffMetrics.rowHeight)
    }
}

private struct SplitCell: View {
    enum Side {
        case old
        case new
    }

    let line: DiffLine?
    let side: Side
    let width: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            Text(number)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: DiffMetrics.gutter - 4, alignment: .trailing)
                .padding(.trailing, 4)
            Text(sign)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(signColor)
                .frame(width: DiffMetrics.sign, alignment: .center)
            Text(text)
                .font(.system(size: 12, design: .monospaced))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.leading, 4)
                .padding(.trailing, 8)
            Spacer(minLength: 0)
        }
        .frame(width: width, height: DiffMetrics.rowHeight, alignment: .leading)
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
