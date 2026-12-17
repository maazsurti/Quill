import SwiftUI

struct SidebarView: View {
    @Bindable var controller: WorkspaceController
    @State private var issueFilter = IssueFilter()
    @State private var isCreatingRepository = false
    @State private var createRepositoryError: String?

    var body: some View {
        VStack(spacing: 0) {
            NavigatorTabStrip(
                selection: $controller.sidebarTab,
                tabs: WorkspaceController.SidebarTab.navigatorOrder,
                title: { $0.title },
                help: { $0.help },
                symbol: { $0.systemImage },
                badge: { tab in tab == .issues ? controller.errorCount + controller.warningCount : 0 },
                badgeTint: { tab in tab == .issues && controller.errorCount == 0 ? .orange : .red },
                identifier: "navigator.tabs",
                itemIdentifier: { "navigator.tab.\($0.title.lowercased())" }
            )
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)

            if let createRepositoryError {
                Text(createRepositoryError)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .accessibilityIdentifier("git.createRepository.error")
            }

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: controller.sidebarTab) { _, _ in createRepositoryError = nil }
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
        PaneEmptyState(title: "Not a Git Repository", systemImage: "folder.badge.questionmark") {
            VStack(spacing: 8) {
                Button(action: createRepository) {
                    HStack(spacing: 6) {
                        if isCreatingRepository {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Text(isCreatingRepository ? "Creating Repository…" : "Create Git Repository")
                    }
                    .frame(minWidth: 168)
                }
                .buttonStyle(.glassProminent)
                .tint(Color.blue)
                .buttonBorderShape(.capsule)
                .disabled(isCreatingRepository)
                .accessibilityIdentifier("git.createRepository")
            }
        }
        .accessibilityIdentifier("git.notRepository")
    }

    private func createRepository() {
        isCreatingRepository = true
        createRepositoryError = nil
        Task {
            let failure = await controller.createRepository()
            isCreatingRepository = false
            if let failure {
                createRepositoryError = failure
            }
        }
    }
}

private struct FilesPane: View {
    @Bindable var controller: WorkspaceController

    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    @State private var recentFilters: [String] = []

    var body: some View {
        let scheme = controller.selectedScheme
        let projectIcon = scheme.flatMap { name in
            controller.schemeKinds[name]?.isApp == true ? controller.schemeAppIcons[name] : nil
        }
        FileTreeView(
            root: controller.rootURL,
            projectURL: controller.container?.url ?? controller.projectURL,
            projectName: controller.container?.name ?? controller.projectURL.deletingPathExtension().lastPathComponent,
            projectIcon: projectIcon,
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
            bottomInset: NavigatorFilterBar.reserveHeight(chrome: chrome),
            onOpen: { url in controller.openDocument(at: url) }
        )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) {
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
                Button { add() } label: {
                    if isAdding {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Adding…")
                        }
                    } else {
                        Text("Add Package")
                    }
                }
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

