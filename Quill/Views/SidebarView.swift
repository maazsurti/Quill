import SwiftUI

struct SidebarView: View {
    @Bindable var controller: WorkspaceController
    @State private var issueFilter = IssueFilter()

    var body: some View {
        VStack(spacing: 0) {
            SidebarTabControl(
                selection: $controller.sidebarTab,
                errorCount: controller.errorCount,
                warningCount: controller.warningCount
            )
            .frame(maxWidth: .infinity)

            content
                .contentMargins(.top, 4)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private var content: some View {
        switch controller.sidebarTab {
        case .files:
            FilesPane(controller: controller)
        case .issues:
            IssuesPane(controller: controller, filter: $issueFilter)
        case .changes:
            if let repo = controller.repoRoot {
                GitChangesPane(repo: repo, selection: $controller.changesSelection)
            } else {
                notGitRepository
            }
        case .history:
            if let repo = controller.repoRoot {
                GitHistoryPane(repo: repo, selection: $controller.historySelection)
            } else {
                notGitRepository
            }
        }
    }

    private var notGitRepository: some View {
        PaneEmptyState(title: "Not a Git Repository", systemImage: "folder.badge.questionmark")
            .accessibilityIdentifier("git.notRepository")
    }
}

private struct SidebarTabControl: View {
    @Binding var selection: WorkspaceController.SidebarTab
    let errorCount: Int
    let warningCount: Int
    @Namespace private var selectionNamespace

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color.clear
                    .frame(maxWidth: .infinity, minHeight: 44, maxHeight: 44)
                    .accessibilityLabel("Navigator tabs")

                HStack(spacing: 0) {
                    ForEach(WorkspaceController.SidebarTab.allCases, id: \.self) { tab in
                        Button {
                            withAnimation { selection = tab }
                        } label: {
                            ZStack {
                                if selection == tab {
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(Color.accentColor.opacity(0.16))
                                        .frame(width: 40, height: 32)
                                        .matchedGeometryEffect(id: tab, in: selectionNamespace)
                                }

                                Image(systemName: tab.systemImage)
                                    .font(.system(size: 13))
                                    .frame(width: 26, height: 22)
                                    .foregroundStyle(selection == tab ? Color.accentColor : Color.secondary)
                                    .overlay(alignment: .topTrailing) {
                                        if let badge = badge(for: tab) {
                                            Text("\(badge.value)")
                                                .font(.system(size: 9, weight: .bold))
                                                .foregroundStyle(.white)
                                                .frame(minWidth: 15, minHeight: 15)
                                                .background(badge.color, in: Circle())
                                                .offset(x: 8, y: -8)
                                        }
                                    }
                            }
                            .frame(maxWidth: .infinity, minHeight: 32)
                            .accessibilityIdentifier("sidebar.\(String(describing: tab))")
                        }
                        .buttonStyle(.plain)
                        .help(help(for: tab))
                        .accessibilityLabel(tab.title)
                        .accessibilityIdentifier("navigator.tab.\(tab.title.lowercased())")
                    }
                }
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 44)
            }
            .frame(maxWidth: .infinity, minHeight: 44, maxHeight: 44)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("navigator.tabs")

            Divider()
        }
        .frame(maxWidth: .infinity)
    }

    private func badge(for tab: WorkspaceController.SidebarTab) -> (value: Int, color: Color)? {
        guard tab == .issues else { return nil }
        if errorCount > 0 {
            return (errorCount, .red)
        }
        if warningCount > 0 {
            return (warningCount, .orange)
        }
        return nil
    }

    private func help(for tab: WorkspaceController.SidebarTab) -> String {
        guard tab == .issues else { return tab.help }
        var parts: [String] = []
        if errorCount > 0 {
            parts.append("\(errorCount) \(errorCount == 1 ? "error" : "errors")")
        }
        if warningCount > 0 {
            parts.append("\(warningCount) \(warningCount == 1 ? "warning" : "warnings")")
        }
        return parts.isEmpty ? "No issues" : parts.joined(separator: ", ")
    }
}

private struct FilesPane: View {
    let controller: WorkspaceController

    var body: some View {
        VStack(spacing: 0) {
            FileTreeView(
                root: controller.rootURL,
                version: controller.fileTreeVersion,
                activeURL: controller.activeDocumentID,
                reveal: controller.revealRequest,
                dependencies: controller.packageDependencies,
                localPackages: controller.localPackagePaths,
                onOpen: { url in controller.openDocument(at: url) }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            HStack(spacing: 0) {
                Spacer(minLength: 0)
                Button {
                    controller.refreshFileTree()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Refresh files")
                .accessibilityLabel("Refresh files")
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
        }
    }
}
