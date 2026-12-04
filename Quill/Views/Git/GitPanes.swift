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
    @State private var errorMessage: String?
    @State private var isLoading = false
    @State private var hasLoaded = false

    private let service = GitService()

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                content
                    .frame(height: max(0, proxy.size.height - 28))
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
            List(selection: listSelection) {
                ForEach(changes) { change in
                    ChangeRow(change: change)
                        .tag(change.path)
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .environment(\.sidebarRowSize, .small)
            .accessibilityIdentifier("git.changes")
        }
    }

    private var listSelection: Binding<String?> {
        Binding(
            get: {
                if case let .workingTree(path) = selection { return path }
                return nil
            },
            set: { path in
                guard let path else { return }
                selection = .workingTree(path: path)
            }
        )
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
}

private struct ChangeRow: View {
    let change: GitFileChange

    var body: some View {
        HStack(spacing: 6) {
            Text(letter)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(color)
                .frame(width: 16, alignment: .leading)

            Text(name)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(change.path)

            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(change.path)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("git.change.\(change.path)")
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

    private var detail: String {
        if change.status == .renamed, let oldPath = change.oldPath {
            return "\(oldPath) → \(change.path)"
        }
        let directory = (change.path as NSString).deletingLastPathComponent
        return directory == "." ? "" : directory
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

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                TextField("Filter", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .frame(height: 28)
                content
                    .frame(height: max(0, proxy.size.height - 56))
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
            List(selection: listSelection) {
                ForEach(filtered) { commit in
                    CommitRow(commit: commit)
                        .tag(commit.id)
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .accessibilityIdentifier("git.history")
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

    private var listSelection: Binding<String?> {
        Binding(
            get: {
                if case let .commit(commit) = selection { return commit.id }
                return nil
            },
            set: { id in
                guard let id, let commit = commits.first(where: { $0.id == id }) else { return }
                selection = .commit(commit)
            }
        )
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
    let commit: GitCommit

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(commit.subject)
                .lineLimit(2)
            HStack(spacing: 4) {
                Text(commit.shortHash)
                    .font(.system(size: 11, design: .monospaced))
                Text("·")
                Text(commit.author)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(commit.subject)
                Text("·")
                Text(commit.date, format: .relative(presentation: .named))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        .help("\(commit.subject) · \(commit.author) · \(commit.date.formatted(date: .abbreviated, time: .standard))")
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
