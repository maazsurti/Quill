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
            .padding(.horizontal, 8)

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
    @Namespace private var glassNamespace

    var body: some View {
        ZStack(alignment: .leading) {
            Color.clear
                .frame(width: 118, height: 28)
                .accessibilityLabel("Navigator tabs")

            GlassEffectContainer(spacing: 2) {
                HStack(spacing: 2) {
                    ForEach(WorkspaceController.SidebarTab.allCases, id: \.self) { tab in
                        Button {
                            withAnimation { selection = tab }
                        } label: {
                            Group {
                                if selection == tab {
                                    Image(systemName: tab.systemImage)
                                        .font(.system(size: 13))
                                        .frame(width: 26, height: 22)
                                        .glassEffect(.regular, in: .capsule)
                                        .glassEffectID(tab, in: glassNamespace)
                                } else {
                                    Image(systemName: tab.systemImage)
                                        .font(.system(size: 13))
                                        .frame(width: 26, height: 22)
                                }
                            }
                            .accessibilityIdentifier("sidebar.\(String(describing: tab))")
                        }
                        .buttonStyle(.plain)
                        .help(help(for: tab))
                        .accessibilityLabel(tab.title)
                        .accessibilityIdentifier("navigator.tab.\(tab.title.lowercased())")
                    }
                }
                .frame(width: 118, height: 28)
            }
        }
        .frame(width: 118, height: 28)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("navigator.tabs")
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
