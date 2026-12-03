import SwiftUI

struct EditorArea: View {
    @Bindable var controller: WorkspaceController

    var body: some View {
        VStack(spacing: 0) {
            if !controller.documents.isEmpty {
                TabStrip(controller: controller)
                    .layoutMetric("editor.tabStrip")
            }

            if let document = controller.activeDocument {
                if document.isReadable {
                    CodeEditorView(
                        document: document,
                        goToLineRequest: controller.goToLineRequest,
                        toggleCommentRequest: controller.toggleCommentRequest,
                        diagnostics: diagnostics(for: document)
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
                    ForEach(controller.documents) { document in
                        TabItem(
                            document: document,
                            isActive: controller.activeDocumentID == document.url,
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
            .onChange(of: controller.activeDocumentID) { _, id in
                guard let id else { return }
                withAnimation(.easeOut(duration: 0.15)) {
                    proxy.scrollTo(id, anchor: .center)
                }
            }
        }
        .frame(height: 28)
        .background(TabStripBackground())
    }
}

private struct TabStripBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Rectangle()
            .fill(colorScheme == .dark ? Color.white.opacity(0.03) : Color.black.opacity(0.035))
    }
}

private struct TabItem: View {
    let document: OpenDocument
    let isActive: Bool
    let onSelect: () -> Void
    let onClose: () -> Void

    @State private var isHovering = false
    @State private var isHoveringClose = false

    private var icon: FileIconSpec {
        FileIcon.spec(for: document.url, isDirectory: false)
    }

    var body: some View {
        HStack(spacing: 5) {
            FileIconView(spec: icon, size: 11)

            Text(document.name)
                .font(.system(size: 11, weight: isActive ? .medium : .regular))
                .lineLimit(1)
                .truncationMode(.middle)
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
        .padding(.leading, 9)
        .padding(.trailing, 5)
        .frame(height: 28)
        .frame(maxHeight: .infinity)
        .background(TabItemBackground(isActive: isActive, isHovering: isHovering))
        .overlay(alignment: .leading) {
            if !isActive {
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
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .onHover { isHovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(document.name)
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
        .help(document.url.path)
    }

    @ViewBuilder
    private var closeControl: some View {
        if isHovering || isActive {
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
