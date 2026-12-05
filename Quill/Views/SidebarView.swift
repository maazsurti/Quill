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
    @Namespace private var thumb
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredTab: WorkspaceController.SidebarTab?
    @Binding var selection: WorkspaceController.SidebarTab
    let errorCount: Int
    let warningCount: Int

    var body: some View {
        GlassEffectContainer {
            HStack(spacing: 0) {
                ForEach(WorkspaceController.SidebarTab.allCases, id: \.self) { tab in
                    tabButton(tab)
                }
            }
            .padding(3)
            .glassEffect(.regular, in: .capsule)
        }
        .padding(.horizontal, 10)
        .padding(.top, 2)
        .padding(.bottom, 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Navigator")
        .accessibilityIdentifier("navigator.tabs")
    }

    private func tabButton(_ tab: WorkspaceController.SidebarTab) -> some View {
        let isSelected = selection == tab
        return Button {
            withAnimation(reduceMotion ? nil : .spring(duration: 0.35, bounce: 0.2)) {
                selection = tab
            }
        } label: {
            Image(systemName: tab.systemImage)
                .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                .overlay(alignment: .topTrailing) {
                    if tab == .issues, errorCount + warningCount > 0 {
                        Circle()
                            .fill(errorCount > 0 ? Color.red : Color.yellow)
                            .frame(width: 5, height: 5)
                            .offset(x: 4, y: -2)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 26)
                .background {
                    if isSelected {
                        Capsule()
                            .fill(.clear)
                            .glassEffect(
                                .regular
                                    .tint(Color.accentColor.opacity(0.22))
                                    .interactive(),
                                in: .capsule
                            )
                            .glassEffectID("thumb", in: thumb)
                    } else if hoveredTab == tab {
                        Capsule()
                            .fill(Color.primary.opacity(0.06))
                    }
                }
                .contentShape(Capsule())
                .onHover { hovering in
                    if hovering {
                        hoveredTab = tab
                    } else if hoveredTab == tab {
                        hoveredTab = nil
                    }
                }
                .animation(.easeOut(duration: 0.12), value: hoveredTab)
        }
        .buttonStyle(.plain)
        .help(help(for: tab))
        .accessibilityLabel(tab.title)
        .accessibilityValue(accessibilityValue(for: tab) ?? "")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityIdentifier("navigator.tab.\(tab.title.lowercased())")
    }
    private func accessibilityValue(for tab: WorkspaceController.SidebarTab) -> String? {
        guard tab == .issues else { return nil }
        return issueSummary
    }

    private var issueSummary: String {
        var parts: [String] = []
        if errorCount > 0 {
            parts.append("\(errorCount) \(errorCount == 1 ? "error" : "errors")")
        }
        if warningCount > 0 {
            parts.append("\(warningCount) \(warningCount == 1 ? "warning" : "warnings")")
        }
        return parts.isEmpty ? "No issues" : parts.joined(separator: ", ")
    }

    private func help(for tab: WorkspaceController.SidebarTab) -> String {
        guard tab == .issues else { return tab.help }
        return issueSummary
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

            HStack(spacing: 0) {
                Spacer(minLength: 0)
                Button {
                    controller.refreshFileTree()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11))
                }
                .buttonStyle(.borderless)
                .contentShape(Rectangle())
                .foregroundStyle(.secondary)
                .help("Refresh files")
                .accessibilityLabel("Refresh files")
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
        }
    }
}
