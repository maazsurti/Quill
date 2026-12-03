import SwiftUI

struct SidebarView: View {
    @Bindable var controller: WorkspaceController

    var body: some View {
        VStack(spacing: 0) {
            SidebarTabControl(selection: $controller.sidebarTab, errorCount: controller.errorCount)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)

            Divider()

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch controller.sidebarTab {
        case .files:
            FilesPane(controller: controller)
        case .issues:
            IssuesPane(controller: controller)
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
        ContentUnavailableView("Not a Git Repository", systemImage: "folder.badge.questionmark")
    }
}

private struct SidebarTabControl: View {
    @Binding var selection: WorkspaceController.SidebarTab
    let errorCount: Int

    var body: some View {
        HStack(spacing: 0) {
            ForEach(WorkspaceController.SidebarTab.allCases, id: \.self) { tab in
                Button {
                    selection = tab
                } label: {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: tab.systemImage)
                            .symbolVariant(selection == tab ? .fill : .none)
                            .font(.system(size: 13))
                            .frame(maxWidth: .infinity, minHeight: 20)
                        if tab == .issues && errorCount > 0 {
                            Text("\(errorCount)")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 3)
                                .padding(.vertical, 1)
                                .background(.red, in: .capsule)
                                .offset(x: 8, y: -3)
                        }
                    }
                    .padding(.vertical, 3)
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(selection == tab ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .background(
                    selection == tab ? Color.primary.opacity(0.08) : Color.clear,
                    in: .rect(cornerRadius: 5)
                )
                .help(tab.help)
            }
        }
        .frame(height: 24)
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
                onOpen: { url in controller.openDocument(at: url) }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            HStack {
                Spacer()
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
            .padding(.vertical, 3)
        }
    }
}
