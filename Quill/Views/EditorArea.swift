import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

struct EditorArea: View {
    @Bindable var controller: WorkspaceController

    private var showsTabStrip: Bool {
        !controller.documents.isEmpty || controller.isFinderPresented
    }

    private var showsJumpBar: Bool {
        !controller.isFinderPresented && controller.activeDocument?.isReadable == true
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    if showsTabStrip {
                        TabStrip(controller: controller)
                            .layoutMetric("editor.tabStrip")
                    }
                    if showsJumpBar, let document = controller.activeDocument {
                        EditorJumpBarView(controller: controller, model: controller.jumpBar, document: document)
                    }
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        if controller.isFinderPresented, let finder = controller.finder {
            FileFinderView(controller: controller, finder: finder)
        } else if let document = controller.activeDocument {
            if document.isAssetCatalog {
                AssetCatalogView(url: document.url)
                    .id(document.url)
            } else if document.isPDF {
                PDFPreviewView(url: document.url)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .id(document.url)
            } else if document.isImage {
                ImagePreviewView(url: document.url)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .id(document.url)
            } else if document.isVideo {
                VideoPreviewView(url: document.url)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .id(document.url)
            } else if document.isReadable {
                CodeEditorView(
                    document: document,
                    probe: controller.editorProbe,
                    goToLineRequest: controller.goToLineRequest,
                    toggleCommentRequest: controller.toggleCommentRequest,
                    quickHelpRequest: controller.quickHelpRequest,
                    jumpToDefinitionRequest: controller.jumpToDefinitionRequest,
                    showIssueDetailRequest: controller.showIssueDetailRequest,
                    findReferencesRequest: controller.findReferencesRequest,
                    diagnostics: diagnostics(for: document),
                    languageServer: controller.languageServer,
                    jumpBar: controller.jumpBar,
                    openDocument: { url, line, column, endLine, endColumn, text in
                        controller.openDocument(
                            at: url,
                            line: line,
                            column: column,
                            endLine: endLine,
                            endColumn: endColumn,
                            text: text,
                            flash: true
                        )
                    },
                    showsAuthors: controller.showAuthors,
                    blameRequest: controller.blameRequest,
                    repoRoot: controller.repoRoot,
                    showCommit: { id in controller.showCommit(id) },
                    findReferences: { document, position, symbol in
                        controller.findReferences(document: document, position: position, symbol: symbol)
                    },
                    findReferencesAction: { controller.requestFindReferences() },
                    quickHelp: controller.quickHelp,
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
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    @State private var simulatedHoverID: String?
    @State private var metrics = TabScrollMetrics(offset: 0, contentWidth: 0, viewportWidth: 0)
    @State private var tabWidths: [String: CGFloat] = [:]
    @State private var hoveredDocumentID: URL?
    @State private var isFinderHovered = false

    private static let finderID = URL(string: "quill://tab/finder")!
    private static let barInset: CGFloat = 4
    private static let chevronWidth: CGFloat = 24

    private var minimumTabWidth: CGFloat { chrome.scaled(110) }
    private var maximumTabWidth: CGFloat { chrome.scaled(220) }
    private var tabHeight: CGFloat { chrome.height(28) }
    private var barHeight: CGFloat { chrome.height(36) }
    private var plusSize: CGFloat { chrome.scaled(30) }

    private var tabCount: Int {
        controller.documents.count + (controller.isFinderPresented ? 1 : 0)
    }

    private var contentWidth: CGFloat {
        let ids = (controller.isFinderPresented ? ["tab.quill.tab.finder"] : [])
            + controller.documents.map { "tab.\($0.url.path)" }
        let widths = ids.compactMap { tabWidths[$0] }
        guard !ids.isEmpty, widths.count == ids.count else { return 0 }
        return widths.reduce(0, +)
    }

    private var tabIDs: [String] {
        (controller.isFinderPresented ? ["tab.quill.tab.finder"] : [])
            + controller.documents.map { "tab.\($0.url.path)" }
    }

    private var overflows: Bool {
        metrics.viewportWidth > 0 && contentWidth > metrics.viewportWidth + 24
    }

    private var leadingVisible: Bool {
        overflows && firstVisibleIndex > 0
    }

    private var trailingVisible: Bool {
        overflows && lastVisibleIndex < tabIDs.count - 1
    }

    private var firstVisibleIndex: Int {
        let ids = tabIDs
        var position: CGFloat = 0
        for (index, id) in ids.enumerated() {
            position += tabWidths[id] ?? 0
            if position > metrics.offset + 1 { return index }
        }
        return 0
    }

    private var lastVisibleIndex: Int {
        let ids = tabIDs
        var position: CGFloat = 0
        var last = 0
        for (index, id) in ids.enumerated() {
            if position < metrics.offset + metrics.viewportWidth - 1 { last = index }
            position += tabWidths[id] ?? 0
        }
        return last
    }

    var body: some View {
        GlassEffectContainer(spacing: 2) {
            HStack(spacing: 8) {
                NavigationButtons(controller: controller)
                    .frame(height: barHeight)
                    .glassEffect(.regular.interactive(), in: .capsule)

                bar
                    .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
        }
        .frame(height: barHeight + 4)
        .containerShape(Capsule())
        .accessibilityIdentifier("editor.tabStrip")
        .onReceive(DistributedNotificationCenter.default().publisher(for: Notification.Name("Quill.e2e.tabHover"))) { notification in
            simulatedHoverID = notification.userInfo?["id"] as? String
        }
    }

    private var bar: some View {
        HStack(spacing: 0) {
            ScrollViewReader { proxy in
                HStack(spacing: 0) {
                    if leadingVisible {
                        chevron(proxy, forward: false)
                    }

                    tabs(proxy: proxy)
                        .frame(maxWidth: .infinity)

                    if trailingVisible {
                        chevron(proxy, forward: true)
                    }

                    Button {
                        controller.openFinder()
                    } label: {
                        Image(systemName: "plus")
                            .font(chrome.font(17, weight: .medium))
                            .frame(width: plusSize, height: plusSize)
                            .contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("New Tab")
                    .accessibilityLabel("New Tab")
                    .accessibilityIdentifier("editor.newTab")
                }
            }
        }
        .padding(.horizontal, Self.barInset)
        .frame(height: barHeight)
        .containerShape(Capsule())
        .glassEffect(.regular, in: .capsule)
        .dropDestination(for: URL.self) { urls, _ in
            hoveredDocumentID = nil
            isFinderHovered = false
            guard let dragged = urls.first,
                  let document = controller.documents.first(where: { $0.url == dragged })
            else { return }
            withAnimation(.snappy(duration: 0.22)) {
                controller.moveDocument(document, toEnd: true)
            }
        }
    }

    private func tabs(proxy: ScrollViewProxy) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                if controller.isFinderPresented {
                    FinderTabItem(
                        isHovered: isFinderHovered,
                        simulatedHover: simulatedHoverID == "tab.quill.tab.finder",
                        onHoverChange: { isFinderHovered = $0 },
                        onClose: { controller.dismissFinder() }
                    )
                    .frame(minWidth: minimumTabWidth, maxWidth: maximumTabWidth)
                    .id(Self.finderID)
                }

                ForEach(Array(controller.documents.enumerated()), id: \.element.id) { index, document in
                    TabItem(
                        controller: controller,
                        document: document,
                        isActive: !controller.isFinderPresented
                            && controller.activeDocumentID == document.url,
                        isHovered: hoveredDocumentID == document.url,
                        showsDivider: showsDivider(at: index),
                        menu: controller.tabMenu(for: document),
                        hoveredID: $hoveredDocumentID,
                        simulatedHover: simulatedHoverID == "tab.\(document.url.path)",
                        onHoverChange: { hovering in
                            if hovering {
                                hoveredDocumentID = document.url
                            } else if hoveredDocumentID == document.url {
                                hoveredDocumentID = nil
                            }
                        },
                        onSelect: {
                            controller.activeDocumentID = document.url
                        },
                        onClose: { controller.requestClose(document) }
                    )
                    .frame(minWidth: minimumTabWidth, maxWidth: maximumTabWidth)
                    .id(document.url)
                }
            }
            .frame(height: tabHeight)
            .animation(.snappy(duration: 0.22), value: controller.documents.map(\.url))
        }
        .scrollIndicators(.hidden)
        .clipShape(Rectangle())
        .onPreferenceChange(TabWidthKey.self) { tabWidths = $0 }
        .onScrollGeometryChange(for: TabScrollMetrics.self) { geometry in
            TabScrollMetrics(
                offset: geometry.contentOffset.x,
                contentWidth: geometry.contentSize.width,
                viewportWidth: geometry.containerSize.width
            )
        } action: { oldValue, newValue in
            metrics = newValue
            if oldValue.offset != newValue.offset {
                hoveredDocumentID = nil
                isFinderHovered = false
            }
        }
        .onAppear { scroll(proxy) }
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

    private func showsDivider(at index: Int) -> Bool {
        guard !controller.isFinderPresented, index > 0 else { return false }
        let documents = controller.documents
        return !isHighlighted(documents[index]) && !isHighlighted(documents[index - 1])
    }

    private func isHighlighted(_ document: OpenDocument) -> Bool {
        controller.activeDocumentID == document.url
            || hoveredDocumentID == document.url
            || simulatedHoverID == "tab.\(document.url.path)"
    }

    private func chevron(_ proxy: ScrollViewProxy, forward: Bool) -> some View {
        Button {
            scroll(proxy, forward: forward)
        } label: {
            Image(systemName: forward ? "chevron.right" : "chevron.left")
                .font(.body)
                .frame(width: Self.chevronWidth, height: tabHeight)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help(forward ? "Scroll Tabs Right" : "Scroll Tabs Left")
        .accessibilityLabel(forward ? "Scroll Tabs Right" : "Scroll Tabs Left")
    }

    private func scroll(_ proxy: ScrollViewProxy, forward: Bool) {
        let step = minimumTabWidth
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
    let isHovered: Bool
    let showsDivider: Bool
    let menu: TabMenu
    @Binding var hoveredID: URL?
    @State private var isDropTargeted = false
    let simulatedHover: Bool
    let onHoverChange: (Bool) -> Void
    let onSelect: () -> Void
    let onClose: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    private var isPinned: Bool {
        controller.isPinned(document)
    }

    private var glassID: String {
        "tab.\(document.url.path)"
    }

    private var showsClose: Bool {
        isHovered || simulatedHover
    }

    private var isHighlighted: Bool {
        isActive || showsClose
    }

    private var activeFill: Color {
        .primary.opacity(colorScheme == .dark ? 0.15 : 0.08)
    }

    var body: some View {
        ZStack {
            if isActive {
                Capsule()
                    .fill(activeFill)
                    .overlay {
                        Capsule().stroke(.primary.opacity(0.10), lineWidth: 1)
                    }
            } else if showsClose || isDropTargeted {
                Capsule()
                    .fill(.primary.opacity(0.06))
            }

            Text(document.name)
                .font(chrome.font(12, weight: isActive ? .medium : .regular))
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(isActive ? .primary : .secondary)
                .padding(.horizontal, 26)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack(spacing: 4) {
                if isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(isHighlighted ? .primary : .secondary)
                        .frame(width: 16, height: 16)
                        .allowsHitTesting(false)
                        .accessibilityLabel("Pinned")
                        .accessibilityIdentifier("tab.pinned")
                }
                Spacer(minLength: 0)
                trailingClose
            }
            .padding(.horizontal, 10)

            if document.isDirty {
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    Circle()
                        .fill(Color.secondary)
                        .frame(width: 6, height: 6)
                        .padding(.trailing, 18)
                        .allowsHitTesting(false)
                        .layoutMetric("editor.tab.dirty")
                        .accessibilityLabel("Unsaved changes")
                }
            }

            if showsDivider {
                HStack(spacing: 0) {
                    Rectangle()
                        .fill(Color(nsColor: .separatorColor).opacity(0.25))
                        .frame(width: 1, height: 16)
                    Spacer(minLength: 0)
                }
                .allowsHitTesting(false)
            }
        }
        .frame(height: chrome.height(28))
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .onHover { hovering in
            onHoverChange(hovering)
        }
        .draggable(document.url)
        .dropDestination(for: URL.self, action: { urls, _ in
            handleTabDrop(urls)
            return true
        }, isTargeted: { isDropTargeted = $0 })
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

    private func handleTabDrop(_ urls: [URL]) {
        hoveredID = nil
        guard let dragged = urls.first, dragged != document.url,
              let from = controller.documents.firstIndex(where: { $0.url == dragged }),
              let to = controller.documents.firstIndex(where: { $0.url == document.url })
        else { return }
        withAnimation(.snappy(duration: 0.22)) {
            controller.moveDocument(from: from, to: to)
        }
    }

    @ViewBuilder
    private var trailingClose: some View {
        if isPinned {
            EmptyView()
        } else {
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .medium))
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
    let isHovered: Bool
    let simulatedHover: Bool
    let onHoverChange: (Bool) -> Void
    let onClose: () -> Void
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    private var showsClose: Bool {
        isHovered || simulatedHover
    }

    var body: some View {
        ZStack {
            Capsule()
                .fill(.primary.opacity(0.15))
                .overlay {
                    Capsule().stroke(.primary.opacity(0.10), lineWidth: 1)
                }

            Text("Open Quickly")
                .font(chrome.font(12, weight: .medium))
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(.primary)
                .padding(.horizontal, 26)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack(spacing: 4) {
                Spacer(minLength: 0)
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .medium))
                        .frame(width: 16, height: 16)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .opacity(showsClose ? 1 : 0)
                .allowsHitTesting(showsClose)
                .accessibilityHidden(!showsClose)
                .help("Close Open Quickly")
                .accessibilityLabel("Close Open Quickly")
            }
            .padding(.horizontal, 10)
        }
        .frame(height: chrome.height(28))
        .onHover { hovering in
            onHoverChange(hovering)
        }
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
