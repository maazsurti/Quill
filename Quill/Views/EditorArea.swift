import Combine
import SwiftUI
import UniformTypeIdentifiers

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

    @State private var draggingID: URL?
    @State private var simulatedHoverID: String?
    @State private var metrics = TabScrollMetrics(offset: 0, contentWidth: 0, viewportWidth: 0)
    @State private var tabWidths: [String: CGFloat] = [:]

    private static let finderID = URL(string: "quill://tab/finder")!
    private static let minimumTabWidth: CGFloat = 110
    private static let maximumTabWidth: CGFloat = 220
    private static let tabHeight: CGFloat = 28
    private static let tabSpacing: CGFloat = 6
    private static let stripInset: CGFloat = 8
    private static let verticalInset: CGFloat = 6
    private static let chevronWidth: CGFloat = 22
    private static let plusWidth: CGFloat = 24

    private var tabCount: Int {
        controller.documents.count + (controller.isFinderPresented ? 1 : 0)
    }

    private var contentWidth: CGFloat {
        let ids = (controller.isFinderPresented ? ["tab.quill.tab.finder"] : [])
            + controller.documents.map { "tab.\($0.url.path)" }
        let widths = ids.compactMap { tabWidths[$0] }
        guard !ids.isEmpty, widths.count == ids.count else { return 0 }
        return widths.reduce(0, +) + Self.tabSpacing * CGFloat(ids.count - 1)
    }

    private var overflows: Bool {
        metrics.viewportWidth > 0 && contentWidth > metrics.viewportWidth + 1
    }

    var body: some View {
        GlassEffectContainer(spacing: Self.tabSpacing) {
            HStack(spacing: Self.tabSpacing) {
                NavigationButtons(controller: controller)
                    .glassEffect(.regular.interactive(), in: .capsule)

                ScrollViewReader { proxy in
                    HStack(spacing: Self.tabSpacing) {
                        chevron(proxy, forward: false)
                            .opacity(overflows ? 1 : 0)
                            .allowsHitTesting(overflows)

                        tabs(proxy: proxy)
                            .frame(maxWidth: .infinity)

                        chevron(proxy, forward: true)
                            .opacity(overflows ? 1 : 0)
                            .allowsHitTesting(overflows)
                    }
                }

                Button {
                    controller.openFinder()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 14, weight: .regular))
                        .frame(width: Self.plusWidth, height: Self.plusWidth)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .capsule)
                .help("New Tab")
                .accessibilityLabel("New Tab")
                .accessibilityIdentifier("editor.newTab")
            }
            .padding(.horizontal, Self.stripInset)
            .padding(.vertical, Self.verticalInset)
        }
        .frame(height: Self.tabHeight + Self.verticalInset * 2)
        .accessibilityIdentifier("editor.tabStrip")
        .onReceive(DistributedNotificationCenter.default().publisher(for: Notification.Name("Quill.e2e.tabHover"))) { notification in
            simulatedHoverID = notification.userInfo?["id"] as? String
        }
    }

    private func tabs(proxy: ScrollViewProxy) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: Self.tabSpacing) {
                if controller.isFinderPresented {
                    FinderTabItem(
                        namespace: glassNamespace,
                        simulatedHover: simulatedHoverID == "tab.quill.tab.finder",
                        onClose: { controller.dismissFinder() }
                    )
                    .frame(minWidth: Self.minimumTabWidth, maxWidth: Self.maximumTabWidth)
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
                        draggingID: $draggingID,
                        simulatedHover: simulatedHoverID == "tab.\(document.url.path)",
                        onSelect: {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                controller.activeDocumentID = document.url
                            }
                        },
                        onClose: { controller.requestClose(document) }
                    )
                    .frame(minWidth: Self.minimumTabWidth, maxWidth: Self.maximumTabWidth)
                    .id(document.url)
                }
            }
            .frame(height: Self.tabHeight)
            .animation(.snappy(duration: 0.22), value: controller.documents.map(\.url))
            .animation(.snappy(duration: 0.25), value: controller.activeDocumentID)
        }
        .scrollIndicators(.hidden)
        .clipped()
        .onPreferenceChange(TabWidthKey.self) { tabWidths = $0 }
        .onScrollGeometryChange(for: TabScrollMetrics.self) { geometry in
            TabScrollMetrics(
                offset: geometry.contentOffset.x,
                contentWidth: geometry.contentSize.width,
                viewportWidth: geometry.containerSize.width
            )
        } action: { _, newValue in
            metrics = newValue
        }
        .onAppear { scroll(proxy) }
        .onChange(of: controller.activeDocumentID) { _, _ in scroll(proxy) }
        .onChange(of: controller.isFinderPresented) { _, _ in scroll(proxy) }
        .onDrop(of: [.text], delegate: TabStripDropDelegate(controller: controller, draggingID: $draggingID))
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

    private func chevron(_ proxy: ScrollViewProxy, forward: Bool) -> some View {
        Button {
            scroll(proxy, forward: forward)
        } label: {
            Image(systemName: forward ? "chevron.right" : "chevron.left")
                .font(.system(size: 11, weight: .semibold))
                .frame(width: Self.chevronWidth, height: Self.tabHeight)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .disabled(isAtEnd(forward: forward))
        .help(forward ? "Scroll Tabs Right" : "Scroll Tabs Left")
        .accessibilityLabel(forward ? "Scroll Tabs Right" : "Scroll Tabs Left")
    }

    private func isAtEnd(forward: Bool) -> Bool {
        let limit = metrics.contentWidth - metrics.viewportWidth
        guard limit > 1 else { return true }
        return forward ? metrics.offset >= limit - 1 : metrics.offset <= 1
    }

    private func scroll(_ proxy: ScrollViewProxy, forward: Bool) {
        let step = Self.minimumTabWidth + Self.tabSpacing
        let start = Int((metrics.offset / step).rounded())
        let target = max(0, min(tabCount - 1, start + (forward ? 3 : -3)))
        guard let id = tabID(at: target) else { return }
        withAnimation(.easeOut(duration: 0.2)) {
            proxy.scrollTo(id, anchor: .leading)
        }
    }

    private func tabID(at index: Int) -> AnyHashable? {
        if controller.isFinderPresented {
            if index == 0 { return AnyHashable(Self.finderID) }
            return controller.documents.indices.contains(index - 1)
                ? AnyHashable(controller.documents[index - 1].url)
                : nil
        }
        return controller.documents.indices.contains(index)
            ? AnyHashable(controller.documents[index].url)
            : nil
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

private struct TabWidthKey: PreferenceKey {
    static let defaultValue: [String: CGFloat] = [:]

    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) {
        value.merge(nextValue()) { _, new in new }
    }
}

private struct TabScrollMetrics: Equatable {
    var offset: CGFloat
    var contentWidth: CGFloat
    var viewportWidth: CGFloat
}

private struct TabItem: View {
    @Bindable var controller: WorkspaceController
    let document: OpenDocument
    let isActive: Bool
    let menu: TabMenu
    let namespace: Namespace.ID
    @Binding var draggingID: URL?
    let simulatedHover: Bool
    let onSelect: () -> Void
    let onClose: () -> Void

    @State private var isHovering = false

    private var isPinned: Bool {
        controller.isPinned(document)
    }

    private var glassID: String {
        "tab.\(document.url.path)"
    }

    private var showsClose: Bool {
        isHovering || simulatedHover
    }

    private var showsGlass: Bool {
        isActive || showsClose
    }

    var body: some View {
        ZStack {
            Text(document.name)
                .font(.system(size: 12, weight: isActive ? .medium : .regular))
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(showsGlass ? .primary : .secondary)
                .padding(.horizontal, 26)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack(spacing: 0) {
                leadingIndicator
                Spacer(minLength: 0)
                closeIndicator
            }
            .padding(.horizontal, 6)
        }
        .frame(height: 28)
        .glassEffect(showsGlass ? .regular.interactive() : .identity, in: .capsule)
        .glassEffectID(glassID, in: namespace)
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .onHover { isHovering = $0 }
        .onDrag {
            draggingID = document.url
            return NSItemProvider(object: document.url.absoluteString as NSString)
        }
        .onDrop(
            of: [.text],
            delegate: TabDropDelegate(target: document, controller: controller, draggingID: $draggingID)
        )
        .background {
            MiddleClickView(action: onClose)
        }
        .background {
            GeometryReader { geometry in
                Color.clear.preference(key: TabWidthKey.self, value: [glassID: geometry.size.width])
            }
        }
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
                .foregroundStyle(showsGlass ? .primary : .secondary)
                .frame(width: 16, height: 16)
                .allowsHitTesting(false)
                .accessibilityLabel("Pinned")
                .accessibilityIdentifier("tab.pinned")
        } else if document.isDirty {
            Circle()
                .fill(Color.secondary)
                .frame(width: 6, height: 6)
                .frame(width: 16, height: 16)
                .allowsHitTesting(false)
                .layoutMetric("editor.tab.dirty")
                .accessibilityLabel("Unsaved changes")
        } else {
            Color.clear
                .frame(width: 16, height: 16)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private var closeIndicator: some View {
        if isPinned {
            Color.clear
                .frame(width: 16, height: 16)
                .allowsHitTesting(false)
        } else {
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .medium))
                    .frame(width: 16, height: 16)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .opacity(showsClose ? 1 : 0)
            .allowsHitTesting(showsClose)
            .accessibilityHidden(!showsClose)
            .help("Close \(document.name)")
            .accessibilityLabel("Close \(document.name)")
            .accessibilityIdentifier("tab.close.\(FileTree.relativePath(from: controller.rootURL, to: document.url)).of.\(controller.documents.count)")
        }
    }
}

private struct FinderTabItem: View {
    let namespace: Namespace.ID
    let simulatedHover: Bool
    let onClose: () -> Void

    @State private var isHovering = false

    var body: some View {
        ZStack {
            Text("Open Quickly")
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(.primary)
                .padding(.horizontal, 26)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack(spacing: 0) {
                Color.clear
                    .frame(width: 16, height: 16)
                Spacer(minLength: 0)
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .medium))
                        .frame(width: 16, height: 16)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .opacity(isHovering || simulatedHover ? 1 : 0)
                .allowsHitTesting(isHovering || simulatedHover)
                .accessibilityHidden(!isHovering && !simulatedHover)
                .help("Close Open Quickly")
                .accessibilityLabel("Close Open Quickly")
            }
            .padding(.horizontal, 6)
        }
        .frame(height: 28)
        .glassEffect(.regular.interactive(), in: .capsule)
        .glassEffectID("tab.quill.tab.finder", in: namespace)
        .onHover { isHovering = $0 }
        .background {
            MiddleClickView(action: onClose)
        }
        .background {
            GeometryReader { geometry in
                Color.clear.preference(key: TabWidthKey.self, value: ["tab.quill.tab.finder": geometry.size.width])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Open Quickly")
        .help("Open Quickly")
    }
}

private struct TabDropDelegate: DropDelegate {
    let target: OpenDocument
    let controller: WorkspaceController
    @Binding var draggingID: URL?

    func dropEntered(info: DropInfo) {
        guard let draggingID,
              draggingID != target.url,
              let from = controller.documents.firstIndex(where: { $0.url == draggingID }),
              let to = controller.documents.firstIndex(where: { $0.url == target.url })
        else { return }
        withAnimation(.snappy(duration: 0.22)) {
            controller.moveDocument(from: from, to: to)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        draggingID = nil
        return true
    }
}

private struct TabStripDropDelegate: DropDelegate {
    let controller: WorkspaceController
    @Binding var draggingID: URL?

    func performDrop(info: DropInfo) -> Bool {
        guard let draggingID,
              let document = controller.documents.first(where: { $0.url == draggingID })
        else {
            self.draggingID = nil
            return false
        }
        withAnimation(.snappy(duration: 0.22)) {
            controller.moveDocument(document, toEnd: true)
        }
        self.draggingID = nil
        return true
    }
}

private struct MiddleClickView: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context: Context) -> MiddleClickNSView {
        let view = MiddleClickNSView()
        view.action = action
        return view
    }

    func updateNSView(_ view: MiddleClickNSView, context: Context) {
        view.action = action
    }
}

private final class MiddleClickNSView: NSView {
    var action: (() -> Void)?

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let event = NSApp.currentEvent else { return nil }
        switch event.type {
        case .otherMouseDown, .otherMouseUp, .otherMouseDragged:
            return self
        default:
            return nil
        }
    }

    override func otherMouseUp(with event: NSEvent) {
        guard event.buttonNumber == 2 else {
            super.otherMouseUp(with: event)
            return
        }
        action?()
    }
}
