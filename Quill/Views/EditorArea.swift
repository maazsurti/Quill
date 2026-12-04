import SwiftUI

struct EditorArea: View {
    @Bindable var controller: WorkspaceController

    private static let tabStripHeight: CGFloat = 28

    private var showsTabStrip: Bool {
        !controller.documents.isEmpty || controller.isFinderPresented
    }

    var body: some View {
        GeometryReader { proxy in
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea(edges: .top)
                .transformEnvironment(\.editorEdgeInsets) { insets in
                    insets.top = proxy.safeAreaInsets.top + (showsTabStrip ? Self.tabStripHeight : 0)
                }
                .safeAreaInset(edge: .top, spacing: 0) {
                    if showsTabStrip {
                        TabStrip(controller: controller)
                            .layoutMetric("editor.tabStrip")
                    }
                }
        }
    }

    @ViewBuilder
    private var content: some View {
        if controller.isFinderPresented, let finder = controller.finder {
            FileFinderView(controller: controller, finder: finder)
        } else if let document = controller.activeDocument {
            if document.isReadable {
                CodeEditorView(
                    document: document,
                    probe: controller.editorProbe,
                    goToLineRequest: controller.goToLineRequest,
                    toggleCommentRequest: controller.toggleCommentRequest,
                    quickHelpRequest: controller.quickHelpRequest,
                    jumpToDefinitionRequest: controller.jumpToDefinitionRequest,
                    diagnostics: diagnostics(for: document),
                    languageServer: controller.languageServer,
                    openDocument: { url, line, column in
                        controller.openDocument(at: url, line: line, column: column)
                    }
                )
            } else {
                PaneEmptyState(
                    title: "Can't open this file in Quill.",
                    systemImage: "doc.questionmark"
                )
            }
        } else {
            PaneEmptyState(
                title: "No File Open",
                systemImage: "doc",
                message: "Pick a file in the sidebar."
            )
        }
    }
}

private extension EditorArea {
    func diagnostics(for document: OpenDocument) -> [Diagnostic] {
        let url = document.url.standardizedFileURL
        return controller.diagnostics.filter { $0.fileURL?.standardizedFileURL == url }
    }
}

private struct TabStrip: View {
    @Bindable var controller: WorkspaceController

    private static let finderID = "quill.tab.finder"

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                GlassEffectContainer(spacing: 0) {
                    HStack(spacing: 0) {
                        NavigationButtons(controller: controller)

                        if controller.isFinderPresented {
                            FinderTabItem(onClose: { controller.dismissFinder() })
                                .fixedSize(horizontal: true, vertical: false)
                                .id(Self.finderID)
                        }

                        ForEach(controller.documents) { document in
                            TabItem(
                                controller: controller,
                                document: document,
                                isActive: !controller.isFinderPresented && controller.activeDocumentID == document.url,
                                menu: controller.tabMenu(for: document),
                                onSelect: { controller.activeDocumentID = document.url },
                                onClose: { controller.requestClose(document) }
                            )
                            .fixedSize(horizontal: true, vertical: false)
                            .id(document.url)
                        }
                    }
                    .onAppear { scroll(proxy) }
                }
            }
            .scrollIndicators(.hidden)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onChange(of: controller.activeDocumentID) { _, _ in scroll(proxy) }
            .onChange(of: controller.isFinderPresented) { _, _ in scroll(proxy) }
            .contextMenu {
                let menu = controller.tabStripMenu
                Button(TabMenuAction.closeAll.title) {
                    controller.closeAllDocuments()
                }
                .disabled(menu.item(.closeAll)?.isEnabled != true)

                Divider()

                Button(TabMenuAction.reopenClosed.title) {
                    controller.reopenClosedTab()
                }
                .disabled(menu.item(.reopenClosed)?.isEnabled != true)
            }
        }
        .clipped()
        .frame(height: 28)
        .background(EffectView(.headerView))
    }

    private func scroll(_ proxy: ScrollViewProxy) {
        let anchor: AnyHashable? = controller.isFinderPresented
            ? AnyHashable(Self.finderID)
            : controller.activeDocumentID.map { AnyHashable($0) }
        guard let anchor else { return }
        withAnimation(.easeOut(duration: 0.15)) {
            proxy.scrollTo(anchor)
        }
    }
}

private struct TabItem: View {
    @Bindable var controller: WorkspaceController
    let document: OpenDocument
    let isActive: Bool
    let menu: TabMenu
    let onSelect: () -> Void
    let onClose: () -> Void

    @State private var isHovering = false

    private var icon: FileIconSpec {
        FileIcon.spec(for: document.url, isDirectory: false)
    }

    private var isPinned: Bool {
        controller.isPinned(document)
    }

    var body: some View {
        TabChrome {
            if isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(isActive ? .primary : .secondary)
                    .frame(width: 16, height: 16)
                    .accessibilityLabel("Pinned")
                    .accessibilityIdentifier("tab.pinned")
            } else {
                FileIconView(spec: icon, size: 11)
                    .frame(width: 16, height: 16)
            }

            Text(document.name)
                .font(.system(size: 11, weight: isActive ? .medium : .regular))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(minWidth: 100, maxWidth: 240, alignment: .leading)
                .foregroundStyle(isActive ? .primary : (isHovering ? .secondary : .tertiary))

            if document.isDirty {
                Circle()
                    .fill(Color.secondary)
                    .frame(width: 6, height: 6)
                    .layoutMetric("editor.tab.dirty")
                    .accessibilityLabel("Unsaved changes")
            }

            closeControl
        }
        .glassEffect(isActive ? .regular.interactive() : .identity, in: .rect(cornerRadius: 6))
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .onHover { isHovering = $0 }
        .contextMenu {
            ForEach(menu.items, id: \.self) { item in
                if let item {
                    Button(item.action.title) {
                        controller.perform(item.action, on: document)
                    }
                    .disabled(!item.isEnabled)
                } else {
                    Divider()
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(document.name)
        .accessibilityIdentifier("editor.tab")
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
        .help(document.url.path)
    }

    @ViewBuilder
    private var closeControl: some View {
        if isPinned {
            Color.clear
                .frame(width: 13, height: 13)
                .accessibilityHidden(true)
        } else if isHovering || isActive {
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .frame(width: 13, height: 13)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Close \(document.name)")
            .accessibilityLabel("Close \(document.name)")
            .accessibilityIdentifier("tab.close")
        } else {
            Color.clear
                .frame(width: 13, height: 13)
                .accessibilityHidden(true)
        }
    }
}

private struct TabChrome<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 6) {
            content
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .frame(maxHeight: .infinity)
    }
}

private struct FinderTabItem: View {
    let onClose: () -> Void

    @State private var isHovering = false

    var body: some View {
        TabChrome {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 14, height: 14)
                    .accessibilityHidden(true)

                Text("Open Quickly")
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .foregroundStyle(.primary)

                if isHovering {
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 8, weight: .bold))
                            .frame(width: 13, height: 13)
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Close Open Quickly")
                    .accessibilityLabel("Close Open Quickly")
                    .accessibilityIdentifier("tab.close")
                } else {
                    Color.clear
                        .frame(width: 13, height: 13)
                        .accessibilityHidden(true)
                }
            }
        }
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 6))
        .onHover { isHovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Open Quickly")
        .help("Open Quickly")
    }
}
