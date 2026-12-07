import SwiftUI

struct EditorArea: View {
    @Bindable var controller: WorkspaceController

    private var showsTabStrip: Bool {
        !controller.documents.isEmpty || controller.isFinderPresented
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .safeAreaInset(edge: .top, spacing: 0) {
                if showsTabStrip {
                    TabStrip(controller: controller)
                        .layoutMetric("editor.tabStrip")
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        if controller.isFinderPresented, let finder = controller.finder {
            FileFinderView(controller: controller, finder: finder)
        } else if let document = controller.activeDocument {
            if document.kind == .project {
                if let model = controller.projectEditor {
                    ProjectEditorView(model: model)
                } else {
                    PaneEmptyState(title: "No Project Open", systemImage: "shippingbox")
                }
            } else if document.isReadable {
                CodeEditorView(
                    document: document,
                    probe: controller.editorProbe,
                    goToLineRequest: controller.goToLineRequest,
                    toggleCommentRequest: controller.toggleCommentRequest,
                    quickHelpRequest: controller.quickHelpRequest,
                    jumpToDefinitionRequest: controller.jumpToDefinitionRequest,
                    findReferencesRequest: controller.findReferencesRequest,
                    diagnostics: diagnostics(for: document),
                    languageServer: controller.languageServer,
                    openDocument: { url, line, column, text in
                        controller.openDocument(at: url, line: line, column: column, text: text)
                    },
                    showsAuthors: controller.showAuthors,
                    blameRequest: controller.blameRequest,
                    repoRoot: controller.repoRoot,
                    showCommit: { id in controller.showCommit(id) },
                    findReferences: { document, position, symbol in
                        controller.findReferences(document: document, position: position, symbol: symbol)
                    },
                    findReferencesAction: { controller.requestFindReferences() },
                    documentChanged: { controller.documentTextDidChange($0) }
                )
                .id(document.url)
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
    @Namespace private var glassNamespace

    private static let finderID = "quill.tab.finder"
    private static let minimumTabWidth: CGFloat = 110
    private static let barHeight: CGFloat = 30
    private static let inset: CGFloat = 2

    private var tabCount: Int {
        controller.documents.count + (controller.isFinderPresented ? 1 : 0)
    }

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                NavigationButtons(controller: controller)
                    .glassEffect(.regular, in: .capsule)

                GeometryReader { geometry in
                    let width = max(
                        Self.minimumTabWidth,
                        (geometry.size.width - Self.inset * 2) / CGFloat(max(1, tabCount))
                    )
                    ScrollViewReader { proxy in
                        ScrollView(.horizontal) {
                            HStack(spacing: 0) {
                                if controller.isFinderPresented {
                                    FinderTabItem(
                                        namespace: glassNamespace,
                                        onClose: { controller.dismissFinder() }
                                    )
                                    .frame(width: width)
                                    .id(Self.finderID)
                                }

                                ForEach(controller.documents) { document in
                                    TabItem(
                                        controller: controller,
                                        document: document,
                                        isActive: !controller.isFinderPresented
                                            && controller.activeDocumentID == document.url,
                                        menu: controller.tabMenu(for: document),
                                        namespace: glassNamespace,
                                        onSelect: {
                                            withAnimation(.easeInOut(duration: 0.2)) {
                                                controller.activeDocumentID = document.url
                                            }
                                        },
                                        onClose: { controller.requestClose(document) }
                                    )
                                    .frame(width: width)
                                    .id(document.url)
                                }
                            }
                            .padding(Self.inset)
                            .frame(height: Self.barHeight, alignment: .center)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .glassEffect(.regular, in: .capsule)
                            .animation(.easeInOut(duration: 0.2), value: controller.activeDocumentID)
                            .onAppear { scroll(proxy) }
                        }
                        .scrollIndicators(.hidden)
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
                }
                .clipShape(Capsule())

                Button {
                    controller.openFinder()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .medium))
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .frame(width: 30, height: 30)
                .help("New Tab")
                .accessibilityLabel("New Tab")
                .accessibilityIdentifier("editor.newTab")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
        }
        .frame(height: 36)
        .clipped()
        .accessibilityIdentifier("editor.tabStrip")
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
    let namespace: Namespace.ID
    let onSelect: () -> Void
    let onClose: () -> Void

    @State private var isHovering = false

    private var isPinned: Bool {
        controller.isPinned(document)
    }

    private var glassID: String {
        "tab.\(document.url.path)"
    }

    var body: some View {
        ZStack {
            Text(document.name)
                .font(.system(size: 12, weight: isActive ? .medium : .regular))
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(isActive ? .primary : .secondary)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.horizontal, 24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .glassEffect(isActive ? .regular.interactive() : .identity, in: ConcentricRectangle())
                .glassEffectID(glassID, in: namespace)

            HStack {
                leadingIndicator
                Spacer(minLength: 0)
            }
            .padding(.leading, 5)
        }
        .containerShape(Capsule())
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
        .accessibilityElement(children: .contain)
        .accessibilityLabel(document.name)
        .accessibilityIdentifier("editor.tab")
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
        .help(document.url.path)
    }

    @ViewBuilder
    private var leadingIndicator: some View {
        if isPinned {
            Image(systemName: "pin.fill")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(isActive ? .primary : .secondary)
                .frame(width: 16, height: 16)
                .allowsHitTesting(false)
                .accessibilityLabel("Pinned")
                .accessibilityIdentifier("tab.pinned")
        } else if isHovering {
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .medium))
                    .frame(width: 16, height: 16)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Close \(document.name)")
            .accessibilityLabel("Close \(document.name)")
            .accessibilityIdentifier("tab.close.\(FileTree.relativePath(from: controller.rootURL, to: document.url)).of.\(controller.documents.count)")
        } else if document.isDirty {
            Circle()
                .fill(Color.secondary)
                .frame(width: 6, height: 6)
                .frame(width: 16, height: 16)
                .allowsHitTesting(false)
                .layoutMetric("editor.tab.dirty")
                .accessibilityLabel("Unsaved changes")
        }
    }
}

private struct FinderTabItem: View {
    let namespace: Namespace.ID
    let onClose: () -> Void

    @State private var isHovering = false

    var body: some View {
        ZStack {
            Text("Open Quickly")
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.horizontal, 24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .glassEffect(.regular.interactive(), in: ConcentricRectangle())
                .glassEffectID("tab.quill.tab.finder", in: namespace)

            HStack {
                Group {
                    if isHovering {
                        Button(action: onClose) {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .medium))
                                .frame(width: 16, height: 16)
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .help("Close Open Quickly")
                        .accessibilityLabel("Close Open Quickly")
                    } else {
                        Spacer()
                            .frame(width: 16, height: 16)
                    }
                }
                .padding(.leading, 5)
                Spacer(minLength: 0)
            }
        }
        .containerShape(Capsule())
        .onHover { isHovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Open Quickly")
        .help("Open Quickly")
    }
}
