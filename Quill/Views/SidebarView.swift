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

    var body: some View {
        Picker("Navigator", selection: $selection) {
            ForEach(WorkspaceController.SidebarTab.allCases, id: \.self) { tab in
                Image(systemName: symbol(for: tab))
                    .tag(tab)
                    .accessibilityLabel(tab.title)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.large)
        .frame(maxWidth: .infinity)
        .help(help)
        .accessibilityIdentifier("navigator.tabs")
        .padding(.horizontal, 10)
        .padding(.top, 2)
        .padding(.bottom, 6)
    }

    private func symbol(for tab: WorkspaceController.SidebarTab) -> String {
        guard tab == .issues, errorCount + warningCount > 0 else { return tab.systemImage }
        return "\(tab.systemImage).fill"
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

    private var help: String {
        errorCount + warningCount > 0 ? issueSummary : WorkspaceController.SidebarTab.allCases.map(\.title).joined(separator: ", ")
    }
}

private struct FilesPane: View {
    let controller: WorkspaceController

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
                onAddPackage: { controller.presentAddPackage() },
                onResetPackageCaches: { controller.resetPackageCaches() },
                onResolvePackages: { controller.resolvePackageVersions() },
                onUpdatePackages: { controller.updatePackageVersions() },
                onOpen: { url in controller.openDocument(at: url) },
                onOpenProject: { controller.openProjectEditor() }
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
