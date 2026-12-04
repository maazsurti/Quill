import SwiftUI

struct EditorArea: View {
    @Bindable var controller: WorkspaceController

    var body: some View {
        VStack(spacing: 0) {
            if !controller.documents.isEmpty || controller.isFinderPresented {
                TabStrip(controller: controller)
                    .layoutMetric("editor.tabStrip")
            }

            if controller.isFinderPresented, let finder = controller.finder {
                FileFinderView(controller: controller, finder: finder)
            } else if let document = controller.activeDocument {
                if document.isReadable {
                    CodeEditorView(
                        document: document,
                        goToLineRequest: controller.goToLineRequest,
                        toggleCommentRequest: controller.toggleCommentRequest,
                        quickHelpRequest: controller.quickHelpRequest,
                        diagnostics: diagnostics(for: document),
                        languageServer: controller.languageServer,
                        openDocument: { url, line, column in
                            controller.openDocument(at: url, line: line, column: column)
                        }
                    )
                } else {
                    ContentUnavailableView {
                        Label("Can't open this file in Quill.", systemImage: "doc.questionmark")
                    }
                }
            } else {
                ContentUnavailableView(
                    "No File Open",
                    systemImage: "doc",
                    description: Text("Pick a file in the sidebar.")
                )
            }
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

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 1) {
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
                .padding(.horizontal, 1)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: controller.activeDocumentID) { _, _ in scroll(proxy) }
            .onChange(of: controller.isFinderPresented) { _, _ in scroll(proxy) }
            .scrollEdgeEffectHidden(true, for: .all)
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
    }

    private static let finderID = "quill.tab.finder"

    private func scroll(_ proxy: ScrollViewProxy) {
        let anchor: AnyHashable? = controller.isFinderPresented
            ? AnyHashable(Self.finderID)
            : controller.activeDocumentID.map { AnyHashable($0) }
        guard let anchor else { return }
        withAnimation(.easeOut(duration: 0.15)) {
            proxy.scrollTo(anchor, anchor: .center)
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
    @State private var isHoveringClose = false

    private var icon: FileIconSpec {
        FileIcon.spec(for: document.url, isDirectory: false)
    }

    private var isPinned: Bool {
        controller.isPinned(document)
    }

    var body: some View {
        TabChrome(isActive: isActive, isHovering: isHovering, leadingSeparator: !isActive) {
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
                .frame(maxWidth: 240, alignment: .leading)
                .foregroundStyle(isActive ? .primary : .secondary)

            if document.isDirty {
                Circle()
                    .fill(Color.secondary)
                    .frame(width: 6, height: 6)
                    .layoutMetric("editor.tab.dirty")
                    .accessibilityLabel("Unsaved changes")
            }

            closeControl
        }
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
                    .background(
                        Color.primary.opacity(isHoveringClose ? 0.16 : 0),
                        in: .rect(cornerRadius: 3)
                    )
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .onHover { isHoveringClose = $0 }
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
    let isActive: Bool
    let isHovering: Bool
    let leadingSeparator: Bool
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 6) {
            content
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .frame(maxHeight: .infinity)
        .background(TabItemBackground(isActive: isActive, isHovering: isHovering))
        .overlay(alignment: .leading) {
            if leadingSeparator {
                Rectangle()
                    .fill(Color(nsColor: .separatorColor).opacity(0.6))
                    .frame(width: 1, height: 12)
            }
        }
        .overlay(alignment: .bottom) {
            if isActive {
                Rectangle()
                    .fill(Color.accentColor)
                    .frame(height: 1)
            }
        }
    }
}

private struct TabItemBackground: View {
    let isActive: Bool
    let isHovering: Bool
    var body: some View {
        ZStack {
            if isActive {
                Color(nsColor: .textBackgroundColor)
            } else if isHovering {
                Color.primary.opacity(0.05)
            }
        }
    }
}

private struct FinderTabItem: View {
    let onClose: () -> Void

    @State private var isHovering = false
    @State private var isHoveringClose = false

    var body: some View {
        TabChrome(isActive: true, isHovering: isHovering, leadingSeparator: false) {
            HStack(spacing: 5) {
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
                            .background(
                                Color.primary.opacity(isHoveringClose ? 0.16 : 0),
                                in: .rect(cornerRadius: 3)
                            )
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .onHover { isHoveringClose = $0 }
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
        .onHover { isHovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Open Quickly")
        .help("Open Quickly")
    }
}
