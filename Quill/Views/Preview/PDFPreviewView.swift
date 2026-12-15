import AppKit
import PDFKit
import SwiftUI

private final class PDFViewHolder {
    weak var view: PDFView?
    weak var thumbnailView: PDFThumbnailView?
    var findSelections: [PDFSelection] = []
}

struct PDFPreviewView: View {
    let url: URL

    @State private var info: String?
    @State private var failed = false
    @State private var currentPageIndex = 0
    @State private var pageCount = 0
    @State private var scalePercent = 100
    @State private var pageText = ""
    @State private var showThumbnails = false
    @State private var showFind = false
    @State private var findQuery = ""
    @State private var findMatchCount = 0
    @State private var findCurrent = 0
    @State private var holder = PDFViewHolder()
    @FocusState private var focusedField: Field?

    private enum Field {
        case page
        case find
    }
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    @AppStorage("pdfDisplayMode") private var pdfDisplayModeRaw: String = "singlePage"
    private var chrome: ChromeText { ChromeText(fontSize: ChromeText.clamp(chromeFontSize)) }
    private var isContinuousScrolling: Bool { pdfDisplayModeRaw == "singlePageContinuous" }

    var body: some View {
        VStack(spacing: 0) {
            if !failed {
                toolbar
                if showFind {
                    findRow
                }
            }

            HStack(spacing: 0) {
                if showThumbnails && !failed {
                    PDFThumbnailRepresentable(holder: holder)
                        .frame(width: chrome.scaled(180))
                        .accessibilityIdentifier("pdfViewer.thumbnails")
                    Divider()
                }

                ZStack {
                    if failed {
                        PaneEmptyState(
                            title: "Can't Open PDF",
                            systemImage: "doc.questionmark",
                            message: "Quill can't read this file."
                        )
                    } else {
                        PDFViewRepresentable(
                            url: url,
                            isContinuous: isContinuousScrolling,
                            info: $info,
                            failed: $failed,
                            currentPageIndex: $currentPageIndex,
                            pageCount: $pageCount,
                            scalePercent: $scalePercent,
                            holder: holder
                        )
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .windowBackgroundColor))
                .accessibilityIdentifier("pdfViewer")
            }

            if let info {
                Divider()
                HStack(spacing: 0) {
                    Text(info)
                        .font(chrome.font(11))
                        .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                        .monospacedDigit()
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .frame(height: chrome.height(22))
                .background(Color(nsColor: .windowBackgroundColor))
                .accessibilityIdentifier("pdfViewer.info")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: currentPageIndex) { _, _ in
            syncPageText()
        }
        .onChange(of: pageCount) { _, _ in
            syncPageText()
        }
        .onChange(of: focusedField) { oldValue, newValue in
            if oldValue == .page, newValue != .page {
                restorePageText()
            }
        }
        .onChange(of: findQuery) { _, _ in
            performSearch()
        }
        .onChange(of: url) { _, _ in
            resetForNewFile()
        }
    }

    private var toolbar: some View {
        VStack(spacing: 0) {
            HStack(spacing: chrome.scaled(4)) {
                iconButton(
                    systemImage: "sidebar.left",
                    help: "Thumbnails",
                    identifier: "pdfViewer.thumbnailsToggle",
                    tint: showThumbnails ? Color.primary : Color(nsColor: .secondaryLabelColor)
                ) {
                    showThumbnails.toggle()
                }

                iconButton(
                    systemImage: "chevron.up",
                    help: "Previous Page",
                    identifier: "pdfViewer.previousPage",
                    disabled: currentPageIndex <= 0 || pageCount == 0
                ) {
                    holder.view?.goToPreviousPage(nil)
                }

                TextField("Page", text: $pageText)
                    .font(chrome.font(11))
                    .multilineTextAlignment(.trailing)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: chrome.scaled(40))
                    .focused($focusedField, equals: .page)
                    .onSubmit {
                        commitPageField()
                    }
                    .accessibilityIdentifier("pdfViewer.pageField")
                    .accessibilityLabel("Current page")

                Text("of \(pageCount)")
                    .font(chrome.font(11))
                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                    .monospacedDigit()
                    .accessibilityIdentifier("pdfViewer.pageCount")

                iconButton(
                    systemImage: "chevron.down",
                    help: "Next Page",
                    identifier: "pdfViewer.nextPage",
                    disabled: pageCount == 0 || currentPageIndex >= pageCount - 1
                ) {
                    holder.view?.goToNextPage(nil)
                }

                Spacer(minLength: chrome.scaled(8))

                iconButton(
                    systemImage: "minus.magnifyingglass",
                    help: "Zoom Out",
                    identifier: "pdfViewer.zoomOut"
                ) {
                    zoomOut()
                }

                Text("\(scalePercent)%")
                    .font(chrome.font(11))
                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                    .monospacedDigit()
                    .frame(width: chrome.scaled(44), alignment: .center)
                    .accessibilityIdentifier("pdfViewer.zoomLabel")
                    .accessibilityLabel("Zoom")

                iconButton(
                    systemImage: "plus.magnifyingglass",
                    help: "Zoom In",
                    identifier: "pdfViewer.zoomIn"
                ) {
                    zoomIn()
                }

                textButton("Fit", help: "Fit", identifier: "pdfViewer.fit") {
                    fitPage()
                }

                textButton("Actual Size", help: "Actual Size", identifier: "pdfViewer.actualSize") {
                    actualSize()
                }

                iconButton(
                    systemImage: isContinuousScrolling ? "scroll" : "doc",
                    help: isContinuousScrolling ? "Continuous Scrolling" : "Single Page",
                    identifier: "pdfViewer.displayModeToggle",
                    tint: isContinuousScrolling ? Color.primary : Color(nsColor: .secondaryLabelColor)
                ) {
                    toggleDisplayMode()
                }

                iconButton(
                    systemImage: "arrow.clockwise",
                    help: "Rotate",
                    identifier: "pdfViewer.rotate",
                    disabled: pageCount == 0
                ) {
                    rotatePages()
                }

                iconButton(
                    systemImage: "magnifyingglass",
                    help: "Find",
                    identifier: "pdfViewer.findToggle",
                    tint: showFind ? Color.primary : Color(nsColor: .secondaryLabelColor)
                ) {
                    if showFind {
                        closeFind()
                    } else {
                        openFind()
                    }
                }
            }
            .padding(.horizontal, 8)
            .frame(height: chrome.height(32))
            .background(Color(nsColor: .windowBackgroundColor))
            .accessibilityIdentifier("pdfViewer.toolbar")
            .overlay(alignment: .topLeading) {
                Button {
                    openFind()
                } label: {
                    EmptyView()
                }
                .keyboardShortcut("f", modifiers: .command)
                .frame(width: 0, height: 0)
                .opacity(0)
                .accessibilityHidden(true)
            }
            Divider()
        }
    }

    private var findRow: some View {
        VStack(spacing: 0) {
            HStack(spacing: chrome.scaled(4)) {
                TextField("Find", text: $findQuery)
                    .font(chrome.font(12))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: chrome.scaled(200))
                    .focused($focusedField, equals: .find)
                    .onAppear {
                        DispatchQueue.main.async {
                            if showFind, focusedField != .page {
                                focusedField = .find
                            }
                        }
                    }
                    .onSubmit {
                        findNext()
                    }
                    .accessibilityIdentifier("pdfViewer.findField")
                    .accessibilityLabel("Find")
                Text(findStatusText)
                    .font(chrome.font(11))
                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                    .monospacedDigit()
                    .frame(width: chrome.scaled(72), alignment: .leading)
                    .accessibilityIdentifier("pdfViewer.findCount")
                iconButton(
                    systemImage: "chevron.up",
                    help: "Previous Match",
                    identifier: "pdfViewer.findPrevious",
                    disabled: findMatchCount == 0
                ) {
                    findPrevious()
                }
                iconButton(
                    systemImage: "chevron.down",
                    help: "Next Match",
                    identifier: "pdfViewer.findNext",
                    disabled: findMatchCount == 0
                ) {
                    findNext()
                }
                iconButton(
                    systemImage: "xmark",
                    help: "Close Find",
                    identifier: "pdfViewer.findClose"
                ) {
                    closeFind()
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: chrome.height(32))
            .background(Color(nsColor: .windowBackgroundColor))
            .accessibilityIdentifier("pdfViewer.findBar")
            .onExitCommand {
                closeFind()
            }
            Divider()
        }
    }

    private var findStatusText: String {
        if findQuery.isEmpty {
            return ""
        }
        if findMatchCount == 0 {
            return "No results"
        }
        return "\(findCurrent + 1) of \(findMatchCount)"
    }

    private func iconButton(
        systemImage: String,
        help: String,
        identifier: String,
        disabled: Bool = false,
        tint: Color = Color(nsColor: .secondaryLabelColor),
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(chrome.font(12))
                .frame(width: chrome.scaled(28), height: chrome.height(24))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(tint)
        .help(help)
        .disabled(disabled)
        .accessibilityIdentifier(identifier)
        .accessibilityLabel(help)
    }

    private func textButton(
        _ title: String,
        help: String,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(chrome.font(11))
                .padding(.horizontal, 6)
                .frame(height: chrome.height(24))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color(nsColor: .secondaryLabelColor))
        .help(help)
        .accessibilityIdentifier(identifier)
        .accessibilityLabel(title)
    }

    private func syncPageText() {
        guard focusedField != .page else { return }
        restorePageText()
    }

    private func restorePageText() {
        pageText = pageCount > 0 ? "\(currentPageIndex + 1)" : ""
    }

    private func commitPageField() {
        guard pageCount > 0, let document = holder.view?.document, !document.isLocked else {
            restorePageText()
            focusedField = nil
            return
        }
        guard let entered = Int(pageText.trimmingCharacters(in: .whitespaces)), entered > 0 else {
            restorePageText()
            focusedField = nil
            return
        }
        let clamped = min(max(entered, 1), pageCount)
        if let page = document.page(at: clamped - 1) {
            holder.view?.go(to: page)
        }
        focusedField = nil
    }

    private func syncScaleFromView() {
        if let scaleFactor = holder.view?.scaleFactor, scaleFactor > 0 {
            scalePercent = Int((scaleFactor * 100).rounded())
        }
    }

    private func zoomIn() {
        guard let view = holder.view else { return }
        view.autoScales = false
        view.zoomIn(nil)
        syncScaleFromView()
    }

    private func zoomOut() {
        guard let view = holder.view else { return }
        view.autoScales = false
        view.zoomOut(nil)
        syncScaleFromView()
    }

    private func fitPage() {
        guard let view = holder.view else { return }
        let fitScale = view.scaleFactorForSizeToFit
        if fitScale > 0 {
            view.scaleFactor = fitScale
        }
        view.autoScales = true
        syncScaleFromView()
    }

    private func toggleDisplayMode() {
        let continuous = !isContinuousScrolling
        pdfDisplayModeRaw = continuous ? "singlePageContinuous" : "singlePage"
        guard let view = holder.view else { return }
        let page = view.currentPage
        view.displayMode = continuous ? .singlePageContinuous : .singlePage
        view.autoScales = true
        if let page {
            view.go(to: page)
        }
        syncScaleFromView()
    }

    private func actualSize() {
        guard let view = holder.view else { return }
        view.autoScales = false
        view.scaleFactor = 1.0
        syncScaleFromView()
    }

    private func rotatePages() {
        guard let document = holder.view?.document, !document.isLocked else { return }
        for index in 0..<document.pageCount {
            if let page = document.page(at: index) {
                page.rotation = (page.rotation + 90) % 360
            }
        }
    }

    private func performSearch() {
        guard !findQuery.isEmpty, let view = holder.view, let document = view.document, !document.isLocked else {
            clearFind()
            return
        }
        let selections = document.findString(findQuery, withOptions: .caseInsensitive)
        holder.findSelections = selections
        findMatchCount = selections.count
        findCurrent = 0
        view.highlightedSelections = selections.isEmpty ? nil : selections
        if selections.isEmpty {
            view.currentSelection = nil
        } else {
            applyFindSelection(at: 0)
        }
    }

    private func applyFindSelection(at index: Int) {
        guard let view = holder.view, holder.findSelections.indices.contains(index) else { return }
        let selection = holder.findSelections[index]
        view.setCurrentSelection(selection, animate: true)
        view.scrollSelectionToVisible(nil)
    }

    private func findNext() {
        guard !holder.findSelections.isEmpty else { return }
        findCurrent = (findCurrent + 1) % holder.findSelections.count
        applyFindSelection(at: findCurrent)
    }

    private func findPrevious() {
        guard !holder.findSelections.isEmpty else { return }
        findCurrent = (findCurrent - 1 + holder.findSelections.count) % holder.findSelections.count
        applyFindSelection(at: findCurrent)
    }

    private func clearFind() {
        holder.findSelections = []
        findMatchCount = 0
        findCurrent = 0
        holder.view?.highlightedSelections = nil
        holder.view?.currentSelection = nil
    }

    private func openFind() {
        showFind = true
        focusedField = .find
    }

    private func closeFind() {
        showFind = false
        findQuery = ""
        clearFind()
        if focusedField == .find {
            focusedField = nil
        }
    }

    private func resetForNewFile() {
        showFind = false
        findQuery = ""
        clearFind()
        focusedField = nil
        pageText = ""
    }
}

private struct PDFThumbnailRepresentable: NSViewRepresentable {
    let holder: PDFViewHolder

    func makeNSView(context: Context) -> PDFThumbnailView {
        let view = PDFThumbnailView()
        view.backgroundColor = NSColor.windowBackgroundColor
        holder.thumbnailView = view
        view.pdfView = holder.view
        return view
    }

    func updateNSView(_ nsView: PDFThumbnailView, context: Context) {
        holder.thumbnailView = nsView
        if nsView.pdfView !== holder.view {
            nsView.pdfView = holder.view
        }
    }
}

private struct PDFViewRepresentable: NSViewRepresentable {
    let url: URL
    let isContinuous: Bool
    @Binding var info: String?
    @Binding var failed: Bool
    @Binding var currentPageIndex: Int
    @Binding var pageCount: Int
    @Binding var scalePercent: Int
    let holder: PDFViewHolder

    func makeCoordinator() -> Coordinator {
        Coordinator(info: $info, failed: $failed, currentPageIndex: $currentPageIndex, pageCount: $pageCount, scalePercent: $scalePercent)
    }

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.displayMode = isContinuous ? .singlePageContinuous : .singlePage
        view.autoScales = true
        holder.view = view
        context.coordinator.attach(to: view)
        context.coordinator.load(url: url, into: view)
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        holder.view = view
        if let thumbnailView = holder.thumbnailView, thumbnailView.pdfView !== view {
            thumbnailView.pdfView = view
        }
        if (view.displayMode == .singlePageContinuous) != isContinuous {
            let page = view.currentPage
            view.displayMode = isContinuous ? .singlePageContinuous : .singlePage
            view.autoScales = true
            if let page {
                view.go(to: page)
            }
        }
        guard view.document?.documentURL != url else { return }
        view.autoScales = true
        context.coordinator.load(url: url, into: view)
    }

    static func dismantleNSView(_ nsView: PDFView, coordinator: Coordinator) {
        coordinator.cancel()
        nsView.document = nil
    }

    @MainActor
    final class Coordinator {
        @Binding var info: String?
        @Binding var failed: Bool
        @Binding var currentPageIndex: Int
        @Binding var pageCount: Int
        @Binding var scalePercent: Int
        private var task: Task<Void, Never>?
        private var generation = 0
        private var currentURL: URL?
        private var observers: [NSObjectProtocol] = []
        private weak var attachedView: PDFView?

        init(info: Binding<String?>, failed: Binding<Bool>, currentPageIndex: Binding<Int>, pageCount: Binding<Int>, scalePercent: Binding<Int>) {
            _info = info
            _failed = failed
            _currentPageIndex = currentPageIndex
            _pageCount = pageCount
            _scalePercent = scalePercent
        }

        func cancel() {
            generation += 1
            task?.cancel()
            task = nil
            removeObservers()
            attachedView = nil
        }

        func attach(to view: PDFView) {
            guard attachedView !== view else { return }
            removeObservers()
            attachedView = view
            let names: [NSNotification.Name] = [.PDFViewPageChanged, .PDFViewScaleChanged, .PDFViewDocumentChanged, .PDFDocumentDidUnlock]
            for name in names {
                let updateInfo = name == .PDFViewDocumentChanged || name == .PDFDocumentDidUnlock
                let token = NotificationCenter.default.addObserver(
                    forName: name,
                    object: name == .PDFDocumentDidUnlock ? nil : view,
                    queue: .main
                ) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        guard let self, let pdfView = self.attachedView else { return }
                        self.syncState(from: pdfView, updateInfo: updateInfo)
                    }
                }
                observers.append(token)
            }
        }

        private func removeObservers() {
            observers.forEach { NotificationCenter.default.removeObserver($0) }
            observers = []
        }

        func load(url: URL, into view: PDFView) {
            generation += 1
            let gen = generation
            currentURL = url
            task?.cancel()
            task = Task { @MainActor [weak self] in
                guard let self, self.generation == gen, !Task.isCancelled else { return }
                guard let document = PDFDocument(url: url) else {
                    view.document = nil
                    self.fail(gen: gen)
                    return
                }
                if document.isLocked {
                    view.document = document
                    self.failed = false
                    self.info = Self.sizeText(url: url)
                    self.syncState(from: view)
                    return
                }
                guard document.pageCount > 0 else {
                    view.document = nil
                    self.fail(gen: gen)
                    return
                }
                view.document = document
                self.failed = false
                self.info = Self.sizeText(url: url)
                self.syncState(from: view)
            }
        }

        private func syncState(from view: PDFView, updateInfo: Bool = false) {
            if let document = view.document {
                if document.isLocked {
                    pageCount = 0
                    currentPageIndex = 0
                } else {
                    pageCount = document.pageCount
                    if let currentPage = view.currentPage {
                        currentPageIndex = document.index(for: currentPage)
                    }
                }
            } else {
                pageCount = 0
                currentPageIndex = 0
            }
            if view.scaleFactor > 0 {
                scalePercent = Int((view.scaleFactor * 100).rounded())
            }
            if updateInfo, let currentURL {
                info = Self.sizeText(url: currentURL)
            }
        }

        private func fail(gen: Int) {
            guard generation == gen else { return }
            failed = true
            info = nil
            pageCount = 0
            currentPageIndex = 0
        }

        private static func sizeText(url: URL) -> String? {
            guard let fileSize = ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value, fileSize > 0 else {
                return nil
            }
            return ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file)
        }
    }
}
