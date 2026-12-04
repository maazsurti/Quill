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
                        Image(systemName: tab.systemImage)
                            .symbolVariant(selection == tab ? .fill : .none)
                            .font(.system(size: 13))
                            .overlay(alignment: .topTrailing) {
                                if let count = badgeCount(for: tab), count > 0 {
                                    SidebarBadge(count: count, hasErrors: errorCount > 0)
                                        .fixedSize()
                                        .alignmentGuide(.trailing) { _ in 7 }
                                        .alignmentGuide(.top) { $0.height / 2 }
                                        .offset(y: -1)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(selection == tab ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                    .glassEffect(
                        selection == tab ? .regular.interactive() : .identity,
                        in: .rect(cornerRadius: 6)
                    )
                    .help(tab.help)
                }
            }
        }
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

    private func badgeCount(for tab: WorkspaceController.SidebarTab) -> Int? {
        guard tab == .issues else { return nil }
        return errorCount + warningCount
    }
}

private struct SidebarBadge: View {
    let count: Int
    let hasErrors: Bool

    private var label: String {
        count > 99 ? "99+" : "\(count)"
    }

    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: hasErrors ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(hasErrors ? Color.red : Color.yellow)
            Text(label)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .font(.system(size: 9, weight: .semibold))
        .fixedSize()
        .accessibilityHidden(true)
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
