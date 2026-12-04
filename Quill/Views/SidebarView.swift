import SwiftUI

struct SidebarView: View {
    @Bindable var controller: WorkspaceController

    var body: some View {
        VStack(spacing: 0) {
            SidebarTabControl(
                selection: $controller.sidebarTab,
                errorCount: controller.errorCount,
                warningCount: controller.warningCount
            )
            .padding(.horizontal, 8)
            .padding(.vertical, 4)

            content
                .contentMargins(.top, 4)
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
    let warningCount: Int

    var body: some View {
        GlassEffectContainer(spacing: 4) {
            HStack(spacing: 2) {
                ForEach(WorkspaceController.SidebarTab.allCases, id: \.self) { tab in
                    Button {
                        selection = tab
                    } label: {
                        Image(systemName: symbolName(for: tab))
                            .symbolVariant(tab == .issues ? .none : (selection == tab ? .fill : .none))
                            .font(.system(size: 13))
                            .foregroundStyle(tint(for: tab))
                            .frame(maxWidth: .infinity)
                            .frame(height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .glassEffect(
                        selection == tab ? .regular.interactive() : .identity,
                        in: .rect(cornerRadius: 6)
                    )
                    .help(help(for: tab))
                }
            }
        }
        .frame(height: 20)
    }

    private func symbolName(for tab: WorkspaceController.SidebarTab) -> String {
        guard tab == .issues else { return tab.systemImage }
        if errorCount > 0 { return "xmark.octagon.fill" }
        if warningCount > 0 { return "exclamationmark.triangle.fill" }
        return "exclamationmark.triangle"
    }

    private func tint(for tab: WorkspaceController.SidebarTab) -> AnyShapeStyle {
        guard tab == .issues else {
            return selection == tab ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary)
        }
        if errorCount > 0 { return AnyShapeStyle(Color.red) }
        if warningCount > 0 { return AnyShapeStyle(Color.yellow) }
        return selection == tab ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary)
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
