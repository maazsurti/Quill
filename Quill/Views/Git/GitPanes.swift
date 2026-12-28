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
    @State private var commitError: String?
    @State private var isLoading = false
    @State private var isReloadingExplicit = false
    @State private var isCommitting = false
    @State private var hasLoaded = false
    @State private var hoveredChangePath: String?
    @State private var query = ""
    @State private var recentFilters: [String] = []
    @AppStorage(NavigatorSize.storageKey) private var sidebarFontSize: Double = NavigatorSize.defaultSize

    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }
    private let service = GitService()

    var body: some View {
        VStack(spacing: 0) {
            if showsCommitEditor {
                commitEditor
            }
            PaneSectionTitle(
                title: "Changes",
                count: filteredChanges.count,
                totalCount: filteredChanges.count == changes.count ? nil : changes.count
            )
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .bottom) {
                    NavigatorFilterBar(text: $query, recents: $recentFilters)
                }
            PaneFooter(label: nil, isReloading: isReloading) {
                reload()
            }
            .padding(.bottom, 8)
            .accessibilityIdentifier("git.changes.footer")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .task(id: repo) {
            await load()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            reload(silent: true)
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
            PaneEmptyState(
                title: "No Changes",
                systemImage: "checkmark.circle",
                message: "Edit a file to see it here"
            )
            .accessibilityIdentifier("git.changes.empty")
        } else if filteredChanges.isEmpty {
            PaneEmptyState(title: "No Matches", systemImage: "magnifyingglass")
                .accessibilityIdentifier("git.changes.noMatches")
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(filteredChanges) { change in
                        Button {
                            selection = .workingTree(path: change.path)
                        } label: {
                            ChangeRow(
                                change: change,
                                isSelected: selection == .workingTree(path: change.path),
                                isHovered: hoveredChangePath == change.path,
                                onHoverChange: { hovered in
                                    hoveredChangePath = hovered
                                        ? change.path
                                        : (hoveredChangePath == change.path ? nil : hoveredChangePath)
                                }
                            )
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain)
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                        .accessibilityIdentifier("git.change.\(change.path)")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, NavigatorFilterBar.reserveHeight(chrome: chrome))
            }
            .frame(maxWidth: .infinity)
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, _ in
                hoveredChangePath = nil
            }
            .accessibilityIdentifier("git.changes")
        }
    }

    private var showsCommitEditor: Bool {
        !changes.isEmpty || commitError != nil
    }

    private var filteredChanges: [GitFileChange] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return changes }
        return changes.filter { $0.path.localizedCaseInsensitiveContains(trimmed) }
    }

    private var isReloading: Bool {
        isReloadingExplicit && hasLoaded
    }

    private var commitEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topLeading) {
                CommitMessageEditor(text: $commitMessage)
                    .accessibilityLabel("Commit message")
                    .accessibilityIdentifier("git.commit.message")
                if commitMessage.isEmpty {
                    Text("Commit message")
                        .font(chrome.font(CGFloat(NavigatorSize.clamp(sidebarFontSize))))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 10)
                        .allowsHitTesting(false)
                }
            }
            .frame(height: chrome.height(80))
            .background(
                Color(nsColor: .textBackgroundColor).opacity(0.6),
                in: RoundedRectangle(cornerRadius: 8)
            )
            .padding(.horizontal, 8)

            if let commitError {
                Text(commitError)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .accessibilityIdentifier("git.commit.error")
            }

            HStack {
                Spacer(minLength: 0)
                if canCommit {
                    commitButton
                        .buttonStyle(.glassProminent)
                        .tint(Color.blue)
                        .foregroundStyle(.white)
                } else {
                    commitButton
                        .buttonStyle(.bordered)
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 10)
        }
    }

    private var canCommit: Bool {
        !commitMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !changes.isEmpty
            && !isCommitting
    }

    private var commitButton: some View {
        Button {
            Task { await commit() }
        } label: {
            HStack(spacing: 6) {
                if isCommitting {
                    ProgressView()
                        .controlSize(.small)
                }
                Text(isCommitting ? "Committing…" : "Commit")
            }
            .frame(minWidth: chrome.scaled(100))
        }
        .buttonBorderShape(.capsule)
        .controlSize(.regular)
        .keyboardShortcut(.return, modifiers: .command)
        .disabled(!canCommit)
        .accessibilityValue(canCommit ? "Ready" : "Disabled")
        .accessibilityIdentifier("git.commit.button")
    }

    private func retry() {
        hasLoaded = false
        reload()
    }

    private func reload(silent: Bool = false) {
        Task { await load(silent: silent) }
    }

    private func load(silent: Bool = false) async {
        if isLoading { return }
        isLoading = true
        if !silent {
            isReloadingExplicit = true
        }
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
        isReloadingExplicit = false
    }

    private func commit() async {
        let message = commitMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty, !changes.isEmpty else { return }
        isCommitting = true
        commitError = nil
        do {
            try await service.commit(repo: repo, message: message)
            if Task.isCancelled { return }
            commitMessage = ""
            errorMessage = nil
            selection = nil
            await load()
        } catch {
            if Task.isCancelled { return }
            commitError = gitErrorFirstLine(error)
        }
        isCommitting = false
    }
}

private struct CommitMessageEditor: NSViewRepresentable {
    @Binding var text: String
        @AppStorage(NavigatorSize.storageKey) private var sidebarFontSize: Double = NavigatorSize.defaultSize

    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder

        let textView = NSTextView()
        textView.drawsBackground = false
        textView.font = .systemFont(ofSize: CGFloat(NavigatorSize.clamp(sidebarFontSize)) * chrome.scale)
        textView.isRichText = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.textContainerInset = NSSize(width: 10, height: 10)
        textView.textContainer?.lineFragmentPadding = 0
        textView.delegate = context.coordinator
        textView.string = text
        textView.setAccessibilityLabel("Commit message")
        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? NSTextView else { return }
        textView.font = .systemFont(ofSize: CGFloat(NavigatorSize.clamp(sidebarFontSize)) * chrome.scale)
        if textView.string != text {
            textView.string = text
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CommitMessageEditor

        init(_ parent: CommitMessageEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
        }
    }
}

private struct PaneSectionTitle: View {
    @AppStorage(NavigatorSize.storageKey) private var sidebarFontSize: Double = NavigatorSize.defaultSize

    private var navigatorSize: NavigatorSize {
        NavigatorSize(fontSize: NavigatorSize.clamp(sidebarFontSize))
    }

    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    let title: String
    var count: Int?
    var totalCount: Int? = nil

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if let count {
                Text(totalCount.map { "\(count) of \($0)" } ?? "\(count)")
                    .monospacedDigit()
                    .accessibilityLabel(
                        totalCount.map { "\(count) of \($0) changed files" } ?? "\(count) changed files"
                    )
            }
        }
        .font(chrome.font(navigatorSize.headerFontSize, weight: .semibold))
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 8)
        .padding(.top, 4)
        .padding(.bottom, 6)
    }
}

private struct ChangeRow: View {
    @AppStorage(NavigatorSize.storageKey) private var sidebarFontSize: Double = NavigatorSize.defaultSize

    private var navigatorSize: NavigatorSize {
        NavigatorSize(fontSize: NavigatorSize.clamp(sidebarFontSize))
    }

    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    let change: GitFileChange
    let isSelected: Bool
    let isHovered: Bool
    let onHoverChange: (Bool) -> Void

    var body: some View {
        HStack(spacing: 8) {
            FileIconView(spec: FileIcon.spec(for: URL(fileURLWithPath: change.path), isDirectory: false), size: navigatorSize.fontSize * chrome.scale)
                .frame(width: chrome.scaled(navigatorSize.iconSize), height: chrome.scaled(navigatorSize.iconSize))

            Text(name)
                .font(chrome.font(navigatorSize.fontSize))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(2)

            if !folder.isEmpty {
                Text(folder)
                    .font(chrome.font(navigatorSize.headerFontSize))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(0)
            }

            Spacer(minLength: 4)

            Text(letter)
                .font(chrome.font(navigatorSize.headerFontSize, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Capsule().fill(badgeFill))
                .layoutPriority(3)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity)
        .frame(height: chrome.height(navigatorSize.rowHeight))
        .sidebarRowSelection(isSelected: isSelected, isHovered: isHovered)
        .contentShape(Rectangle())
        .onHover { onHoverChange($0) }
        .help(change.path)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(letter) \(name)")
        .accessibilityValue(folder)
    }

    private var folder: String {
        let parent = (change.path as NSString).deletingLastPathComponent
        return parent == "." ? "" : parent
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

    private var badgeFill: Color {
        switch change.status {
        case .modified: Color(red: 0.65, green: 0.306, blue: 0)
        case .added: Color(red: 0.09, green: 0.447, blue: 0.271)
        case .deleted, .conflicted: Color(red: 0.745, green: 0.118, blue: 0.176)
        case .renamed: Color(red: 0, green: 0.341, blue: 0.761)
        case .untracked: Color(red: 0.369, green: 0.369, blue: 0.388)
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
    @State private var isReloadingExplicit = false
    @State private var hasLoaded = false
    @State private var hoveredCommitID: GitCommit.ID?
    @State private var recentFilters: [String] = []

    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }
    private let service = GitService()

    var body: some View {
        VStack(spacing: 0) {
            PaneSectionTitle(title: "History")
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .bottom) {
                    NavigatorFilterBar(text: $query, recents: $recentFilters)
                }
            PaneFooter(label: Text(commitsCountLabel), isReloading: isReloading) {
                reload()
            }
            .padding(.bottom, 8)
            .accessibilityIdentifier("git.history.footer")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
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
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(groups.enumerated()), id: \.element.id) { groupIndex, group in
                        Section {
                            ForEach(Array(group.commits.enumerated()), id: \.element.id) { index, commit in
                                Button {
                                    selection = .commit(commit)
                                } label: {
                                    CommitRow(
                                        commit: commit,
                                        isSelected: isSelected(commit),
                                        isHovered: hoveredCommitID == commit.id,
                                        isFirst: groupIndex == 0 && index == 0,
                                        isLast: groupIndex == groups.count - 1 && index == group.commits.count - 1,
                                        onHoverChange: { hovered in
                                            hoveredCommitID = hovered
                                                ? commit.id
                                                : (hoveredCommitID == commit.id ? nil : hoveredCommitID)
                                        }
                                    )
                                }
                                .buttonStyle(.plain)
                                .contentShape(Rectangle())
                                .accessibilityIdentifier("git.commit.\(commit.id)")
                                .accessibilityLabel(commitLabel(commit))
                            }
                        } header: {
                            DayHeader(title: group.title, showsLine: groupIndex > 0)
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, NavigatorFilterBar.reserveHeight(chrome: chrome))
            }
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, _ in
                hoveredCommitID = nil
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
                || commit.refs.contains { $0.name.localizedCaseInsensitiveContains(trimmed) }
        }
    }

    private var commitsCountLabel: String {
        if filtered.count == commits.count {
            return commits.count == 1 ? "1 commit" : "\(commits.count) commits"
        }
        return "\(filtered.count) of \(commits.count) commits"
    }

    private var isReloading: Bool {
        isReloadingExplicit && hasLoaded
    }

    private var groups: [CommitDayGroup] {
        let calendar = Calendar.current
        var order: [Date] = []
        var commitsByDay: [Date: [GitCommit]] = [:]
        for commit in filtered {
            let day = calendar.startOfDay(for: commit.date)
            if commitsByDay[day] == nil { order.append(day) }
            commitsByDay[day, default: []].append(commit)
        }
        let now = Date()
        return order.map { day in
            CommitDayGroup(
                id: day,
                title: dayTitle(day, calendar: calendar, now: now),
                commits: commitsByDay[day] ?? []
            )
        }
    }

    private func dayTitle(_ day: Date, calendar: Calendar, now: Date) -> String {
        let today = calendar.startOfDay(for: now)
        let days = calendar.dateComponents([.day], from: day, to: today).day ?? 0
        if days <= 0 { return "Today" }
        if days == 1 { return "Yesterday" }
        if days < 7 { return day.formatted(.dateTime.weekday(.wide)) }
        if calendar.component(.year, from: day) == calendar.component(.year, from: today) {
            return day.formatted(.dateTime.month(.abbreviated).day())
        }
        return day.formatted(.dateTime.month(.abbreviated).day().year())
    }

    private func commitLabel(_ commit: GitCommit) -> String {
        var parts: [String] = []
        if commit.isMerge { parts.append("Merge") }
        if !commit.refs.isEmpty { parts.append(commit.refs.map(\.name).joined(separator: ", ")) }
        parts.append(commit.subject)
        parts.append(commit.date.formatted(.relative(presentation: .named)))
        parts.append(commit.shortHash)
        parts.append(commit.author)
        return parts.joined(separator: ", ")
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

private struct CommitDayGroup: Identifiable {
    let id: Date
    let title: String
    let commits: [GitCommit]
}

private struct DayHeader: View {
    @AppStorage(NavigatorSize.storageKey) private var sidebarFontSize: Double = NavigatorSize.defaultSize

    private var navigatorSize: NavigatorSize {
        NavigatorSize(fontSize: NavigatorSize.clamp(sidebarFontSize))
    }

    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    let title: String
    let showsLine: Bool

    var body: some View {
        Text(title)
            .font(chrome.font(navigatorSize.headerFontSize, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.leading, 32)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: chrome.height(26))
            .padding(.top, showsLine ? 6 : 0)
            .overlay(alignment: .topLeading) {
                if showsLine {
                    Rectangle()
                        .fill(Color.primary.opacity(0.14))
                        .frame(width: 1.5)
                        .frame(maxHeight: .infinity)
                        .offset(x: 18)
                }
            }
            .accessibilityAddTraits(.isHeader)
    }
}

private struct CommitRow: View {
    @AppStorage(NavigatorSize.storageKey) private var sidebarFontSize: Double = NavigatorSize.defaultSize

    let commit: GitCommit
    let isSelected: Bool
    let isHovered: Bool
    let isFirst: Bool
    let isLast: Bool
    let onHoverChange: (Bool) -> Void

    private let railWidth: CGFloat = 16

    private var nodeCenterY: CGFloat {
        let topPadding: CGFloat = 7
        let badgesHeight: CGFloat = commit.refs.isEmpty ? 0 : chrome.scaled(18)
        return topPadding + badgesHeight + subjectFontSize * chrome.scale * 0.62
    }

    private var navigatorSize: NavigatorSize {
        NavigatorSize(fontSize: NavigatorSize.clamp(sidebarFontSize))
    }

    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    private var subjectFontSize: CGFloat { navigatorSize.fontSize }
    private var metaFontSize: CGFloat { navigatorSize.fontSize - 2 }

    private var hasHeadRef: Bool {
        commit.refs.contains { $0.kind == .head }
    }

    private var refsToShow: [GitRef] {
        Array(commit.refs.prefix(3))
    }

    private var hiddenRefCount: Int {
        max(0, commit.refs.count - 3)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Color.clear
                .frame(width: railWidth)
            VStack(alignment: .leading, spacing: 3) {
                if !commit.refs.isEmpty {
                    refBadges
                }
                subjectLine
                metaLine
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 7)
        .padding(.leading, 10)
        .padding(.trailing, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .sidebarRowSelection(isSelected: isSelected, isHovered: isHovered)
        .overlay(alignment: .topLeading) {
            rail
        }
        .contentShape(Rectangle())
        .onHover { onHoverChange($0) }
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .help("\(commit.subject) · \(commit.author) · \(commit.date.formatted(date: .abbreviated, time: .standard))")
    }

    private var rail: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                if isFirst {
                    Color.clear.frame(width: 1.5, height: nodeCenterY)
                } else {
                    Rectangle()
                        .fill(Color.primary.opacity(0.14))
                        .frame(width: 1.5, height: nodeCenterY)
                }
                if isLast {
                    Color.clear.frame(width: 1.5)
                } else {
                    Rectangle()
                        .fill(Color.primary.opacity(0.14))
                        .frame(width: 1.5)
                        .frame(maxHeight: .infinity)
                }
            }
            node
                .frame(width: railWidth, height: railWidth)
                .offset(y: nodeCenterY - railWidth / 2)
        }
        .frame(width: railWidth)
        .frame(maxHeight: .infinity, alignment: .top)
        .offset(x: 10)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private var node: some View {
        if isSelected {
            ZStack {
                Circle()
                    .fill(Color.accentColor.opacity(0.25))
                    .frame(width: 15, height: 15)
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 9, height: 9)
            }
        } else if hasHeadRef {
            Circle()
                .fill(Color.secondary)
                .frame(width: 8, height: 8)
        } else if commit.isMerge {
            Image(systemName: "arrow.triangle.merge")
                .font(.system(size: max(9, navigatorSize.headerFontSize - 1), weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 14, height: 14)
                .background(Circle().fill(.background))
        } else {
            Circle()
                .fill(.background)
                .frame(width: 8, height: 8)
                .overlay(Circle().strokeBorder(Color.secondary, lineWidth: 1.5))
        }
    }

    private var refBadges: some View {
        HStack(spacing: 4) {
            ForEach(Array(refsToShow.enumerated()), id: \.offset) { _, ref in
                refBadge(ref)
            }
            if hiddenRefCount > 0 {
                Text("+\(hiddenRefCount)")
                    .font(chrome.font(max(9, navigatorSize.headerFontSize - 1), weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(Color.primary.opacity(0.05)))
            }
        }
        .lineLimit(1)
    }

    private func refBadge(_ ref: GitRef) -> some View {
        HStack(spacing: 2) {
            if ref.kind == .tag {
                Image(systemName: "tag.fill")
                    .font(.system(size: 8))
            }
            Text(ref.name)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .font(chrome.font(max(9, navigatorSize.headerFontSize - 1), weight: .medium))
        .foregroundStyle(refTint(ref))
        .padding(.horizontal, 6)
        .padding(.vertical, 1.5)
        .background(Capsule().fill(refFill(ref)))
    }

    private func refTint(_ ref: GitRef) -> Color {
        switch ref.kind {
        case .head: .accentColor
        case .branch: .secondary
        case .remote: Color(nsColor: .tertiaryLabelColor)
        case .tag: .orange
        }
    }

    private func refFill(_ ref: GitRef) -> Color {
        switch ref.kind {
        case .head: Color.accentColor.opacity(0.2)
        case .branch: Color.primary.opacity(0.08)
        case .remote: Color.primary.opacity(0.05)
        case .tag: Color.orange.opacity(0.18)
        }
    }

    @ViewBuilder
    private var subjectLine: some View {
        if commit.isMerge {
            subjectText(commit.subject)
                .foregroundStyle(.secondary)
        } else if let parsed = CommitSubject.parse(commit.subject) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                chip(parsed)
                subjectText(parsed.rest)
            }
        } else {
            subjectText(commit.subject)
                .foregroundStyle(.primary)
        }
    }

    private func subjectText(_ text: String) -> some View {
        Text(text)
            .font(chrome.font(subjectFontSize, weight: isSelected ? .medium : .regular))
            .lineLimit(2)
            .multilineTextAlignment(.leading)
    }

    private func chip(_ subject: CommitSubject) -> some View {
        let tint = chipTint(subject.kind)
        return HStack(spacing: 2) {
            Text(subject.kind.rawValue)
            if subject.isBreaking {
                Text("!")
                    .foregroundStyle(.red)
            }
            if let scope = subject.scope {
                Text(" · \(scope)")
            }
        }
        .font(chrome.font(max(9, navigatorSize.headerFontSize - 1), weight: .semibold))
        .foregroundStyle(tint)
        .lineLimit(1)
        .padding(.horizontal, 5)
        .padding(.vertical, 1)
        .background(Capsule().fill(tint.opacity(0.18)))
    }

    private func chipTint(_ kind: CommitSubject.Kind) -> Color {
        switch kind {
        case .feat: .green
        case .fix: .orange
        case .refactor: .purple
        case .perf: .pink
        case .docs: .blue
        case .test: .teal
        case .revert: .red
        case .build, .ci, .chore, .style: .secondary
        }
    }

    private var metaLine: some View {
        HStack(spacing: 0) {
            Text(commit.shortHash)
                .font(chrome.font(metaFontSize, design: .monospaced))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(3)
            Text(" \u{00B7} ")
                .layoutPriority(1)
            Text(commit.author)
                .lineLimit(1)
                .truncationMode(.middle)
                .layoutPriority(0)
            Text(" \u{00B7} ")
                .layoutPriority(1)
            Text(commit.date.formatted(.relative(presentation: .named)))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(2)
        }
        .font(chrome.font(metaFontSize))
        .foregroundStyle(.tertiary)
        .lineLimit(1)
    }
}

struct PaneFooter: View {
    @AppStorage(NavigatorSize.storageKey) private var sidebarFontSize: Double = NavigatorSize.defaultSize

    private var navigatorSize: NavigatorSize {
        NavigatorSize(fontSize: NavigatorSize.clamp(sidebarFontSize))
    }

    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    let label: Text?
    var isReloading: Bool = false
    let refresh: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            if let label {
                label
                    .font(chrome.font(navigatorSize.headerFontSize))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button(action: refresh) {
                if isReloading {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(chrome.font(navigatorSize.headerFontSize, weight: .medium))
                }
            }
            .frame(width: chrome.scaled(16), height: chrome.scaled(16))
            .buttonStyle(.borderless)
            .contentShape(Rectangle())
            .disabled(isReloading)
            .help("Refresh changes")
            .accessibilityLabel(isReloading ? "Refreshing" : "Refresh changes")
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity)
        .frame(height: chrome.height(28))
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
