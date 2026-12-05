import AppKit
import Combine
import SwiftUI

enum DiffSelection: Hashable {
    case workingTree(path: String)
    case commit(GitCommit)
}

struct GitChangesPane: View {
    let repo: URL
    @Binding var selection: DiffSelection?

    @State private var changes: [GitFileChange] = []
    @State private var commitMessage = ""
    @State private var errorMessage: String?
    @State private var isLoading = false
    @State private var isCommitting = false
    @State private var hasLoaded = false

    private let service = GitService()
    private let editorHeight: CGFloat = 112
    private let footerHeight: CGFloat = 28

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    PaneSectionTitle(title: "Changes")
                    content
                }
                .frame(height: max(0, proxy.size.height - editorHeight - footerHeight))
                commitEditor
                    .frame(height: editorHeight)
                PaneFooter(label: Text(changes.count == 1 ? "1 change" : "\(changes.count) changes")) {
                    reload()
                }
                .accessibilityIdentifier("git.changes.footer")
            }
        }
        .task(id: repo) {
            await load()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            reload()
        }
    }

    @ViewBuilder
    private var content: some View {
        if let errorMessage {
            LoadFailureView(title: "Couldn't load changes", message: errorMessage) {
                retry()
            }
        } else if isLoading && !hasLoaded {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if changes.isEmpty {
            PaneEmptyState(title: "No Changes", systemImage: "checkmark.circle")
                .accessibilityIdentifier("git.changes.empty")
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(changes) { change in
                        Button {
                            selection = .workingTree(path: change.path)
                        } label: {
                            ChangeRow(change: change)
                        }
                        .buttonStyle(.plain)
                        .contentShape(Rectangle())
                        .accessibilityIdentifier("git.change.\(change.path)")
                    }
                }
                .padding(.horizontal, 8)
            }
            .accessibilityIdentifier("git.changes")
        }
    }

    private var commitEditor: some View {
        VStack(spacing: 8) {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $commitMessage)
                    .font(.system(size: 13))
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .accessibilityLabel("Commit message")
                    .accessibilityIdentifier("git.commit.message")
                if commitMessage.isEmpty {
                    Text("Commit message")
                        .font(.system(size: 13))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 11)
                        .allowsHitTesting(false)
                }
            }
            .frame(height: 54)
            .background(
                Color(nsColor: .textBackgroundColor).opacity(0.6),
                in: RoundedRectangle(cornerRadius: 10)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(.separator, lineWidth: 1)
            }
            .padding(.horizontal, 8)

            HStack {
                Spacer(minLength: 0)
                Button("Commit") {
                    Task { await commit() }
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
                .disabled(commitMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || changes.isEmpty || isCommitting)
                .accessibilityIdentifier("git.commit.button")
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 10)
        }
    }

    private func retry() {
        hasLoaded = false
        reload()
    }

    private func reload() {
        Task { await load() }
    }

    private func load() async {
        if isLoading { return }
        isLoading = true
        do {
            let result = try await service.status(repo: repo).sorted { $0.path < $1.path }
            if Task.isCancelled { return }
            changes = result
            errorMessage = nil
            if case let .workingTree(path) = selection,
               !result.contains(where: { $0.path == path }) {
                selection = nil
            }
        } catch {
            if Task.isCancelled { return }
            errorMessage = gitErrorFirstLine(error)
        }
        hasLoaded = true
        isLoading = false
    }

    private func commit() async {
        let message = commitMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty, !changes.isEmpty else { return }
        isCommitting = true
        do {
            try await service.commit(repo: repo, message: message)
            if Task.isCancelled { return }
            commitMessage = ""
            errorMessage = nil
            selection = nil
            await load()
        } catch {
            if Task.isCancelled { return }
            errorMessage = gitErrorFirstLine(error)
        }
        isCommitting = false
    }
}

private struct PaneSectionTitle: View {
    @AppStorage(NavigatorSize.storageKey) private var sidebarFontSize: Double = NavigatorSize.defaultSize

    private var navigatorSize: NavigatorSize {
        NavigatorSize(fontSize: NavigatorSize.clamp(sidebarFontSize))
    }

    let title: String

    var body: some View {
        Text(title)
            .font(.system(size: navigatorSize.headerFontSize, weight: .semibold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.top, 4)
            .padding(.bottom, 6)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct ChangeRow: View {
    @AppStorage(NavigatorSize.storageKey) private var sidebarFontSize: Double = NavigatorSize.defaultSize

    private var navigatorSize: NavigatorSize {
        NavigatorSize(fontSize: NavigatorSize.clamp(sidebarFontSize))
    }

    let change: GitFileChange

    var body: some View {
        HStack(spacing: 8) {
            Text(letter)
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(color)
                .frame(width: 18, height: 18)
                .background(color.opacity(0.18), in: RoundedRectangle(cornerRadius: 4))

            Text(name)
                .font(.system(size: navigatorSize.fontSize))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(change.path)

            Spacer(minLength: 0)
        }
        .frame(height: navigatorSize.rowHeight + 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(letter) \(name)")
    }

    private var letter: String {
        switch change.status {
        case .modified: "M"
        case .added: "A"
        case .deleted: "D"
        case .renamed: "R"
        case .untracked: "?"
        case .conflicted: "!"
        }
    }

    private var color: Color {
        switch change.status {
        case .modified: .orange
        case .added: .green
        case .deleted: .red
        case .renamed: .blue
        case .untracked: .secondary
        case .conflicted: .red
        }
    }

    private var name: String {
        (change.path as NSString).lastPathComponent
    }
}

struct GitHistoryPane: View {
    let repo: URL
    @Binding var selection: DiffSelection?

    @State private var commits: [GitCommit] = []
    @State private var query = ""
    @State private var errorMessage: String?
    @State private var isLoading = false
    @State private var hasLoaded = false

    private let service = GitService()
    private let filterHeight: CGFloat = 28
    private let titleHeight: CGFloat = 26
    private let footerHeight: CGFloat = 28

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                TextField("Filter", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .frame(height: filterHeight)
                VStack(spacing: 0) {
                    PaneSectionTitle(title: "History")
                        .frame(height: titleHeight)
                    content
                }
                .frame(height: max(0, proxy.size.height - filterHeight - titleHeight - footerHeight))
                PaneFooter(label: Text(commits.count == 1 ? "1 commit" : "\(commits.count) commits")) {
                    reload()
                }
                .accessibilityIdentifier("git.history.footer")
            }
        }
        .task(id: repo) {
            await load()
        }
    }

    @ViewBuilder
    private var content: some View {
        if let errorMessage {
            LoadFailureView(title: "Couldn't load commits", message: errorMessage) {
                retry()
            }
        } else if isLoading && !hasLoaded {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if commits.isEmpty {
            PaneEmptyState(title: "No Commits", systemImage: "clock")
                .accessibilityIdentifier("git.history.empty")
        } else if filtered.isEmpty {
            PaneEmptyState(title: "No Matches", systemImage: "magnifyingglass")
                .accessibilityIdentifier("git.history.noMatches")
        } else {
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(filtered) { commit in
                        Button {
                            selection = .commit(commit)
                        } label: {
                            CommitRow(
                                commit: commit,
                                isSelected: isSelected(commit)
                            )
                        }
                        .buttonStyle(.plain)
                        .contentShape(Rectangle())
                        .accessibilityIdentifier("git.commit.\(commit.id)")
                    }
                }
                .padding(.horizontal, 8)
            }
            .accessibilityIdentifier("git.history")
            .accessibilityLabel(
                filtered
                    .map { "\($0.subject) \($0.shortHash) \($0.author)" }
                    .joined(separator: ", ")
            )
        }
    }

    private var filtered: [GitCommit] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return commits }
        return commits.filter { commit in
            commit.subject.localizedCaseInsensitiveContains(trimmed)
                || commit.author.localizedCaseInsensitiveContains(trimmed)
                || commit.id.lowercased().hasPrefix(trimmed.lowercased())
        }
    }

    private func isSelected(_ commit: GitCommit) -> Bool {
        if case let .commit(selected) = selection { return selected.id == commit.id }
        return false
    }

    private func retry() {
        hasLoaded = false
        reload()
    }

    private func reload() {
        Task { await load() }
    }

    private func load() async {
        if isLoading { return }
        isLoading = true
        do {
            let result = try await service.log(repo: repo, limit: 300)
            if Task.isCancelled { return }
            commits = result
            errorMessage = nil
        } catch {
            if Task.isCancelled { return }
            errorMessage = gitErrorFirstLine(error)
        }
        hasLoaded = true
        isLoading = false
    }
}

private struct CommitRow: View {
    @AppStorage(NavigatorSize.storageKey) private var sidebarFontSize: Double = NavigatorSize.defaultSize

    private var navigatorSize: NavigatorSize {
        NavigatorSize(fontSize: NavigatorSize.clamp(sidebarFontSize))
    }

    let commit: GitCommit
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 0) {
            if isSelected {
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: 3, height: 34)
                    .padding(.leading, 2)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(commit.subject)
                    .font(.system(size: navigatorSize.fontSize))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                Text(commit.date, format: .relative(presentation: .named))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                Text("\(commit.shortHash) · \(commit.author)")
                    .font(.caption)
                    .opacity(0)
                    .frame(height: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(isSelected ? Color.accentColor.opacity(0.16) : Color.clear)
        )
        .contentShape(Rectangle())
        .help("\(commit.subject) · \(commit.author) · \(commit.date.formatted(date: .abbreviated, time: .standard))")
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(commit.subject), \(commit.date, format: .relative(presentation: .named)), \(commit.shortHash), \(commit.author)")
    }
}

struct PaneFooter: View {
    let label: Text
    let refresh: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            label
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button(action: refresh) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.borderless)
            .contentShape(Rectangle())
            .help("Refresh")
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
    }
}

struct LoadFailureView: View {
    let title: String
    let message: String
    let retry: () -> Void

    var body: some View {
        PaneEmptyState(
            title: title,
            systemImage: "exclamationmark.triangle",
            message: message
        ) {
            Button("Try Again", action: retry)
        }
    }
}

func gitErrorFirstLine(_ error: Error) -> String {
    let text = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    return text.split(separator: "\n").first.map(String.init) ?? text
}
