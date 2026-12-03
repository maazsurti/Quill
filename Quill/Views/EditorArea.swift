import SwiftUI

struct EditorArea: View {
    @Bindable var controller: WorkspaceController

    var body: some View {
        VStack(spacing: 0) {
            if !controller.documents.isEmpty || controller.isFinderPresented {
                TabStrip(controller: controller)
                    .layoutMetric("editor.tabStrip")
                Divider()
            }

            if controller.isFinderPresented, let finder = controller.finder {
                FileFinderView(controller: controller, finder: finder)
            } else if let document = controller.activeDocument {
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
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                if controller.isFinderPresented {
                    FinderTabItem(onClose: { controller.dismissFinder() })
                        .fixedSize(horizontal: true, vertical: false)
                }

                ForEach(controller.documents) { document in
                    TabItem(
                        document: document,
                        isActive: !controller.isFinderPresented && controller.activeDocumentID == document.url,
                        onSelect: { controller.activeDocumentID = document.url },
                        onClose: { controller.requestClose(document) }
                    )
                    .fixedSize(horizontal: true, vertical: false)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 28)
        .background(.bar, ignoresSafeAreaEdges: [])
    }
}

private struct TabItem: View {
    let document: OpenDocument
    let isActive: Bool
    let onSelect: () -> Void
    let onClose: () -> Void

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 5) {
            Text(document.name)
                .font(.system(size: 11))
                .lineLimit(1)
                .foregroundStyle(isActive ? .primary : .secondary)

            ZStack {
                if document.isDirty && !isHovering {
                    Circle()
                        .fill(.secondary)
                        .frame(width: 6, height: 6)
                } else if isHovering {
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 8, weight: .bold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
            }
            .frame(width: 12, height: 12)
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(Color.primary.opacity(0.12))
                .frame(width: 1)
                .frame(maxHeight: .infinity)
        }
        .background(isActive ? Color.primary.opacity(0.14) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .onHover { isHovering = $0 }
        .help(document.url.path)
    }
}

private struct FinderTabItem: View {
    let onClose: () -> Void

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 9))
                .foregroundStyle(.secondary)

            Text("Open Quickly")
                .font(.system(size: 11))

            ZStack {
                if isHovering {
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 8, weight: .bold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
            }
            .frame(width: 12, height: 12)
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(Color.primary.opacity(0.12))
                .frame(width: 1)
                .frame(maxHeight: .infinity)
        }
        .background(Color.primary.opacity(0.14))
        .onHover { isHovering = $0 }
    }
}
