import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

struct EditorArea: View {
    @Bindable var controller: WorkspaceController
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    private var showsTabStrip: Bool {
        !controller.documents.isEmpty
    }

    private var showsJumpBar: Bool {
        controller.activeDocument?.isReadable == true
    }

    var body: some View {
        VStack(spacing: 0) {
            if showsTabStrip {
                TabStrip(controller: controller)
                    .layoutMetric("editor.tabStrip")
                    .layoutPriority(1)
            }
            if showsJumpBar, let document = controller.activeDocument {
                EditorJumpBarView(controller: controller, model: controller.jumpBar, document: document)
                    .frame(minHeight: chrome.height(28))
                    .layoutPriority(1)
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var content: some View {
        if let document = controller.activeDocument {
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
                    clampInitialScroll: controller.isLoadingProject,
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
                    documentChanged: { controller.documentTextDidChange($0) },
                    onResetPackageCaches: { controller.resetPackageCaches() }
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
    @State private var simulatedHoverID: String?
    @State private var leadingVisible = false
    @State private var trailingVisible = false
    @State private var scrollRequest: TabScrollRequest?

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    private static let barInset: CGFloat = 4
    private static let chevronWidth: CGFloat = 24

    private var minimumTabWidth: CGFloat { chrome.scaled(110) }
    private var maximumTabWidth: CGFloat { chrome.scaled(220) }
    private var tabHeight: CGFloat { chrome.height(28) }
    private var barHeight: CGFloat { chrome.height(36) }
    private var plusSize: CGFloat { chrome.scaled(30) }
    private var topPadding: CGFloat { chrome.scaled(8) }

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
            .padding(.top, topPadding)
            .padding(.bottom, 2)
        }
        .frame(height: barHeight + topPadding + 2)
        .frame(minHeight: barHeight + topPadding + 2)
        .containerShape(Capsule())
        .accessibilityIdentifier("editor.tabStrip")
        .onReceive(DistributedNotificationCenter.default().publisher(for: Notification.Name("Quill.e2e.tabHover"))) { notification in
            simulatedHoverID = notification.userInfo?["id"] as? String
        }
    }

    private var bar: some View {
        HStack(spacing: 0) {
            if leadingVisible {
                chevron(forward: false)
            }

            AppKitTabStripRepresentable(
                controller: controller,
                documents: controller.documents,
                activeDocumentID: controller.activeDocumentID,
                pinnedIDs: controller.pinnedDocumentIDs,
                dirtyIDs: Set(controller.documents.filter(\.isDirty).map(\.url)),
                chromeScale: chrome.scale,
                tabHeight: tabHeight,
                minimumTabWidth: minimumTabWidth,
                maximumTabWidth: maximumTabWidth,
                simulatedHoverID: simulatedHoverID,
                scrollRequest: scrollRequest,
                onOverflowChange: { leading, trailing in
                    if leadingVisible != leading { leadingVisible = leading }
                    if trailingVisible != trailing { trailingVisible = trailing }
                }
            )
            .frame(maxWidth: .infinity, maxHeight: tabHeight)

            if trailingVisible {
                chevron(forward: true)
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
        .padding(.horizontal, Self.barInset)
        .frame(height: barHeight)
        .containerShape(Capsule())
        .glassEffect(.regular, in: .capsule)
    }

    private func chevron(forward: Bool) -> some View {
        Button {
            scrollRequest = TabScrollRequest(token: UUID(), forward: forward)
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
}

private struct TabScrollRequest: Equatable {
    let token: UUID
    let forward: Bool
}

private struct AppKitTabStripRepresentable: NSViewRepresentable {
    let controller: WorkspaceController
    let documents: [OpenDocument]
    let activeDocumentID: URL?
    let pinnedIDs: Set<URL>
    let dirtyIDs: Set<URL>
    let chromeScale: CGFloat
    let tabHeight: CGFloat
    let minimumTabWidth: CGFloat
    let maximumTabWidth: CGFloat
    let simulatedHoverID: String?
    let scrollRequest: TabScrollRequest?
    let onOverflowChange: (Bool, Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> EditorTabStripNSView {
        let view = EditorTabStripNSView()
        view.controller = controller
        view.onOverflowChange = onOverflowChange
        view.sync(
            documents: documents,
            activeDocumentID: activeDocumentID,
            pinnedIDs: pinnedIDs,
            dirtyIDs: dirtyIDs,
            chromeScale: chromeScale,
            tabHeight: tabHeight,
            minimumTabWidth: minimumTabWidth,
            maximumTabWidth: maximumTabWidth,
            simulatedHoverID: simulatedHoverID
        )
        return view
    }

    func updateNSView(_ view: EditorTabStripNSView, context: Context) {
        view.controller = controller
        view.onOverflowChange = onOverflowChange
        view.sync(
            documents: documents,
            activeDocumentID: activeDocumentID,
            pinnedIDs: pinnedIDs,
            dirtyIDs: dirtyIDs,
            chromeScale: chromeScale,
            tabHeight: tabHeight,
            minimumTabWidth: minimumTabWidth,
            maximumTabWidth: maximumTabWidth,
            simulatedHoverID: simulatedHoverID
        )
        if let scrollRequest, scrollRequest != context.coordinator.lastScrollRequest {
            context.coordinator.lastScrollRequest = scrollRequest
            view.scrollByPages(forward: scrollRequest.forward)
        }
    }

    final class Coordinator {
        var lastScrollRequest: TabScrollRequest?
    }
}

final class EditorTabStripNSView: NSView {
    weak var controller: WorkspaceController?
    var onOverflowChange: ((Bool, Bool) -> Void)?

    private var documents: [OpenDocument] = []
    private var orderedURLs: [URL] = []
    private var tabCells: [URL: EditorTabCellNSView] = [:]
    private var activeDocumentID: URL?
    private var pinnedIDs: Set<URL> = []
    private var dirtyIDs: Set<URL> = []
    private var chromeScale: CGFloat = 1
    private var tabHeight: CGFloat = 28
    private var minimumTabWidth: CGFloat = 110
    private var maximumTabWidth: CGFloat = 220
    private var simulatedHoverID: String?
    private var hoveredURL: URL?
    private var scrollOffset: CGFloat = 0
    private var draggingURL: URL?
    private var dragStartX: CGFloat = 0
    private var dragOriginX: CGFloat = 0
    private var isDragging = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError()
    }

    func sync(
        documents: [OpenDocument],
        activeDocumentID: URL?,
        pinnedIDs: Set<URL>,
        dirtyIDs: Set<URL>,
        chromeScale: CGFloat,
        tabHeight: CGFloat,
        minimumTabWidth: CGFloat,
        maximumTabWidth: CGFloat,
        simulatedHoverID: String?
    ) {
        let activeChanged = self.activeDocumentID != activeDocumentID
        let orderChanged = self.orderedURLs != documents.map(\.url)
        self.documents = documents
        self.orderedURLs = documents.map(\.url)
        self.activeDocumentID = activeDocumentID
        self.pinnedIDs = pinnedIDs
        self.dirtyIDs = dirtyIDs
        self.chromeScale = chromeScale
        self.tabHeight = tabHeight
        self.minimumTabWidth = minimumTabWidth
        self.maximumTabWidth = maximumTabWidth
        self.simulatedHoverID = simulatedHoverID

        let validURLs = Set(orderedURLs)
        for (url, cell) in tabCells where !validURLs.contains(url) {
            cell.removeFromSuperview()
            tabCells.removeValue(forKey: url)
        }
        if let hoveredURL, !validURLs.contains(hoveredURL) {
            self.hoveredURL = nil
        }

        for document in documents {
            let cell: EditorTabCellNSView
            if let existing = tabCells[document.url] {
                cell = existing
            } else {
                cell = EditorTabCellNSView()
                cell.strip = self
                tabCells[document.url] = cell
                addSubview(cell)
            }
            let isSimulated = simulatedHoverID == "tab.\(document.url.path)"
            cell.configure(
                document: document,
                rootURL: controller?.rootURL ?? document.url.deletingLastPathComponent(),
                totalCount: documents.count,
                isActive: document.url == activeDocumentID,
                isPinned: pinnedIDs.contains(document.url),
                isDirty: dirtyIDs.contains(document.url),
                isHovered: hoveredURL == document.url || isSimulated,
                showsDivider: false,
                chromeScale: chromeScale
            )
        }

        updateDividers()
        layoutTabs(animated: orderChanged && !isDragging)

        if activeChanged, let activeDocumentID {
            ensureVisible(url: activeDocumentID, animated: true)
        }
    }

    override func layout() {
        super.layout()
        layoutTabs(animated: false)
    }

    override func scrollWheel(with event: NSEvent) {
        let delta = abs(event.scrollingDeltaX) >= abs(event.scrollingDeltaY)
            ? event.scrollingDeltaX
            : event.scrollingDeltaY
        guard abs(delta) > 0.1 else {
            super.scrollWheel(with: event)
            return
        }
        let multiplier: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 20
        scrollOffset -= delta * multiplier
        hoveredURL = nil
        updateHoverStates()
        layoutTabs(animated: false)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let controller else { return nil }
        let stripMenu = controller.tabStripMenu
        let menu = NSMenu()
        for item in stripMenu.items {
            if let item {
                let menuItem = NSMenuItem(
                    title: item.action.title,
                    action: #selector(handleStripMenuAction(_:)),
                    keyEquivalent: ""
                )
                menuItem.target = self
                menuItem.representedObject = item.action
                menuItem.isEnabled = item.isEnabled
                menu.addItem(menuItem)
            } else {
                menu.addItem(.separator())
            }
        }
        return menu
    }

    @objc private func handleStripMenuAction(_ sender: NSMenuItem) {
        guard let controller, let action = sender.representedObject as? TabMenuAction else { return }
        switch action {
        case .closeAll: controller.closeAllDocuments()
        case .reopenClosed: controller.reopenClosedTab()
        default: break
        }
    }

    func scrollByPages(forward: Bool) {
        let step = minimumTabWidth * 3
        scrollOffset += forward ? step : -step
        layoutTabs(animated: true)
    }

    func ensureVisible(url: URL, animated: Bool) {
        guard let index = orderedURLs.firstIndex(of: url), !documents.isEmpty else { return }
        let width = computedTabWidth()
        let minX = CGFloat(index) * width
        let maxX = minX + width
        let visibleWidth = bounds.width
        guard visibleWidth > 0 else { return }
        if minX < scrollOffset {
            scrollOffset = minX
            layoutTabs(animated: animated)
        } else if maxX > scrollOffset + visibleWidth {
            scrollOffset = maxX - visibleWidth
            layoutTabs(animated: animated)
        }
    }

    fileprivate func setHovered(_ url: URL, hovering: Bool) {
        if hovering {
            hoveredURL = url
        } else if hoveredURL == url {
            hoveredURL = nil
        }
        updateHoverStates()
        updateDividers()
    }

    fileprivate func selectTab(_ url: URL) {
        controller?.activeDocumentID = url
    }

    fileprivate func closeTab(_ document: OpenDocument) {
        controller?.requestClose(document)
    }

    fileprivate func contextMenu(for document: OpenDocument) -> NSMenu? {
        guard let controller else { return nil }
        let tabMenu = controller.tabMenu(for: document)
        let menu = NSMenu()
        for item in tabMenu.items {
            if let item {
                let menuItem = NSMenuItem(
                    title: item.action.title,
                    action: #selector(handleTabMenuAction(_:)),
                    keyEquivalent: ""
                )
                menuItem.target = self
                menuItem.representedObject = (item.action, document)
                menuItem.isEnabled = item.isEnabled
                menu.addItem(menuItem)
            } else {
                menu.addItem(.separator())
            }
        }
        return menu
    }

    @objc private func handleTabMenuAction(_ sender: NSMenuItem) {
        guard let controller,
              let payload = sender.representedObject as? (TabMenuAction, OpenDocument) else { return }
        controller.perform(payload.0, on: payload.1)
    }

    fileprivate func beginDrag(url: URL, event: NSEvent) {
        guard let cell = tabCells[url] else { return }
        draggingURL = url
        dragStartX = convert(event.locationInWindow, from: nil).x
        dragOriginX = cell.frame.origin.x
        isDragging = false
    }

    fileprivate func updateDrag(url: URL, event: NSEvent) {
        guard draggingURL == url, let cell = tabCells[url], let controller else { return }
        let currentX = convert(event.locationInWindow, from: nil).x
        let delta = currentX - dragStartX
        if !isDragging, abs(delta) > 4 {
            isDragging = true
            addSubview(cell, positioned: .above, relativeTo: nil)
        }
        guard isDragging else { return }

        let tabWidth = computedTabWidth()
        let contentWidth = tabWidth * CGFloat(documents.count)
        let minAllowedX = -scrollOffset
        let maxAllowedX = max(minAllowedX, contentWidth - tabWidth - scrollOffset)
        var frame = cell.frame
        frame.origin.x = min(maxAllowedX, max(minAllowedX, dragOriginX + delta))
        cell.frame = frame

        guard let fromIndex = orderedURLs.firstIndex(of: url) else { return }
        let centerX = frame.midX + scrollOffset
        let targetIndex = max(0, min(orderedURLs.count - 1, Int(centerX / tabWidth)))
        if targetIndex != fromIndex {
            controller.moveDocument(from: fromIndex, to: targetIndex)
        }
    }

    fileprivate func endDrag(url: URL) {
        guard draggingURL == url else { return }
        draggingURL = nil
        let wasDragging = isDragging
        isDragging = false
        if wasDragging {
            layoutTabs(animated: true)
        }
    }

    private func computedTabWidth() -> CGFloat {
        guard !documents.isEmpty else { return maximumTabWidth }
        let available = bounds.width > 0 ? bounds.width : maximumTabWidth * CGFloat(documents.count)
        let ideal = available / CGFloat(documents.count)
        return min(maximumTabWidth, max(minimumTabWidth, ideal))
    }

    private func updateHoverStates() {
        for document in documents {
            let isSimulated = simulatedHoverID == "tab.\(document.url.path)"
            tabCells[document.url]?.setHighlightedHover(hoveredURL == document.url || isSimulated)
        }
    }

    private func updateDividers() {
        for (index, document) in documents.enumerated() {
            let shows: Bool
            if index == 0 {
                shows = false
            } else {
                let previous = documents[index - 1]
                shows = !isHighlighted(document) && !isHighlighted(previous)
            }
            tabCells[document.url]?.setShowsDivider(shows)
        }
    }

    private func isHighlighted(_ document: OpenDocument) -> Bool {
        document.url == activeDocumentID
            || hoveredURL == document.url
            || simulatedHoverID == "tab.\(document.url.path)"
    }

    private func layoutTabs(animated: Bool) {
        let count = documents.count
        guard count > 0 else {
            scrollOffset = 0
            onOverflowChange?(false, false)
            return
        }

        let width = computedTabWidth()
        let contentWidth = width * CGFloat(count)
        let maxOffset = max(0, contentWidth - bounds.width)
        scrollOffset = min(maxOffset, max(0, scrollOffset))
        let leading = scrollOffset > 1
        let trailing = scrollOffset < maxOffset - 1
        DispatchQueue.main.async { [weak self] in
            self?.onOverflowChange?(leading, trailing)
        }

        let height = bounds.height > 0 ? bounds.height : tabHeight
        let apply = {
            for (index, document) in self.documents.enumerated() {
                guard let cell = self.tabCells[document.url] else { continue }
                if self.isDragging, self.draggingURL == document.url {
                    var frame = cell.frame
                    frame.size = NSSize(width: width, height: height)
                    cell.frame = frame
                } else {
                    let x = CGFloat(index) * width - self.scrollOffset
                    cell.frame = NSRect(x: x, y: 0, width: width, height: height)
                }
            }
        }

        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                context.allowsImplicitAnimation = true
                apply()
            }
        } else {
            apply()
        }
    }
}

private final class EditorTabCellNSView: NSView {
    weak var strip: EditorTabStripNSView?
    private var document: OpenDocument?
    private var isActive = false
    private var isPinned = false
    private var isDirty = false
    private var isHovered = false
    private var showsDivider = false
    private var trackingArea: NSTrackingArea?

    private let titleLabel = NSTextField(labelWithString: "")
    private let pinImageView = NSImageView()
    private let closeButton = NSButton()
    private let dirtyDot = NSView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true

        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.alignment = .center
        titleLabel.maximumNumberOfLines = 1
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addSubview(titleLabel)

        pinImageView.image = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: "Pinned")
        pinImageView.contentTintColor = .secondaryLabelColor
        pinImageView.imageScaling = .scaleProportionallyDown
        pinImageView.isHidden = true
        pinImageView.setAccessibilityIdentifier("tab.pinned")
        addSubview(pinImageView)

        closeButton.isBordered = false
        closeButton.bezelStyle = .inline
        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close")
        closeButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 10, weight: .medium)
        closeButton.contentTintColor = .secondaryLabelColor
        closeButton.target = self
        closeButton.action = #selector(closePressed)
        closeButton.isHidden = true
        addSubview(closeButton)

        dirtyDot.wantsLayer = true
        dirtyDot.layer?.cornerRadius = 3
        dirtyDot.layer?.backgroundColor = NSColor.secondaryLabelColor.cgColor
        dirtyDot.isHidden = true
        dirtyDot.setAccessibilityLabel("Unsaved changes")
        addSubview(dirtyDot)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError()
    }

    func configure(
        document: OpenDocument,
        rootURL: URL,
        totalCount: Int,
        isActive: Bool,
        isPinned: Bool,
        isDirty: Bool,
        isHovered: Bool,
        showsDivider: Bool,
        chromeScale: CGFloat
    ) {
        self.document = document
        self.isActive = isActive
        self.isPinned = isPinned
        self.isDirty = isDirty
        self.isHovered = isHovered
        self.showsDivider = showsDivider

        titleLabel.stringValue = document.name
        titleLabel.font = NSFont.systemFont(ofSize: 12 * chromeScale, weight: isActive ? .medium : .regular)
        titleLabel.textColor = isActive ? .labelColor : .secondaryLabelColor
        pinImageView.isHidden = !isPinned
        pinImageView.contentTintColor = (isActive || isHovered) ? .labelColor : .secondaryLabelColor
        dirtyDot.isHidden = !isDirty
        closeButton.isHidden = isPinned || !isHovered
        closeButton.toolTip = "Close \(document.name)"
        closeButton.setAccessibilityLabel("Close \(document.name)")
        let rel = FileTree.relativePath(from: rootURL, to: document.url)
        closeButton.setAccessibilityIdentifier("tab.close.\(rel).of.\(totalCount)")
        toolTip = document.url.path
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(document.name)
        setAccessibilityIdentifier("editor.tab")
        needsDisplay = true
        needsLayout = true
    }

    func setHighlightedHover(_ hovered: Bool) {
        guard isHovered != hovered else { return }
        isHovered = hovered
        closeButton.isHidden = isPinned || !isHovered
        pinImageView.contentTintColor = (isActive || isHovered) ? .labelColor : .secondaryLabelColor
        needsDisplay = true
    }

    func setShowsDivider(_ shows: Bool) {
        guard showsDivider != shows else { return }
        showsDivider = shows
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        let w = bounds.width
        titleLabel.frame = NSRect(x: 26, y: round((h - 16) / 2), width: max(0, w - 52), height: 16)
        pinImageView.frame = NSRect(x: 10, y: round((h - 11) / 2), width: 11, height: 11)
        closeButton.frame = NSRect(x: w - 24, y: round((h - 16) / 2), width: 16, height: 16)
        dirtyDot.frame = NSRect(x: w - 24, y: round((h - 6) / 2), width: 6, height: 6)
        dirtyDot.isHidden = !isDirty || (!closeButton.isHidden)
    }

    override func draw(_ dirtyRect: NSRect) {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let inset = bounds.insetBy(dx: 1, dy: 0)
        let radius = inset.height / 2
        if isActive {
            let path = NSBezierPath(roundedRect: inset, xRadius: radius, yRadius: radius)
            NSColor.labelColor.withAlphaComponent(isDark ? 0.15 : 0.08).setFill()
            path.fill()
            NSColor.labelColor.withAlphaComponent(0.10).setStroke()
            path.lineWidth = 1
            path.stroke()
        } else if isHovered {
            let path = NSBezierPath(roundedRect: inset, xRadius: radius, yRadius: radius)
            NSColor.labelColor.withAlphaComponent(0.06).setFill()
            path.fill()
        }
        if showsDivider {
            NSColor.separatorColor.withAlphaComponent(0.25).setFill()
            NSRect(x: 0, y: (bounds.height - 16) / 2, width: 1, height: 16).fill()
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        guard let url = document?.url else { return }
        strip?.setHovered(url, hovering: true)
    }

    override func mouseExited(with event: NSEvent) {
        guard let url = document?.url else { return }
        strip?.setHovered(url, hovering: false)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if !closeButton.isHidden, closeButton.frame.contains(point) {
            closePressed()
            return
        }
        guard let url = document?.url else { return }
        strip?.selectTab(url)
        strip?.beginDrag(url: url, event: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let url = document?.url else { return }
        strip?.updateDrag(url: url, event: event)
    }

    override func mouseUp(with event: NSEvent) {
        guard let url = document?.url else { return }
        strip?.endDrag(url: url)
    }

    override func otherMouseUp(with event: NSEvent) {
        guard event.buttonNumber == 2, let document else {
            super.otherMouseUp(with: event)
            return
        }
        strip?.closeTab(document)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let document else { return nil }
        return strip?.contextMenu(for: document)
    }

    @objc private func closePressed() {
        guard let document else { return }
        strip?.closeTab(document)
    }
}
