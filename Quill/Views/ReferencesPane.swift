import SwiftUI

struct InspectorPane: View {
    @Bindable var controller: WorkspaceController

    var body: some View {
        VStack(spacing: 0) {
            header

            switch controller.inspectorTab {
            case .references:
                ReferencesPane(controller: controller)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor), ignoresSafeAreaEdges: [])
    }

    private var header: some View {
        HStack(spacing: 12) {
            ForEach(WorkspaceController.InspectorTab.allCases, id: \.self) { tab in
                InspectorTabButton(
                    title: tab.title,
                    symbol: tab.symbol,
                    help: tab.help,
                    isSelected: controller.inspectorTab == tab
                ) {
                    controller.inspectorTab = tab
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(height: 28)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color(nsColor: .separatorColor))
                .frame(height: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("inspector.pane")
    }
}

private struct InspectorTabButton: View {
    let title: String
    let symbol: String
    let help: String
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .labelStyle(.iconOnly)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 24, height: 20)
        }
        .buttonStyle(.plain)
        .foregroundStyle(isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(isHovered ? .secondary : .tertiary))
        .onHover { isHovered = $0 }
        .contentShape(Rectangle())
        .help(help)
        .accessibilityLabel(title)
        .accessibilityIdentifier("inspector.tab.\(title.lowercased())")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

struct ReferencesPane: View {
    let controller: WorkspaceController

    @AppStorage(NavigatorSize.storageKey) private var sidebarFontSize: Double = NavigatorSize.defaultSize
    @State private var collapsed: Set<String> = []
    @State private var selection: String?

    private var references: ReferencesModel {
        controller.references
    }

    private var navigatorSize: NavigatorSize {
        NavigatorSize(fontSize: NavigatorSize.clamp(sidebarFontSize))
    }

    var body: some View {
        VStack(spacing: 0) {
            switch references.phase {
            case .idle, .loading, .empty, .failed:
                stateContent
            case .results:
                summaryHeader
                results
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var summaryHeader: some View {
        HStack(spacing: 8) {
            Image(systemName: references.kindSymbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 1) {
                Text(references.symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)

                Text(references.summary)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            Button {
                references.refresh(texts: controller.openDocumentTexts())
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
            .help("Refresh references")
            .accessibilityLabel("Refresh references")
            .accessibilityIdentifier("references.refresh")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("references.header")
    }

    @ViewBuilder
    private var stateContent: some View {
        switch references.phase {
        case .idle:
            PaneEmptyState(
                title: "Find References",
                systemImage: "text.magnifyingglass",
                message: "Place the caret on a symbol, then choose Edit > Find > Find Selected Symbol in Workspace."
            )
            .accessibilityIdentifier("references.idle")
        case .loading:
            VStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 30, weight: .regular))
                    .foregroundStyle(.tertiary)
                Text("Finding references…")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("references.loading")
        case .empty:
            PaneEmptyState(title: "No references", systemImage: "text.magnifyingglass")
                .accessibilityIdentifier("references.empty")
        case .failed:
            PaneEmptyState(
                title: "Can't load references",
                systemImage: "exclamationmark.triangle",
                message: "The language server did not respond. Try again."
            ) {
                Button("Try Again") {
                    references.refresh(texts: controller.openDocumentTexts())
                }
            }
            .accessibilityIdentifier("references.failed")
        case .results:
            EmptyView()
        }
    }

    private var results: some View {
        List(selection: $selection) {
            ForEach(references.groups) { group in
                DisclosureGroup(isExpanded: expansion(for: group.id)) {
                    ForEach(group.references) { reference in
                        ReferenceRow(
                            reference: reference,
                            size: navigatorSize,
                            open: { open(reference) }
                        )
                        .tag(reference.id)
                    }
                } label: {
                    GroupRow(group: group, size: navigatorSize)
                }
            }
        }
        .listStyle(.sidebar)
        .onKeyPress(.return) {
            guard let selection, let reference = reference(id: selection) else { return .ignored }
            open(reference)
            return .handled
        }
        .accessibilityIdentifier("references.results")
    }

    private func reference(id: String) -> ReferencesModel.Reference? {
        references.groups.lazy.flatMap(\.references).first { $0.id == id }
    }

    private func expansion(for id: String) -> Binding<Bool> {
        Binding(
            get: { collapsed.contains(id) == false },
            set: { isExpanded in
                if isExpanded {
                    collapsed.remove(id)
                } else {
                    collapsed.insert(id)
                }
            }
        )
    }

    private func open(_ reference: ReferencesModel.Reference) {
        selection = reference.id
        controller.openDocument(
            at: reference.url,
            line: reference.line,
            column: reference.column,
            length: reference.length
        )
    }
}

private struct GroupRow: View {
    let group: ReferencesModel.Group
    let size: NavigatorSize

    private var folder: String {
        let path = (group.relativePath as NSString).deletingLastPathComponent
        return path
    }

    var body: some View {
        HStack(spacing: 6) {
            FileIconView(spec: FileIcon.spec(for: group.url, isDirectory: false), size: size.fontSize)
                .frame(width: size.iconSize, height: size.iconSize)

            VStack(alignment: .leading, spacing: 1) {
                Text((group.relativePath as NSString).lastPathComponent)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)

                if folder.isEmpty == false {
                    Text(folder)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer(minLength: 0)

            Text("\(group.references.count)")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .help(group.url.path)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((group.relativePath as NSString).lastPathComponent)
        .accessibilityValue("\(group.references.count) \(group.references.count == 1 ? "reference" : "references")")
        .accessibilityIdentifier("references.file.\(group.relativePath)")
    }
}

private struct ReferenceRow: View {
    let reference: ReferencesModel.Reference
    let size: NavigatorSize
    let open: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("\(reference.line):\(reference.column)")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(minWidth: 44, alignment: .trailing)

            preview
                .font(.system(size: 12))
                .lineLimit(1)
                .truncationMode(.tail)

            if reference.isDefinition {
                Text("Definition")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .layoutPriority(1)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .help(reference.source)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Line \(reference.line), \(reference.source)")
        .accessibilityIdentifier("references.row.\(reference.relativePath).\(reference.line).\(reference.column)")
    }

    private var preview: Text {
        Text(prefixText)
            + Text(reference.symbol)
                .foregroundColor(.accentColor)
                .bold()
            + Text(suffixText)
    }

    private var prefixText: String {
        let maximum = 28
        guard reference.prefix.count > maximum else { return reference.prefix }
        return "…" + String(reference.prefix.suffix(maximum))
    }

    private var suffixText: String {
        let maximum = 60
        guard reference.suffix.count > maximum else { return reference.suffix }
        return String(reference.suffix.prefix(maximum)) + "…"
    }
}
