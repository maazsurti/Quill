import SwiftUI

struct InspectorPane: View {
    @Bindable var controller: WorkspaceController

    var body: some View {
        VStack(spacing: 0) {
            header

            switch controller.inspectorTab {
            case .references:
                ReferencesPane(controller: controller)
                    .accessibilityIdentifier("inspector.references")
            }
        }
        .background(Color(nsColor: .windowBackgroundColor), ignoresSafeAreaEdges: [])
        .accessibilityIdentifier("inspector.pane")
    }

    private var header: some View {
        HStack(spacing: 16) {
            HStack(spacing: 16) {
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
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("inspector.tabs")

            Spacer(minLength: 0)

            Button {
                controller.isInspectorVisible = false
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
            .help("Hide the inspector")
            .accessibilityLabel("Hide the inspector")
            .accessibilityIdentifier("inspector.close")
        }
        .padding(.horizontal, 12)
        .frame(height: 28)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color(nsColor: .separatorColor))
                .frame(height: 1)
        }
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
                .labelStyle(.titleAndIcon)
                .font(.system(size: 11.5, weight: .medium))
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
import SwiftUI

struct ReferencesPane: View {
    let controller: WorkspaceController

    @AppStorage(NavigatorSize.storageKey) private var sidebarFontSize: Double = NavigatorSize.defaultSize
    @State private var collapsed: Set<String> = []

    private var references: ReferencesModel {
        controller.references
    }

    private var navigatorSize: NavigatorSize {
        NavigatorSize(fontSize: NavigatorSize.clamp(sidebarFontSize))
    }

    var body: some View {
        VStack(spacing: 0) {
            if references.symbol.isEmpty == false {
                header
            }

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text(references.symbol)
                .font(.system(size: navigatorSize.fontSize, weight: .semibold, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: 0)

            Text("\(references.count)")
                .font(.system(size: navigatorSize.headerFontSize))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.horizontal, 8)
        .frame(height: navigatorSize.rowHeight)
        .help(references.symbol)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("references.header")
    }

    @ViewBuilder
    private var content: some View {
        switch references.phase {
        case .idle:
            PaneEmptyState(
                title: "Find References",
                systemImage: "text.magnifyingglass",
                message: "Place the caret on a symbol, then choose Find > Find Selected Symbol in Workspace."
            )
            .accessibilityIdentifier("references.idle")
        case .loading:
            VStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 32, weight: .regular))
                    .foregroundStyle(.tertiary)
                Text("Finding References…")
                    .font(.system(size: navigatorSize.fontSize))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("references.loading")
        case .empty:
            PaneEmptyState(title: "No References", systemImage: "text.magnifyingglass")
                .accessibilityIdentifier("references.empty")
        case .results:
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(references.groups) { group in
                        GroupHeader(
                            group: group,
                            size: navigatorSize,
                            expanded: collapsed.contains(group.id) == false,
                            toggle: { toggle(group.id) }
                        )

                        if collapsed.contains(group.id) == false {
                            ForEach(group.references) { reference in
                                ReferenceRow(
                                    reference: reference,
                                    size: navigatorSize,
                                    open: { open(reference) }
                                )
                            }
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
            }
            .scrollEdgeEffectStyle(.automatic, for: .top)
            .accessibilityIdentifier("references.results")
        }
    }

    private func toggle(_ id: String) {
        if collapsed.contains(id) {
            collapsed.remove(id)
        } else {
            collapsed.insert(id)
        }
    }

    private func open(_ reference: ReferencesModel.Reference) {
        controller.openDocument(
            at: reference.url,
            line: reference.line,
            column: reference.column,
            length: reference.length
        )
    }
}

private struct GroupHeader: View {
    let group: ReferencesModel.Group
    let size: NavigatorSize
    let expanded: Bool
    let toggle: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: expanded ? "chevron.down" : "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 10)

            FileIconView(spec: FileIcon.spec(for: group.url, isDirectory: false), size: size.fontSize)
                .frame(width: size.iconSize, height: size.iconSize)

            Text(group.relativePath)
                .font(.system(size: size.fontSize))
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: 0)

            Text("\(group.references.count)")
                .font(.system(size: size.headerFontSize))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .frame(height: size.rowHeight)
        .contentShape(Rectangle())
        .onTapGesture(perform: toggle)
        .help(group.url.path)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(group.relativePath)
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
            Text("\(reference.line)")
                .font(.system(size: size.fontSize - 1, design: .monospaced))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(minWidth: 18, alignment: .trailing)

            sourceText
                .font(.system(size: size.fontSize - 1, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .frame(height: size.rowHeight)
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .help(reference.source)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Line \(reference.line), \(reference.source)")
        .accessibilityIdentifier("references.row.\(reference.relativePath).\(reference.line)")
    }

    private var sourceText: Text {
        Text(reference.prefix)
            + Text(reference.symbol)
                .foregroundColor(.accentColor)
                .bold()
            + Text(reference.suffix)
    }
}
