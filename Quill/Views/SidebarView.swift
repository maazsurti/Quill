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
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay {
            NavigatorSwipeOverlay { direction in
                controller.swipeNavigator(direction)
            }
        }
    }

    private var content: some View {
        ZStack(alignment: .top) {
            pane(.files) {
                FilesPane(controller: controller)
            }
            pane(.issues) {
                IssuesPane(controller: controller, filter: $issueFilter)
            }
            pane(.changes) {
                if let repo = controller.repoRoot {
                    GitChangesPane(repo: repo, selection: $controller.changesSelection)
                } else {
                    notGitRepository
                }
            }
            pane(.history) {
                if let repo = controller.repoRoot {
                    GitHistoryPane(repo: repo, selection: $controller.historySelection)
                } else {
                    notGitRepository
                }
            }
        }
        .contentMargins(.top, 4)
    }

    @ViewBuilder
    private func pane(_ tab: WorkspaceController.SidebarTab, @ViewBuilder content: () -> some View) -> some View {
        let isActive = controller.sidebarTab == tab
        content()
            .opacity(isActive ? 1 : 0)
            .allowsHitTesting(isActive)
            .accessibilityHidden(!isActive)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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

    private static let tabWidth: CGFloat = 26
    private static let tabSpacing: CGFloat = 4

    @Namespace private var highlight

    var body: some View {
        GlassEffectContainer(spacing: 4) {
            HStack(spacing: Self.tabSpacing) {
                ForEach(WorkspaceController.SidebarTab.navigatorOrder, id: \.self) { tab in
                    item(for: tab)
                }
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        select(at: value.location.x)
                    }
            )
            .padding(.horizontal, 6)
            .frame(height: 26)
            .containerShape(Capsule())
            .glassEffect(.regular.interactive(), in: .capsule)
        }
        .accessibilityIdentifier("navigator.tabs")
    }

    private func item(for tab: WorkspaceController.SidebarTab) -> some View {
        let isSelected = selection == tab
        return Image(systemName: symbol(for: tab))
            .font(.system(size: 16, weight: .regular))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(isSelected ? Color.primary : Color.secondary)
            .frame(width: Self.tabWidth, height: 26)
            .background {
                if isSelected {
                    Circle()
                        .fill(Color.primary.opacity(0.10))
                        .overlay {
                            Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                        }
                        .frame(width: 24, height: 24)
                        .matchedGeometryEffect(id: "navigator-selection", in: highlight)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { selection = tab }
            .help(tab.help)
            .accessibilityElement()
            .accessibilityLabel(tab.title)
            .accessibilityIdentifier("navigator.tab.\(tab.title.lowercased())")
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private func select(at x: CGFloat) {
        let pitch = Self.tabWidth + Self.tabSpacing
        let index = Int(((x + Self.tabSpacing / 2) / pitch).rounded(.down))
        let order = WorkspaceController.SidebarTab.navigatorOrder
        guard order.indices.contains(index) else { return }
        selection = order[index]
    }

    private func symbol(for tab: WorkspaceController.SidebarTab) -> String {
        guard tab == .issues, errorCount + warningCount > 0 else { return tab.systemImage }
        return "\(tab.systemImage).fill"
    }
}

private struct FilesPane: View {
    @Bindable var controller: WorkspaceController

    @State private var recentFilters: [String] = []

    var body: some View {
        VStack(spacing: 0) {
            FileTreeView(
                root: controller.rootURL,
                projectURL: controller.container?.url ?? controller.projectURL,
                projectName: controller.container?.name ?? controller.projectURL.deletingPathExtension().lastPathComponent,
                version: controller.fileTreeVersion,
                activeURL: controller.activeDocumentID,
                reveal: controller.revealRequest,
                dependencies: controller.packageDependencies,
                localPackages: controller.localPackagePaths,
                hiddenPaths: controller.binaryFrameworkPaths,
                isPackageActionRunning: controller.isPackageActionRunning,
                filter: controller.navigator.filterText,
                navigator: controller.navigator,
                rename: controller.navigator.renameRequest,
                onAddPackage: { controller.presentAddPackage() },
                onResetPackageCaches: { controller.resetPackageCaches() },
                onResolvePackages: { controller.resolvePackageVersions() },
                onUpdatePackages: { controller.updatePackageVersions() },
                onOpen: { url in controller.openDocument(at: url) },
                onOpenProject: { controller.openProjectEditor() }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            NavigatorFilterBar(
                text: $controller.navigator.filterText,
                recents: $recentFilters,
                onAddFile: { controller.navigator.newFile() },
                onAddFolder: { controller.navigator.newFolder() }
            )
        }
    }
}

struct AddPackageSheetView: View {
    let controller: WorkspaceController
    let sheet: AddPackageSheet

    @Environment(\.dismiss) private var dismiss
    @State private var repositoryURL = ""
    @State private var rule: PackageRule = .upToNextMajor
    @State private var value = ""
    @State private var targetID: String?
    @State private var isAdding = false
    @State private var error: String?

    private var selectedTarget: PackageTarget? {
        sheet.targets.first { $0.id == targetID }
    }

    private var canAdd: Bool {
        !repositoryURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && selectedTarget != nil
            && !isAdding
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Add Package Dependencies")
                    .font(.title2.weight(.semibold))
                    .accessibilityIdentifier("package.add.sheet")
                Text("Add a remote package and link it to a target.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Repository URL")
                    .font(.callout.weight(.medium))
                TextField("https://github.com/owner/package", text: $repositoryURL)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("package.add.url")
            }

            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Dependency Rule")
                        .font(.callout.weight(.medium))
                    Picker("Dependency Rule", selection: $rule) {
                        ForEach(PackageRule.allCases) { rule in
                            Text(rule.title).tag(rule)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("package.add.rule")
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(rule.valueTitle)
                        .font(.callout.weight(.medium))
                    TextField(placeholder, text: $value)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("package.add.value")
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Add to Target")
                    .font(.callout.weight(.medium))
                Picker("Add to Target", selection: $targetID) {
                    ForEach(sheet.targets) { target in
                        Text(target.name).tag(Optional(target.id))
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .disabled(sheet.targets.isEmpty)
                .accessibilityIdentifier("package.add.target")
                if sheet.targets.isEmpty {
                    Text("This project has no targets.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let error {
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("package.add.error")
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("package.add.cancel")
                Button("Add Package") { add() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canAdd)
                    .accessibilityIdentifier("package.add.confirm")
            }
        }
        .padding(20)
        .frame(width: 470)
        .onAppear {
            if targetID == nil {
                targetID = sheet.targets.first?.id
            }
        }
    }

    private var placeholder: String {
        switch rule {
        case .upToNextMajor, .upToNextMinor, .exact: "1.0.0"
        case .branch: "main"
        case .commit: "Commit hash"
        }
    }

    private func add() {
        guard let target = selectedTarget else { return }
        isAdding = true
        error = nil
        Task {
            let failure = await controller.addPackage(
                url: repositoryURL,
                rule: rule,
                value: value,
                target: target
            )
            isAdding = false
            if let failure {
                error = failure
            } else {
                dismiss()
            }
        }
    }
}

