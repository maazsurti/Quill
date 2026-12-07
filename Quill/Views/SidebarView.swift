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
        .overlay {
            NavigatorSwipeOverlay { direction in
                controller.swipeNavigator(direction)
            }
        }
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
        case .symbols:
            SymbolsPane(controller: controller)
        case .references:
            ReferencesSidebarPane(controller: controller)
        case .file:
            FileInspectorPane(controller: controller)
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

    private static let tabWidth: CGFloat = 26
    private static let tabSpacing: CGFloat = 2

    @Namespace private var highlight

    var body: some View {
        GlassEffectContainer(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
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
                .padding(.horizontal, 4)
                .frame(height: 34)
            }
            .scrollClipDisabled(false)
            .containerShape(Capsule())
            .glassEffect(.regular.interactive(), in: .capsule)
        }
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier("navigator.tabs")
        .padding(.horizontal, 8)
        .padding(.top, 4)
        .padding(.bottom, 6)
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
                    ConcentricRectangle()
                        .fill(Color.accentColor.opacity(0.22))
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

private struct SymbolsPane: View {
    let controller: WorkspaceController

    var body: some View {
        Group {
            if controller.activeDocument == nil || controller.activeDocument?.isReadable != true {
                PaneEmptyState(title: "No symbols", systemImage: "list.bullet.indent", message: "Open a source file to see its symbols.")
                    .accessibilityIdentifier("symbols.empty")
            } else {
                switch controller.symbolOutline.state {
                case .idle, .loading:
                    PaneEmptyState(title: "Loading Symbols…", systemImage: "clock")
                        .accessibilityIdentifier("symbols.loading")
                case .loaded where controller.symbolOutline.items.isEmpty:
                    PaneEmptyState(title: "No Symbols", systemImage: "circle.slash", message: "This file has no symbols.")
                        .accessibilityIdentifier("symbols.none")
                case .loaded:
                    List(controller.symbolOutline.items) { item in
                        if item.isMark {
                            Text(item.name)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                        } else {
                            Button { controller.chooseDocumentItem(item) } label: {
                                HStack(spacing: 6) {
                                    DocumentItemIcon(item: item).frame(width: 16, height: 16)
                                    Text(item.name).font(.system(size: 12)).lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .frame(height: 24)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .padding(.leading, CGFloat(item.level) * 14)
                            .accessibilityIdentifier("symbols.row.\(item.level)")
                        }
                    }
                    .listStyle(.sidebar)
                    .accessibilityIdentifier("symbols.list")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct ReferencesSidebarPane: View {
    let controller: WorkspaceController
    @AppStorage(NavigatorSize.storageKey) private var sidebarFontSize: Double = NavigatorSize.defaultSize
    @State private var selection: String?

    var body: some View {
        Group {
            if controller.references.phase == .idle {
                PaneEmptyState(title: "No references", systemImage: "text.magnifyingglass", message: "Find references on a symbol to see results here.")
                    .accessibilityIdentifier("references.empty")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ReferencesSection(model: controller.references, controller: controller, selection: $selection, fontSize: sidebarFontSize)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct FileInspectorPane: View {
    let controller: WorkspaceController

    private var sections: [InspectorSection] { controller.inspector.sections(controller: controller) }

    var body: some View {
        Group {
            if sections.isEmpty {
                PaneEmptyState(title: "Select a file to inspect", systemImage: "doc.text.magnifyingglass", message: "Open a file to see its details.")
                    .accessibilityIdentifier("fileInspector.empty")
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(sections) { section in
                            if section.kind != sections.first?.kind {
                                Rectangle().fill(Color(nsColor: .separatorColor).opacity(0.2)).frame(height: 1).padding(.horizontal, 12)
                            }
                            InspectorSectionDisclosure(section: section, expanded: controller.inspector.isExpanded(section.kind), toggle: { controller.inspector.toggle(section.kind) }) {
                                sectionBody(section)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .task(id: controller.activeDocument?.url) {
            await controller.inspector.load(for: controller.activeDocument, container: controller.container, repoRoot: controller.repoRoot)
        }
        .onChange(of: controller.activeDocument?.text) {
            Task { await controller.inspector.load(for: controller.activeDocument, container: controller.container, repoRoot: controller.repoRoot) }
        }
    }

    @ViewBuilder
    private func sectionBody(_ section: InspectorSection) -> some View {
        switch section {
        case .identity(let info): IdentitySection(info: info)
        case .targetMembership(let targets): TargetMembershipSection(targets: targets)
        case .textSettings(let settings): TextSettingsSection(settings: settings)
        case .references(let model): ReferencesSection(model: model, controller: controller, selection: .constant(nil), fontSize: NavigatorSize.defaultSize)
        case .quickHelp(let model): QuickHelpSection(model: model)
        }
    }
}
