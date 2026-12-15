import AppKit
import ImageIO
import SwiftUI

enum AssetCatalogCreateKind {
    case image
    case color
    case folder
}

struct AssetCatalogPendingRemoval {
    let assetPath: String
    let attribute: String
    let mode: String
    let removedFiles: [URL]
}

final class AssetColorPanelTarget: NSObject {
    var handler: ((NSColor) -> Void)?

    @objc func colorChanged(_ sender: Any?) {
        guard let panel = sender as? NSColorPanel else { return }
        handler?(panel.color)
    }
}

@MainActor
final class AssetCatalogUIRegistry {
    static let shared = AssetCatalogUIRegistry()

    private var sessionsByPath: [String: AssetCatalogSession] = [:]

    func register(_ session: AssetCatalogSession) {
        sessionsByPath[session.url.path] = session
    }

    func unregister(_ session: AssetCatalogSession) {
        guard sessionsByPath[session.url.path] === session else { return }
        sessionsByPath.removeValue(forKey: session.url.path)
    }

    func session(for catalog: URL) -> AssetCatalogSession? {
        sessionsByPath[catalog.standardizedFileURL.path]
    }
}

@MainActor
@Observable
final class AssetCatalogSession {
    struct Row: Identifiable {
        let path: String
        let url: URL
        let name: String
        let depth: Int
        let isFolder: Bool
        let folder: AssetCatalog.Folder?
        let asset: AssetCatalog.Asset?
        let hasChildren: Bool

        var id: String { path }
    }

    let url: URL
    var editor: AssetCatalogEditor?
    var filter = ""
    var expandedPaths: Set<String> = []
    var renamingPath: String?
    var renameText = ""
    var renameError: String?
    var nameDraft = ""
    var nameError: String?
    var selectedWellKey: String?
    var selectedColorSlot = AssetColorSlot()
    var pendingRemoval: AssetCatalogPendingRemoval?
    var attributeError: String?
    var canvasError: String?
    var listError: String?
    var loadError: String?

    @ObservationIgnored var environmentUndoManager: UndoManager?
    @ObservationIgnored var windowUndoManager: UndoManager?
    @ObservationIgnored var windowCaptureResolved = false
    @ObservationIgnored let colorPanelTarget = AssetColorPanelTarget()
    @ObservationIgnored var panelColorTask: Task<Void, Never>?
    @ObservationIgnored var panelSlot: AssetColorSlot?
    @ObservationIgnored var panelSetURL: URL?

    init(url: URL) {
        self.url = url.standardizedFileURL
        expandedPaths = [self.url.path]
        colorPanelTarget.handler = { [weak self] color in
            Task { @MainActor [weak self] in
                self?.panelColorChanged(color)
            }
        }
    }

    var catalog: AssetCatalog? { editor?.catalog }

    func open(environmentUndoManager: UndoManager?) async {
        guard editor == nil else { return }
        loadError = nil
        self.environmentUndoManager = environmentUndoManager
        for _ in 0..<20 {
            if windowCaptureResolved { break }
            try? await Task.sleep(for: .milliseconds(50))
        }
        let manager = windowUndoManager ?? environmentUndoManager
        do {
            let opened = try await AssetCatalogEditor.open(url: url, undoManager: manager)
            editor = opened
            if opened.selectedPath == nil {
                opened.selectedPath = url.path
            }
            expandedPaths.insert(url.path)
            syncNameDraft()
            if !opened.catalog.loadIssues.isEmpty {
                listError = opened.catalog.loadIssues.joined(separator: " ")
            }
        } catch {
            loadError = error.localizedDescription
        }
    }

    func captureWindowUndoManager(_ manager: UndoManager?) async {
        windowUndoManager = manager
        windowCaptureResolved = true
        guard let editor, let manager, manager !== editor.undoManager,
              !editor.canUndo, !editor.canRedo else { return }
        do {
            let opened = try await AssetCatalogEditor.open(url: url, undoManager: manager)
            opened.selectedPath = editor.selectedPath
            self.editor = opened
            syncNameDraft()
        } catch {
            listError = error.localizedDescription
        }
    }

    static func wellKey(idiom: String, scale: String?, dark: Bool) -> String {
        "\(idiom)|\(scale ?? "single")|\(dark ? "dark" : "any")"
    }

    static func wellKey(for slot: AssetImageSlot) -> String {
        wellKey(idiom: slot.idiom, scale: slot.scale, dark: slot.dark)
    }

    func findFolder(_ folder: AssetCatalog.Folder, path: String) -> AssetCatalog.Folder? {
        if folder.url.standardizedFileURL.path == path { return folder }
        for child in folder.folders {
            if let match = findFolder(child, path: path) { return match }
        }
        return nil
    }

    func findAsset(_ folder: AssetCatalog.Folder, path: String) -> AssetCatalog.Asset? {
        if let match = folder.assets.first(where: { $0.url.standardizedFileURL.path == path }) {
            return match
        }
        for child in folder.folders {
            if let match = findAsset(child, path: path) { return match }
        }
        return nil
    }

    func selectedFolder() -> AssetCatalog.Folder? {
        guard let catalog, let selectedPath = editor?.selectedPath else { return nil }
        return findFolder(catalog.root, path: selectedPath)
    }

    func selectedAsset() -> AssetCatalog.Asset? {
        guard let catalog, let selectedPath = editor?.selectedPath else { return nil }
        return findAsset(catalog.root, path: selectedPath)
    }

    func selectedURL() -> URL? {
        guard let selectedPath = editor?.selectedPath else { return nil }
        return URL(fileURLWithPath: selectedPath)
    }

    func selectedFolderURL() -> URL {
        if let folder = selectedFolder() { return folder.url }
        if let asset = selectedAsset() { return asset.url.deletingLastPathComponent() }
        return url
    }

    func select(path: String?) {
        guard path != editor?.selectedPath else { return }
        editor?.selectedPath = path
        selectedWellKey = nil
        pendingRemoval = nil
        attributeError = nil
        canvasError = nil
        nameError = nil
        selectedColorSlot = AssetColorSlot()
        syncNameDraft()
    }

    func moveSelection(by delta: Int) {
        let rows = visibleRows()
        guard !rows.isEmpty else { return }
        let currentIndex = rows.firstIndex { $0.path == editor?.selectedPath }
        let base = currentIndex ?? (delta > 0 ? -1 : rows.count)
        let next = min(max(base + delta, 0), rows.count - 1)
        select(path: rows[next].path)
    }

    func syncNameDraft() {
        let newName: String?
        if let asset = selectedAsset() {
            newName = asset.name
        } else if let folder = selectedFolder() {
            newName = folder.name
        } else {
            newName = nil
        }
        if let newName, nameDraft != newName {
            nameDraft = newName
        }
    }

    func toggleExpanded(_ path: String) {
        if expandedPaths.contains(path) {
            expandedPaths.remove(path)
        } else {
            expandedPaths.insert(path)
        }
    }

    func expandAncestors(of item: URL) {
        var current = item.standardizedFileURL
        while current.path != url.path {
            current = current.deletingLastPathComponent()
            expandedPaths.insert(current.path)
            if current.path == url.path { break }
        }
        expandedPaths.insert(url.path)
    }

    func visibleRows() -> [Row] {
        guard let catalog else { return [] }
        let query = filter.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !query.isEmpty {
            guard let filtered = filteredFolder(catalog.root, query: query) else { return [] }
            return flatten(filtered, depth: 0, forceExpand: true)
        }
        return flatten(catalog.root, depth: 0, forceExpand: false)
    }

    private func flatten(_ folder: AssetCatalog.Folder, depth: Int, forceExpand: Bool) -> [Row] {
        let path = folder.url.standardizedFileURL.path
        let hasChildren = !folder.folders.isEmpty || !folder.assets.isEmpty
        let expanded = forceExpand || expandedPaths.contains(path)
        var rows = [Row(
            path: path,
            url: folder.url,
            name: folder.name,
            depth: depth,
            isFolder: true,
            folder: folder,
            asset: nil,
            hasChildren: hasChildren
        )]
        guard expanded else { return rows }
        for child in folder.folders {
            rows.append(contentsOf: flatten(child, depth: depth + 1, forceExpand: forceExpand))
        }
        let childDepth = depth + 1
        for asset in folder.assets {
            rows.append(Row(
                path: asset.url.standardizedFileURL.path,
                url: asset.url,
                name: asset.name,
                depth: childDepth,
                isFolder: false,
                folder: nil,
                asset: asset,
                hasChildren: false
            ))
        }
        return rows
    }

    private func filteredFolder(_ folder: AssetCatalog.Folder, query: String) -> AssetCatalog.Folder? {
        let folderMatches = folder.name.localizedCaseInsensitiveContains(query)
        let assets = folderMatches
            ? folder.assets
            : folder.assets.filter {
                $0.name.localizedCaseInsensitiveContains(query) || $0.kind.rawValue.localizedCaseInsensitiveContains(query)
            }
        let folders = folderMatches
            ? folder.folders
            : folder.folders.compactMap { filteredFolder($0, query: query) }
        guard folderMatches || !assets.isEmpty || !folders.isEmpty else { return nil }
        return AssetCatalog.Folder(
            id: folder.id,
            name: folder.name,
            url: folder.url,
            folders: folders,
            assets: assets,
            providesNamespace: folder.providesNamespace
        )
    }

    func createViaPlus(kind: AssetCatalogCreateKind) async {
        await create(kind: kind, in: selectedFolderURL())
    }

    func createInFolder(_ folder: URL, kind: AssetCatalogCreateKind) async {
        await create(kind: kind, in: folder)
    }

    private func create(kind: AssetCatalogCreateKind, in parent: URL) async {
        guard let editor else { return }
        do {
            let created: URL
            switch kind {
            case .image:
                created = try await editor.createImageSet(in: parent)
            case .color:
                created = try await editor.createColorSet(in: parent)
            case .folder:
                created = try await editor.createFolder(in: parent)
            }
            expandAncestors(of: created)
            expandedPaths.insert(parent.standardizedFileURL.path)
            renamingPath = created.path
            renameText = AssetCatalog.displayName(forDirectoryAt: created)
            renameError = nil
            selectedWellKey = nil
            pendingRemoval = nil
            syncNameDraft()
        } catch {
            listError = error.localizedDescription
        }
    }

    func beginRename(_ item: URL) {
        renamingPath = item.standardizedFileURL.path
        renameText = AssetCatalog.displayName(forDirectoryAt: item)
        renameError = nil
    }

    func cancelRename() {
        renamingPath = nil
        renameError = nil
    }

    func commitListRename() async {
        guard let renamingPath else { return }
        await renameItem(URL(fileURLWithPath: renamingPath), to: renameText, inList: true)
    }

    func commitNameDraft() async {
        if let asset = selectedAsset() {
            await renameItem(asset.url, to: nameDraft, inList: false)
        } else if let folder = selectedFolder(), folder.id != "" {
            await renameItem(folder.url, to: nameDraft, inList: false)
        }
    }

    func renameItem(_ item: URL, to name: String, inList: Bool) async {
        guard let editor else { return }
        do {
            let destination = try await editor.rename(item, to: name)
            expandAncestors(of: destination)
            if inList {
                renamingPath = nil
                renameError = nil
                listError = nil
            } else {
                nameError = nil
            }
            syncNameDraft()
        } catch {
            if inList {
                renameError = error.localizedDescription
                listError = error.localizedDescription
            } else {
                nameError = error.localizedDescription
            }
        }
    }

    func deleteItem(_ item: URL) async {
        guard let editor else { return }
        do {
            try await editor.delete(item)
            if renamingPath == item.standardizedFileURL.path {
                cancelRename()
            }
            pendingRemoval = nil
            selectedWellKey = nil
        } catch {
            listError = error.localizedDescription
        }
    }

    @discardableResult
    func moveItem(_ item: URL, into folder: URL) async -> Bool {
        guard let editor else { return false }
        do {
            let destination = try await editor.move(item, into: folder)
            expandAncestors(of: destination)
            listError = nil
            return true
        } catch {
            listError = error.localizedDescription
            return false
        }
    }

    func showInFinder(_ item: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([item])
    }

    func selectWell(_ slot: AssetImageSlot) {
        selectedWellKey = Self.wellKey(for: slot)
    }

    func dropImage(_ file: URL, slot: AssetImageSlot, in imageSet: URL) async {
        guard let editor else { return }
        do {
            try await editor.setImageFile(file, for: slot, in: imageSet)
            selectedWellKey = Self.wellKey(for: slot)
            canvasError = nil
        } catch {
            canvasError = error.localizedDescription
        }
    }

    func clearWell(slot: AssetImageSlot, in imageSet: URL) async {
        guard let editor else { return }
        do {
            try await editor.clearImageSlot(slot, in: imageSet)
            canvasError = nil
        } catch {
            canvasError = error.localizedDescription
        }
    }

    @discardableResult
    func applyScales(_ mode: AssetCatalogEditor.ScalesMode, in imageSet: URL, confirm: Bool) async -> AssetCatalogEditor.AttributeChange? {
        guard let editor else { return nil }
        do {
            let change = try await editor.setImageScales(mode, in: imageSet, confirmFileRemoval: confirm)
            switch change {
            case .applied:
                pendingRemoval = nil
            case let .needsConfirmation(files):
                pendingRemoval = AssetCatalogPendingRemoval(
                    assetPath: imageSet.standardizedFileURL.path,
                    attribute: "scales",
                    mode: mode == .single ? "single" : "individual",
                    removedFiles: files
                )
            }
            attributeError = nil
            return change
        } catch {
            attributeError = error.localizedDescription
            return nil
        }
    }

    @discardableResult
    func applyImageAppearances(_ mode: AssetCatalogEditor.AppearanceMode, in imageSet: URL, confirm: Bool) async -> AssetCatalogEditor.AttributeChange? {
        guard let editor else { return nil }
        do {
            let change = try await editor.setImageAppearances(mode, in: imageSet, confirmFileRemoval: confirm)
            switch change {
            case .applied:
                pendingRemoval = nil
            case let .needsConfirmation(files):
                pendingRemoval = AssetCatalogPendingRemoval(
                    assetPath: imageSet.standardizedFileURL.path,
                    attribute: "appearances",
                    mode: mode == .dark ? "dark" : "none",
                    removedFiles: files
                )
            }
            attributeError = nil
            return change
        } catch {
            attributeError = error.localizedDescription
            return nil
        }
    }

    func applyRenderAs(_ intent: AssetCatalogEditor.RenderIntent, in imageSet: URL) async {
        guard let editor else { return }
        do {
            try await editor.setRenderAs(intent, in: imageSet)
            attributeError = nil
        } catch {
            attributeError = error.localizedDescription
        }
    }

    func applyPreservesVector(_ preserves: Bool, in imageSet: URL) async {
        guard let editor else { return }
        do {
            try await editor.setPreservesVector(preserves, in: imageSet)
            attributeError = nil
        } catch {
            attributeError = error.localizedDescription
        }
    }

    func applyColorAppearances(_ mode: AssetCatalogEditor.AppearanceMode, in colorSet: URL) async {
        guard let editor else { return }
        do {
            try await editor.setColorAppearances(mode, in: colorSet)
            attributeError = nil
        } catch {
            attributeError = error.localizedDescription
        }
    }

    func applyProvidesNamespace(_ provides: Bool, in folder: URL) async {
        guard let editor else { return }
        do {
            try await editor.setProvidesNamespace(provides, in: folder)
            attributeError = nil
        } catch {
            attributeError = error.localizedDescription
        }
    }

    func confirmRemoval() async {
        guard let pendingRemoval else { return }
        let setURL = URL(fileURLWithPath: pendingRemoval.assetPath)
        if pendingRemoval.attribute == "scales" {
            await applyScales(pendingRemoval.mode == "single" ? .single : .individual, in: setURL, confirm: true)
        } else {
            await applyImageAppearances(pendingRemoval.mode == "dark" ? .dark : .none, in: setURL, confirm: true)
        }
    }

    func cancelRemoval() {
        pendingRemoval = nil
    }

    func selectColorSlot(_ slot: AssetColorSlot) {
        selectedColorSlot = slot
    }

    func color(for slot: AssetColorSlot, in asset: AssetCatalog.Asset) -> AssetCatalog.Asset.Color? {
        asset.colors.first { ($0.appearance == "dark") == slot.dark }
    }

    func colorValue(for slot: AssetColorSlot, in setURL: URL) -> AssetColorValue? {
        guard let catalog,
              let asset = findAsset(catalog.root, path: setURL.standardizedFileURL.path),
              let color = color(for: slot, in: asset),
              !color.isSystemColor else { return nil }
        return AssetColorValue(
            red: color.red,
            green: color.green,
            blue: color.blue,
            alpha: color.alpha,
            colorSpace: color.colorSpace ?? "srgb"
        )
    }

    func openColorWell(slot: AssetColorSlot, in colorSet: URL) {
        selectedColorSlot = slot
        panelSlot = slot
        panelSetURL = colorSet
        let panel = NSColorPanel.shared
        panel.showsAlpha = true
        if let current = colorValue(for: slot, in: colorSet), let nsColor = Self.nsColor(from: current) {
            panel.color = nsColor
        }
        panel.setTarget(colorPanelTarget)
        panel.setAction(#selector(AssetColorPanelTarget.colorChanged(_:)))
        panel.orderFrontRegardless()
        attributeError = nil
    }

    func closeColorPanel() {
        panelColorTask?.cancel()
        panelColorTask = nil
        NSColorPanel.shared.orderOut(nil)
    }

    func panelColorChanged(_ color: NSColor) {
        guard let panelSlot, let panelSetURL else { return }
        let space = colorValue(for: panelSlot, in: panelSetURL)?.colorSpace ?? "srgb"
        guard let value = Self.colorValue(from: color, colorSpace: space) else { return }
        let slot = panelSlot
        let setURL = panelSetURL
        panelColorTask?.cancel()
        panelColorTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await self?.applyColor(value, slot: slot, in: setURL)
        }
    }

    @discardableResult
    func applyColor(_ value: AssetColorValue, slot: AssetColorSlot, in colorSet: URL) async -> Bool {
        guard let editor else { return false }
        selectedColorSlot = slot
        do {
            try await editor.setColor(value, for: slot, in: colorSet)
            canvasError = nil
            attributeError = nil
            return true
        } catch {
            canvasError = error.localizedDescription
            return false
        }
    }

    func applyColorSpace(_ space: String, in colorSet: URL) async {
        let slot = selectedColorSlot
        guard var value = colorValue(for: slot, in: colorSet) else { return }
        value.colorSpace = space
        await applyColor(value, slot: slot, in: colorSet)
    }

    func undo() async {
        guard let editor else { return }
        do {
            _ = try await editor.undoLast()
            pendingRemoval = nil
            selectedWellKey = nil
            syncNameDraft()
        } catch {
            attributeError = error.localizedDescription
        }
    }

    func redo() async {
        guard let editor else { return }
        do {
            _ = try await editor.redoLast()
            pendingRemoval = nil
            selectedWellKey = nil
            syncNameDraft()
        } catch {
            attributeError = error.localizedDescription
        }
    }

    static func nsColor(from value: AssetColorValue) -> NSColor? {
        if value.colorSpace.lowercased() == "display-p3",
           let colorSpace = CGColorSpace(name: CGColorSpace.displayP3),
           let cgColor = CGColor(colorSpace: colorSpace, components: [value.red, value.green, value.blue, value.alpha]) {
            return NSColor(cgColor: cgColor)
        }
        return NSColor(
            srgbRed: CGFloat(value.red),
            green: CGFloat(value.green),
            blue: CGFloat(value.blue),
            alpha: CGFloat(value.alpha)
        )
    }

    static func colorValue(from color: NSColor, colorSpace: String) -> AssetColorValue? {
        let target: NSColorSpace = colorSpace.lowercased() == "display-p3" ? .displayP3 : .sRGB
        guard let converted = color.usingColorSpace(target) else { return nil }
        return AssetColorValue(
            red: Double(converted.redComponent),
            green: Double(converted.greenComponent),
            blue: Double(converted.blueComponent),
            alpha: Double(converted.alphaComponent),
            colorSpace: target == .displayP3 ? "display-p3" : "srgb"
        )
    }

    func stateJSON() -> [String: Any] {
        let panelColorHex: Any = {
            guard let converted = NSColorPanel.shared.color.usingColorSpace(.sRGB) else { return NSNull() }
            let r = Int((converted.redComponent * 255).rounded())
            let g = Int((converted.greenComponent * 255).rounded())
            let b = Int((converted.blueComponent * 255).rounded())
            return String(format: "#%02X%02X%02X", r, g, b)
        }()
        let pending: Any = pendingRemoval.map { pending in
            [
                "assetPath": pending.assetPath,
                "attribute": pending.attribute,
                "mode": pending.mode,
                "removedFiles": pending.removedFiles.map(\.path),
            ] as [String: Any]
        } ?? NSNull()
        return [
            "catalog": url.path,
            "selectedPath": editor?.selectedPath ?? NSNull(),
            "filter": filter,
            "expandedPaths": Array(expandedPaths).sorted(),
            "renamingPath": renamingPath ?? NSNull(),
            "renameText": renameText,
            "renameError": renameError ?? NSNull(),
            "nameDraft": nameDraft,
            "nameError": nameError ?? NSNull(),
            "selectedWell": selectedWellKey ?? NSNull(),
            "selectedColorSlot": [
                "idiom": selectedColorSlot.idiom,
                "dark": selectedColorSlot.dark,
            ],
            "pendingRemoval": pending,
            "attributeError": attributeError ?? NSNull(),
            "canvasError": canvasError ?? NSNull(),
            "listError": listError ?? NSNull(),
            "canUndo": editor?.canUndo ?? false,
            "canRedo": editor?.canRedo ?? false,
            "hasEnvironmentUndoManager": environmentUndoManager != nil,
            "hasWindowUndoManager": windowUndoManager != nil,
            "editorUsesWindowUndoManager": editor?.undoManager != nil && editor?.undoManager === windowUndoManager,
            "editorUsesEnvironmentUndoManager": editor?.undoManager != nil && editor?.undoManager === environmentUndoManager,
            "panelVisible": NSColorPanel.shared.isVisible,
            "panelColor": panelColorHex,
            "visibleRows": visibleRows().map { row in
                [
                    "path": row.path,
                    "name": row.name,
                    "depth": row.depth,
                    "kind": row.isFolder ? "folder" : (row.asset?.kind.rawValue ?? "asset"),
                ] as [String: Any]
            },
            "tree": editor?.treeJSON() ?? [:],
        ]
    }
}

struct AssetCatalogView: View {
    let url: URL

    @Environment(\.undoManager) private var environmentUndoManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var session: AssetCatalogSession
    @FocusState private var focusedField: String?
    @State private var dropTargetedPath: String?
    @State private var hoveringPath: String?
    @State private var pendingDeleteRow: AssetCatalogSession.Row?
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    private var chrome: ChromeText { ChromeText(fontSize: ChromeText.clamp(chromeFontSize)) }

    init(url: URL) {
        self.url = url.standardizedFileURL
        _session = State(initialValue: AssetCatalogSession(url: url))
    }

    private var deleteTitle: String {
        "Delete \u{201C}\(pendingDeleteRow?.name ?? "")\u{201D}?"
    }

    var body: some View {
        ZStack {
            if session.editor != nil {
                content
            } else if let loadError = session.loadError {
                PaneEmptyState(
                    title: "Couldn't Open Asset Catalog",
                    systemImage: "exclamationmark.triangle",
                    message: loadError
                ) {
                    Button("Try Again") {
                        Task { await session.open(environmentUndoManager: environmentUndoManager) }
                    }
                    .accessibilityIdentifier("assetCatalog.loadError.retry")
                }
                .accessibilityIdentifier("assetCatalog.loadError")
            } else {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            AssetCatalogWindowCapture { manager in
                Task { @MainActor in
                    await session.captureWindowUndoManager(manager)
                }
            }
            .frame(width: 1, height: 1)
        }
        .confirmationDialog(
            deleteTitle,
            isPresented: Binding(
                get: { pendingDeleteRow != nil },
                set: { if !$0 { pendingDeleteRow = nil } }
            ),
            presenting: pendingDeleteRow
        ) { row in
            Button("Delete", role: .destructive) {
                pendingDeleteRow = nil
                Task { await session.deleteItem(row.url) }
            }
            .accessibilityIdentifier("assetCatalog.delete.confirm")
        } message: { row in
            Text(row.isFolder ? "The folder and everything in it are removed from the catalog." : "\u{201C}\(row.name)\u{201D} is removed from the catalog.")
        }
        .task {
            await session.open(environmentUndoManager: environmentUndoManager)
            AssetCatalogUIRegistry.shared.register(session)
        }
        .onAppear {
            AssetCatalogUIRegistry.shared.register(session)
        }
        .onDisappear {
            AssetCatalogUIRegistry.shared.unregister(session)
            session.closeColorPanel()
        }
        .onChange(of: session.renamingPath) { _, newValue in
            if newValue != nil {
                DispatchQueue.main.async {
                    focusedField = "rename"
                }
            }
        }
        .onChange(of: session.selectedWellKey) { _, newValue in
            focusedField = newValue
        }
        .onChange(of: session.editor?.selectedPath) { _, _ in
            session.syncNameDraft()
        }
        .accessibilityIdentifier("assetCatalog")
    }

    @ViewBuilder
    private var content: some View {
        HStack(spacing: 0) {
            outlinePane
                .frame(width: chrome.scaled(230))
            Divider()
            centrePane
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            attributesPane
                .frame(width: chrome.scaled(240))
        }
    }

    private var outlinePane: some View {
        let rows = session.visibleRows()
        return VStack(spacing: 0) {
            if rows.isEmpty {
                VStack {
                    Spacer()
                    Text(session.filter.isEmpty ? "No Assets" : "No Matches")
                        .font(chrome.font(11))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(rows) { row in
                            rowView(row)
                        }
                    }
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .focusable()
                    .focused($focusedField, equals: "list")
                    .onKeyPress(.upArrow) {
                        session.moveSelection(by: -1)
                        return .handled
                    }
                    .onKeyPress(.downArrow) {
                        session.moveSelection(by: 1)
                        return .handled
                    }
                }
                .accessibilityIdentifier("assetCatalog.list")
            }
            if let listError = session.listError {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.circle")
                        .foregroundStyle(.red)
                    Text(listError)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        session.listError = nil
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Color.red.opacity(0.08))
            }
            Divider()
            bottomBar
        }
        .accessibilityIdentifier("assetCatalog.outline")
    }

    private var bottomBar: some View {
        HStack(spacing: 8) {
            Menu {
                Button("New Image Set") {
                    Task { await session.createViaPlus(kind: .image) }
                }
                Button("New Color Set") {
                    Task { await session.createViaPlus(kind: .color) }
                }
                Button("New Folder") {
                    Task { await session.createViaPlus(kind: .folder) }
                }
            } label: {
                Image(systemName: "plus")
                    .font(chrome.font(12))
            }
            .menuStyle(.borderlessButton)
            .help("New asset")
            .accessibilityLabel("New asset")
            .accessibilityIdentifier("assetCatalog.plus")
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(chrome.font(12))
                    .foregroundStyle(.secondary)
                TextField("Search", text: $session.filter)
                    .textFieldStyle(.plain)
                    .font(chrome.font(12))
                if !session.filter.isEmpty {
                    Button {
                        session.filter = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(chrome.font(12))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Clear search")
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 8)
            .frame(height: chrome.height(24))
            .background {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            }
            .accessibilityIdentifier("assetCatalog.search")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private func rowView(_ row: AssetCatalogSession.Row) -> some View {
        let isRenaming = session.renamingPath == row.path
        HStack(spacing: 6) {
            if row.isFolder && row.hasChildren {
                Button {
                    session.toggleExpanded(row.path)
                } label: {
                    Image(systemName: isFolderExpanded(row) ? "chevron.down" : "chevron.right")
                        .font(chrome.font(9, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: chrome.scaled(14), height: chrome.scaled(14))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isFolderExpanded(row) ? "Collapse \(row.name)" : "Expand \(row.name)")
            } else {
                Color.clear
                    .frame(width: chrome.scaled(14), height: chrome.scaled(14))
            }
            Image(systemName: rowIcon(row))
                .font(chrome.font(12))
                .foregroundStyle(.secondary)
                .frame(width: chrome.scaled(14))
            if isRenaming {
                TextField("Name", text: $session.renameText)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .focused($focusedField, equals: "rename")
                    .onSubmit {
                        Task { await session.commitListRename() }
                    }
                    .onExitCommand {
                        session.cancelRename()
                    }
                    .accessibilityIdentifier("assetCatalog.renameField")
            } else {
                Text(row.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if row.asset?.isReadOnly == true {
                    Image(systemName: "lock")
                        .font(chrome.font(9))
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Read only")
                }
            }
            Spacer(minLength: 0)
            if let asset = row.asset {
                AssetRowPreview(asset: asset)
            }
        }
        .padding(.leading, 10 + CGFloat(row.depth) * 16)
        .padding(.trailing, 10)
        .frame(minHeight: chrome.height(24))
        .contentShape(Rectangle())
        .sidebarRowSelection(
            isSelected: session.editor?.selectedPath == row.path,
            isHovered: hoveringPath == row.path
        )
        .onTapGesture {
            session.select(path: row.path)
            if !isRenaming {
                focusedField = "list"
            }
        }
        .onHover { hovering in
            hoveringPath = hovering ? row.path : nil
        }
        .draggable(row.url)
        .accessibilityAddTraits(session.editor?.selectedPath == row.path ? [.isSelected] : [])
        .dropDestination(for: URL.self, action: { urls, _ in
            handleFolderDrop(urls, row: row)
        }, isTargeted: { targeted in
            if row.isFolder {
                dropTargetedPath = targeted ? row.path : nil
            }
        })
        .overlay {
            if row.isFolder && dropTargetedPath == row.path {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 1.5)
            }
        }
        .contextMenu {
            rowContextMenu(row)
        }
        .help(row.url.path)
        .accessibilityIdentifier(row.isFolder ? "assetCatalog.folder.\(row.name)" : "assetCatalog.row.\(row.name)")
    }

    private func isFolderExpanded(_ row: AssetCatalogSession.Row) -> Bool {
        if !session.filter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
        return session.expandedPaths.contains(row.path)
    }

    private func rowIcon(_ row: AssetCatalogSession.Row) -> String {
        if row.isFolder { return "folder" }
        return row.asset?.kind.icon ?? "doc"
    }

    @ViewBuilder
    private func rowContextMenu(_ row: AssetCatalogSession.Row) -> some View {
        let isRoot = row.path == session.url.path
        let isEditableAsset = row.asset?.isEditable ?? true
        if !isRoot && isEditableAsset {
            Button("Rename") {
                session.beginRename(row.url)
            }
            Button("Delete", role: .destructive) {
                pendingDeleteRow = row
            }
        }
        if row.isFolder {
            if !isRoot && isEditableAsset {
                Divider()
            }
            Button("New Image Set") {
                Task { await session.createInFolder(row.url, kind: .image) }
            }
            Button("New Color Set") {
                Task { await session.createInFolder(row.url, kind: .color) }
            }
            Button("New Folder") {
                Task { await session.createInFolder(row.url, kind: .folder) }
            }
        }
        if !isRoot || row.isFolder {
            Divider()
        }
        Button("Show in Finder") {
            session.showInFinder(row.url)
        }
    }

    private func handleFolderDrop(_ urls: [URL], row: AssetCatalogSession.Row) -> Bool {
        guard row.isFolder else {
            session.listError = "Can't move it there. Drop it on a folder."
            return false
        }
        let folderURL = row.url
        dropTargetedPath = nil
        guard let item = urls.first(where: { candidate in
            let standardized = candidate.standardizedFileURL
            guard standardized.path.hasPrefix(session.url.path + "/") else { return false }
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: standardized.path, isDirectory: &isDirectory) && isDirectory.boolValue
        }) else {
            if let candidate = urls.first,
               !candidate.standardizedFileURL.path.hasPrefix(session.url.path + "/") {
                session.listError = "Can't move it there. The item is outside this catalog."
            } else {
                session.listError = "Can't move it there. Drop a folder or set from this catalog."
            }
            return false
        }
        let itemURL = item.standardizedFileURL
        guard itemURL != folderURL,
              itemURL.deletingLastPathComponent().path != folderURL.standardizedFileURL.path else {
            session.listError = itemURL == folderURL
                ? "Can't move it there. An item can't move into itself."
                : "Can't move it there. It's already in that folder."
            return true
        }
        Task { @MainActor in
            await session.moveItem(itemURL, into: folderURL)
        }
        return true
    }

    private var centrePane: some View {
        VStack(alignment: .leading, spacing: 0) {
            centreHeader
            if let canvasError = session.canvasError {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.circle")
                        .foregroundStyle(.red)
                    Text(canvasError)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        session.canvasError = nil
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss")
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }
            Divider()
            centreContent
        }
        .accessibilityIdentifier("assetCatalog.detail")
    }

    private var centreHeader: some View {
        let asset = session.selectedAsset()
        let folder = session.selectedFolder()
        let title = asset?.name ?? folder?.name ?? session.url.deletingPathExtension().lastPathComponent
        let subtitle: String? = {
            if let asset { return asset.kind.rawValue }
            if let folder, folder.id.isEmpty { return "Asset Catalog" }
            return nil
        }()
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(chrome.font(13, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.middle)
            if let subtitle {
                Text(subtitle)
                    .font(chrome.font(11))
                    .foregroundStyle(.secondary)
            }
            if asset?.isReadOnly == true {
                HStack(spacing: 4) {
                    Image(systemName: "lock")
                        .font(chrome.font(9, weight: .semibold))
                    Text("Read Only")
                        .font(chrome.font(10, weight: .medium))
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                }
                .accessibilityLabel("Read only")
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 12)
        .accessibilityIdentifier("assetCatalog.header")
    }

    @ViewBuilder
    private var centreContent: some View {
        if session.editor?.selectedPath == nil {
            PaneEmptyState(
                title: "No Asset Selected",
                systemImage: "photo.on.rectangle.angled",
                message: "Select an asset in the list."
            )
        } else if let folder = session.selectedFolder() {
            folderContent(folder)
        } else if let asset = session.selectedAsset() {
            assetContent(asset)
        } else {
            PaneEmptyState(
                title: "No Asset Selected",
                systemImage: "photo.on.rectangle.angled",
                message: "Select an asset in the list."
            )
        }
    }

    @ViewBuilder
    private func folderContent(_ folder: AssetCatalog.Folder) -> some View {
        if folder.assets.isEmpty && folder.folders.isEmpty {
            PaneEmptyState(
                title: "No Assets",
                systemImage: "photo.on.rectangle.angled",
                message: folder.id.isEmpty
                    ? "Add an image set, color set or folder to this catalog."
                    : "Add an image set, color set or folder to this folder."
            ) {
                HStack(spacing: 8) {
                    Button("New Image Set") {
                        Task { await session.createInFolder(folder.url, kind: .image) }
                    }
                    Button("New Color Set") {
                        Task { await session.createInFolder(folder.url, kind: .color) }
                    }
                    Button("New Folder") {
                        Task { await session.createInFolder(folder.url, kind: .folder) }
                    }
                }
            }
        } else {
            ScrollView {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 112, maximum: 150), spacing: 16)],
                    alignment: .leading,
                    spacing: 16
                ) {
                    ForEach(folder.folders) { child in
                        FolderTile(folder: child, chrome: chrome) {
                            session.select(path: child.url.standardizedFileURL.path)
                        }
                    }
                    ForEach(folder.assets) { asset in
                        AssetTile(asset: asset, chrome: chrome) {
                            session.select(path: asset.url.standardizedFileURL.path)
                        }
                    }
                }
                .padding(16)
            }
            .accessibilityIdentifier("assetCatalog.grid")
        }
    }

    @ViewBuilder
    private func assetContent(_ asset: AssetCatalog.Asset) -> some View {
        if asset.setExtension == "imageset" {
            imageSetContent(asset, editable: true)
        } else if asset.kind == .color {
            colorContent(asset, editable: asset.isEditable)
        } else {
            readOnlyContent(asset)
        }
    }

    @ViewBuilder
    private func readOnlyContent(_ asset: AssetCatalog.Asset) -> some View {
        if !asset.images.isEmpty {
            imageSetContent(asset, editable: false)
        } else if !asset.files.isEmpty {
            ScrollView {
                fileList(asset.files)
                    .padding(16)
            }
        } else {
            PaneEmptyState(
                title: "No Contents",
                systemImage: "square.dashed",
                message: "This set has no files."
            )
        }
    }

    private func fileList(_ files: [URL]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(files.enumerated()), id: \.offset) { index, file in
                FileRow(url: file, chrome: chrome)
                if index < files.count - 1 {
                    Divider()
                }
            }
        }
        .background {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        }
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08))
        }
    }

    @ViewBuilder
    private func imageSetContent(_ asset: AssetCatalog.Asset, editable: Bool) -> some View {
        if asset.images.isEmpty {
            PaneEmptyState(
                title: "No Contents",
                systemImage: "square.dashed",
                message: "This set has no image slots."
            )
        } else {
            let groups = imageWellGroups(asset)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                        VStack(alignment: .leading, spacing: 8) {
                            if groups.count > 1 {
                                Text(groupLabel(group, groups: groups))
                                    .font(chrome.font(11, weight: .semibold))
                                    .foregroundStyle(.secondary)
                            }
                            HStack(spacing: 12) {
                                ForEach(group.entries) { entry in
                                    ImageWellView(
                                        asset: asset,
                                        entry: entry,
                                        editable: editable,
                                        session: session,
                                        chrome: chrome,
                                        wellFocusKey: $focusedField,
                                        reduceMotion: reduceMotion
                                    )
                                    .frame(maxWidth: .infinity)
                                }
                            }
                        }
                    }
                }
                .padding(16)
            }
            .accessibilityIdentifier("assetCatalog.wells")
        }
    }

    private struct ImageWellGroup: Identifiable {
        let idiom: String
        let dark: Bool
        let entries: [AssetCatalog.Asset.Image]
        var id: String { "\(idiom)|\(dark ? "dark" : "any")" }
    }

    private func imageWellGroups(_ asset: AssetCatalog.Asset) -> [ImageWellGroup] {
        var idioms: [String] = []
        for image in asset.images {
            let idiom = image.idiom ?? "universal"
            if !idioms.contains(idiom) {
                idioms.append(idiom)
            }
        }
        idioms.sort {
            let leftRank = $0 == "universal" ? 0 : 1
            let rightRank = $1 == "universal" ? 0 : 1
            if leftRank != rightRank { return leftRank < rightRank }
            return $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
        var groups: [ImageWellGroup] = []
        for idiom in idioms {
            for dark in [false, true] {
                let entries = asset.images
                    .filter { ($0.idiom ?? "universal") == idiom && ($0.appearance == "dark") == dark }
                    .sorted { scaleRank($0.scale) < scaleRank($1.scale) }
                if !entries.isEmpty {
                    groups.append(ImageWellGroup(idiom: idiom, dark: dark, entries: entries))
                }
            }
        }
        return groups
    }

    private func groupLabel(_ group: ImageWellGroup, groups: [ImageWellGroup]) -> String {
        let idiomCount = Set(groups.map(\.idiom)).count
        if idiomCount > 1 {
            return "\(displayIdiom(group.idiom) ?? group.idiom) · \(group.dark ? "Dark Appearance" : "Any Appearance")"
        }
        return group.dark ? "Dark Appearance" : "Any Appearance"
    }

    private func scaleRank(_ scale: String?) -> Int {
        switch scale?.lowercased() {
        case "3x": return 3
        case "2x": return 2
        default: return 1
        }
    }

    private func colorContent(_ asset: AssetCatalog.Asset, editable: Bool) -> some View {
        let anyColor = asset.colors.first { $0.appearance != "dark" }
        let darkColor = asset.colors.first { $0.appearance == "dark" }
        var slots: [(slot: AssetColorSlot, color: AssetCatalog.Asset.Color?)] = [
            (AssetColorSlot(dark: false), anyColor)
        ]
        if asset.hasDarkAppearance || darkColor != nil {
            slots.append((AssetColorSlot(dark: true), darkColor))
        }
        return ScrollView {
            HStack(spacing: 12) {
                ForEach(Array(slots.enumerated()), id: \.offset) { _, item in
                    ColorSwatchWell(asset: asset, slot: item.slot, color: item.color, editable: editable, session: session, chrome: chrome)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(16)
        }
        .accessibilityIdentifier("assetCatalog.colorWells")
    }

    private var attributesPane: some View {
        Group {
            if let asset = session.selectedAsset() {
                assetAttributes(asset)
            } else if let folder = session.selectedFolder() {
                folderAttributes(folder)
            } else {
                PaneEmptyState(
                    title: "Select an Asset",
                    systemImage: "photo.on.rectangle.angled",
                    message: "Choose an asset to see its attributes."
                )
            }
        }
        .background(.regularMaterial)
        .accessibilityIdentifier("assetCatalog.inspector")
    }

    private func assetAttributes(_ asset: AssetCatalog.Asset) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                    GridRow {
                        AttributeLabel(text: "Name", chrome: chrome)
                        nameField(asset)
                    }
                    if let nameError = session.nameError {
                        GridRow {
                            Text("")
                            Text(nameError)
                                .font(.caption)
                                .foregroundStyle(.red)
                                .gridColumnAlignment(.leading)
                        }
                    }
                    if asset.setExtension == "imageset" {
                        GridRow {
                            AttributeLabel(text: "Scales", chrome: chrome)
                            Picker("Scales", selection: scalesBinding(asset)) {
                                Text("Individual").tag(AssetCatalogEditor.ScalesMode.individual)
                                Text("Single").tag(AssetCatalogEditor.ScalesMode.single)
                            }
                            .pickerStyle(.segmented)
.frame(width: chrome.scaled(112))
                            .labelsHidden()
                            .disabled(asset.imageScalesMode == "unknown")
                            .accessibilityIdentifier("assetCatalog.scales")
                        }
                        GridRow {
                            AttributeLabel(text: "Appearances", chrome: chrome)
                            Picker("Appearances", selection: imageAppearancesBinding(asset)) {
                                Text("None").tag(AssetCatalogEditor.AppearanceMode.none)
                                Text("Dark").tag(AssetCatalogEditor.AppearanceMode.dark)
                            }
                            .pickerStyle(.segmented)
.frame(width: chrome.scaled(112))
                            .labelsHidden()
                            .accessibilityIdentifier("assetCatalog.appearances")
                        }
                        GridRow {
                            AttributeLabel(text: "Render As", chrome: chrome)
                            Picker("Render As", selection: renderAsBinding(asset)) {
                                Text("Default").tag(AssetCatalogEditor.RenderIntent.default)
                                Text("Original").tag(AssetCatalogEditor.RenderIntent.original)
                                Text("Template").tag(AssetCatalogEditor.RenderIntent.template)
                            }
                            .labelsHidden()
                            .controlSize(.small)
                            .frame(width: chrome.scaled(112), alignment: .leading)
                            .accessibilityIdentifier("assetCatalog.renderAs")
                        }
                        GridRow {
                            AttributeLabel(text: "Vector Data", chrome: chrome)
                            Toggle("Preserve Vector Data", isOn: preservesVectorBinding(asset))
                                .toggleStyle(.switch)
                                .controlSize(.small)
                                .labelsHidden()
                                .help("Preserve Vector Data")
                                .accessibilityIdentifier("assetCatalog.preserveVector")
                        }
                    } else if asset.kind == .color && asset.isEditable {
                        GridRow {
                            AttributeLabel(text: "Appearances", chrome: chrome)
                            Picker("Appearances", selection: colorAppearancesBinding(asset)) {
                                Text("None").tag(AssetCatalogEditor.AppearanceMode.none)
                                Text("Dark").tag(AssetCatalogEditor.AppearanceMode.dark)
                            }
                            .pickerStyle(.segmented)
.frame(width: chrome.scaled(112))
                            .labelsHidden()
                            .accessibilityIdentifier("assetCatalog.colorAppearances")
                        }
                        let selectedColor = session.color(for: session.selectedColorSlot, in: asset)
                        GridRow {
                            AttributeLabel(text: "Color Space", chrome: chrome)
                            Picker("Color Space", selection: colorSpaceBinding(asset)) {
                                Text("sRGB").tag("srgb")
                                Text("P3").tag("display-p3")
                            }
                            .pickerStyle(.segmented)
.frame(width: chrome.scaled(112))
                            .labelsHidden()
                            .disabled(selectedColor == nil || selectedColor?.isSystemColor == true)
                            .accessibilityIdentifier("assetCatalog.colorSpace")
                        }
                        if let selectedColor, !selectedColor.isSystemColor {
                            GridRow {
                                AttributeLabel(text: "Red", chrome: chrome)
                                Text("\(Int((selectedColor.red * 255).rounded()))")
                                    .font(chrome.font(12))
                                    .monospacedDigit()
                            }
                            GridRow {
                                AttributeLabel(text: "Green", chrome: chrome)
                                Text("\(Int((selectedColor.green * 255).rounded()))")
                                    .font(chrome.font(12))
                                    .monospacedDigit()
                            }
                            GridRow {
                                AttributeLabel(text: "Blue", chrome: chrome)
                                Text("\(Int((selectedColor.blue * 255).rounded()))")
                                    .font(chrome.font(12))
                                    .monospacedDigit()
                            }
                            GridRow {
                                AttributeLabel(text: "Alpha", chrome: chrome)
                                Text(String(format: "%.2f", selectedColor.alpha))
                                    .font(chrome.font(12))
                                    .monospacedDigit()
                            }
                        } else if let selectedColor, let systemName = selectedColor.systemColorName {
                            GridRow {
                                AttributeLabel(text: "System", chrome: chrome)
                                Text(systemName)
                                    .font(chrome.font(12))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        } else {
                            GridRow {
                                AttributeLabel(text: "Color", chrome: chrome)
                                Text("No color")
                                    .font(chrome.font(12))
                                    .foregroundStyle(.secondary)
                            }
                        }
                    } else {
                        GridRow {
                            AttributeLabel(text: "Type", chrome: chrome)
                            Text(asset.kind.rawValue)
                                .font(chrome.font(12))
                                .lineLimit(1)
                        }
                        GridRow {
                            AttributeLabel(text: "Path", chrome: chrome)
                            Text(asset.url.path)
                                .font(chrome.font(12))
                                .lineLimit(2)
                                .truncationMode(.middle)
                                .textSelection(.enabled)
                                .help(asset.url.path)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if asset.isReadOnly {
                    Label("Read-only sets can't be edited.", systemImage: "lock")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                pendingRemovalBox(asset)
                if let attributeError = session.attributeError {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.circle")
                            .foregroundStyle(.red)
                        Text(attributeError)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button {
                            session.attributeError = nil
                        } label: {
                            Image(systemName: "xmark")
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Dismiss")
                    }
                }
            }
            .padding(16)
        }
    }

    @ViewBuilder
    private func nameField(_ asset: AssetCatalog.Asset) -> some View {
        if asset.isEditable {
            TextField("Name", text: $session.nameDraft)
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .frame(width: chrome.scaled(112))
                .onSubmit {
                    Task { await session.commitNameDraft() }
                }
                .accessibilityLabel("Name")
                .accessibilityIdentifier("assetCatalog.nameField")
        } else {
            Text(asset.name)
                .font(chrome.font(12))
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
    }

    private func scalesBinding(_ asset: AssetCatalog.Asset) -> Binding<AssetCatalogEditor.ScalesMode> {
        Binding(
            get: { asset.imageScalesMode == "single" ? .single : .individual },
            set: { newValue in
                Task { await session.applyScales(newValue, in: asset.url, confirm: false) }
            }
        )
    }

    private func imageAppearancesBinding(_ asset: AssetCatalog.Asset) -> Binding<AssetCatalogEditor.AppearanceMode> {
        Binding(
            get: { asset.hasDarkAppearance ? .dark : .none },
            set: { newValue in
                Task { await session.applyImageAppearances(newValue, in: asset.url, confirm: false) }
            }
        )
    }

    private func colorAppearancesBinding(_ asset: AssetCatalog.Asset) -> Binding<AssetCatalogEditor.AppearanceMode> {
        Binding(
            get: { asset.hasDarkAppearance ? .dark : .none },
            set: { newValue in
                Task { await session.applyColorAppearances(newValue, in: asset.url) }
            }
        )
    }

    private func renderAsBinding(_ asset: AssetCatalog.Asset) -> Binding<AssetCatalogEditor.RenderIntent> {
        Binding(
            get: {
                switch asset.renderAs {
                case "original": return .original
                case "template": return .template
                default: return .default
                }
            },
            set: { newValue in
                Task { await session.applyRenderAs(newValue, in: asset.url) }
            }
        )
    }

    private func preservesVectorBinding(_ asset: AssetCatalog.Asset) -> Binding<Bool> {
        Binding(
            get: { asset.preservesVectorRepresentation },
            set: { newValue in
                Task { await session.applyPreservesVector(newValue, in: asset.url) }
            }
        )
    }

    private func colorSpaceBinding(_ asset: AssetCatalog.Asset) -> Binding<String> {
        Binding(
            get: {
                session.color(for: session.selectedColorSlot, in: asset)?.colorSpace ?? "srgb"
            },
            set: { newValue in
                Task { await session.applyColorSpace(newValue, in: asset.url) }
            }
        )
    }

    @ViewBuilder
    private func pendingRemovalBox(_ asset: AssetCatalog.Asset) -> some View {
        if let pending = session.pendingRemoval, pending.assetPath == asset.url.standardizedFileURL.path {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                    Text("Files to remove")
                        .font(chrome.font(12, weight: .semibold))
                }
                Text("These files will be removed from the set.")
                    .font(chrome.font(11))
                    .foregroundStyle(.secondary)
                ForEach(Array(pending.removedFiles.enumerated()), id: \.offset) { _, file in
                    Text(file.lastPathComponent)
                        .font(chrome.font(11))
                        .monospacedDigit()
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                HStack {
                    Spacer()
                    Button("Cancel") {
                        session.cancelRemoval()
                    }
                    Button("Remove", role: .destructive) {
                        Task { await session.confirmRemoval() }
                    }
                }
            }
            .padding(12)
            .background {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor))
            }
            .accessibilityIdentifier("assetCatalog.pendingRemoval")
        }
    }

    private func folderAttributes(_ folder: AssetCatalog.Folder) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                    GridRow {
                        AttributeLabel(text: "Name", chrome: chrome)
                        if folder.id.isEmpty {
                            Text(folder.name)
                                .font(chrome.font(12))
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .textSelection(.enabled)
                        } else {
                            TextField("Name", text: $session.nameDraft)
                                .textFieldStyle(.roundedBorder)
                                .controlSize(.small)
                                .frame(width: chrome.scaled(112))
                                .onSubmit {
                                    Task { await session.commitNameDraft() }
                                }
                                .accessibilityLabel("Name")
                                .accessibilityIdentifier("assetCatalog.nameField")
                        }
                    }
                    if let nameError = session.nameError {
                        GridRow {
                            Text("")
                            Text(nameError)
                                .font(.caption)
                                .foregroundStyle(.red)
                                .gridColumnAlignment(.leading)
                        }
                    }
                    GridRow {
                        AttributeLabel(text: "Namespace", chrome: chrome)
                        Toggle("Provides Namespace", isOn: providesNamespaceBinding(folder))
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .labelsHidden()
                            .disabled(folder.id.isEmpty)
                            .help("Provides Namespace")
                            .accessibilityIdentifier("assetCatalog.providesNamespace")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if folder.id.isEmpty {
                    Text("The catalog root always provides a namespace.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let attributeError = session.attributeError {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.circle")
                            .foregroundStyle(.red)
                        Text(attributeError)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button {
                            session.attributeError = nil
                        } label: {
                            Image(systemName: "xmark")
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Dismiss")
                    }
                }
            }
            .padding(16)
        }
    }

    private func providesNamespaceBinding(_ folder: AssetCatalog.Folder) -> Binding<Bool> {
        Binding(
            get: { folder.id.isEmpty ? true : folder.providesNamespace },
            set: { newValue in
                Task { await session.applyProvidesNamespace(newValue, in: folder.url) }
            }
        )
    }
}

private struct AssetCatalogWindowCapture: NSViewRepresentable {
    let onCapture: (UndoManager?) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onCapture: onCapture)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.attach(to: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onCapture = onCapture
    }

    @MainActor
    final class Coordinator {
        var onCapture: (UndoManager?) -> Void
        private var attached = false

        init(onCapture: @escaping (UndoManager?) -> Void) {
            self.onCapture = onCapture
        }

        func attach(to view: NSView) {
            guard !attached else { return }
            attached = true
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, let window = view?.window else {
                    self?.onCapture(nil)
                    return
                }
                self.onCapture(window.undoManager)
            }
        }
    }
}

private struct AttributeLabel: View {
    let text: String
    let chrome: ChromeText

    var body: some View {
        Text(text)
            .font(chrome.font(12))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .frame(width: chrome.scaled(86), alignment: .trailing)
            .gridColumnAlignment(.trailing)
    }
}

private struct AssetRowPreview: View {
    let asset: AssetCatalog.Asset
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let color = asset.colors.first, asset.kind == .color, !color.isSystemColor {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(Color(nsColor: NSColor(
                        srgbRed: color.red,
                        green: color.green,
                        blue: color.blue,
                        alpha: color.alpha
                    )))
                    .frame(width: 18, height: 18)
                    .overlay {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.12))
                    }
            } else if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: 18, height: 18)
                    .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            } else {
                Color.clear
                    .frame(width: 0, height: 18)
            }
        }
        .task(id: asset.previewURL) {
            image = asset.previewURL.flatMap(NSImage.init(contentsOf:))
        }
        .accessibilityHidden(true)
    }
}

private struct AssetTile: View {
    let asset: AssetCatalog.Asset
    let chrome: ChromeText
    let action: () -> Void

    @State private var image: NSImage?
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                ZStack {
                    Checkerboard()
                    if let image {
                        Image(nsImage: image)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .padding(8)
                    } else if let color = asset.colors.first, !color.isSystemColor {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color(nsColor: NSColor(
                                srgbRed: color.red,
                                green: color.green,
                                blue: color.blue,
                                alpha: color.alpha
                            )))
                            .padding(10)
                    } else {
                        Image(systemName: asset.kind.icon)
                            .font(chrome.font(26))
                            .foregroundStyle(.tertiary)
                    }
                }
                .frame(height: 96)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08))
                }
                Text(asset.name)
                    .font(chrome.font(11))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity)
            }
            .padding(6)
            .background {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(hovering ? 0.06 : 0))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(asset.url.path)
        .accessibilityLabel(asset.name)
        .accessibilityIdentifier("assetCatalog.tile.\(asset.name)")
        .task(id: asset.previewURL) {
            image = asset.previewURL.flatMap(NSImage.init(contentsOf:))
        }
    }
}

private struct FolderTile: View {
    let folder: AssetCatalog.Folder
    let chrome: ChromeText
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                ZStack {
                    Image(systemName: "folder")
                        .font(chrome.font(26))
                        .foregroundStyle(.secondary)
                }
                .frame(height: 96)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08))
                }
                Text(folder.name)
                    .font(chrome.font(11))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity)
            }
            .padding(6)
            .background {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(hovering ? 0.06 : 0))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(folder.url.path)
        .accessibilityLabel(folder.name)
        .accessibilityIdentifier("assetCatalog.folderTile.\(folder.name)")
    }
}

private struct ImageWellView: View {
    let asset: AssetCatalog.Asset
    let entry: AssetCatalog.Asset.Image
    let editable: Bool
    let session: AssetCatalogSession
    let chrome: ChromeText
    @FocusState.Binding var wellFocusKey: String?
    let reduceMotion: Bool

    @State private var nsImage: NSImage?
    @State private var isDropTargeted = false

    private var strokeColor: Color {
        if isDropTargeted && editable { return .accentColor }
        if isSelected { return .accentColor }
        return Color.primary.opacity(0.1)
    }

    private var strokeWidth: CGFloat {
        if isDropTargeted && editable { return 2 }
        return isSelected ? 1.5 : 1
    }

    private var slot: AssetImageSlot { entry.slot }
    private var key: String { AssetCatalogSession.wellKey(for: slot) }
    private var isSelected: Bool { session.selectedWellKey == key }
    private var slotTitle: String {
        if let platform = entry.platform {
            return [displayPlatform(platform), entry.size].compactMap { $0 }.joined(separator: " · ")
        }
        let parts = [displayIdiom(entry.idiom), entry.scale, entry.appearance == "dark" ? "Dark" : nil].compactMap { $0 }
        return parts.isEmpty ? "Universal" : parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Checkerboard()
                if let nsImage {
                    Image(nsImage: nsImage)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .padding(10)
                } else if editable {
                    VStack(spacing: 4) {
                        Image(systemName: "photo")
                            .font(chrome.font(20))
                            .foregroundStyle(.tertiary)
                        Text(entry.scale ?? (displayIdiom(entry.idiom) ?? "Universal"))
                            .font(chrome.font(10))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    VStack(spacing: 4) {
                        Image(systemName: "photo")
                            .font(chrome.font(20))
                            .foregroundStyle(.tertiary)
                        Text("No image")
                            .font(chrome.font(10))
                            .foregroundStyle(.secondary)
                    }
                }
                if editable && nsImage == nil {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [6, 4]))
                }
            }
            .frame(height: 150)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(strokeColor, lineWidth: strokeWidth)
            }
            .background {
                if isDropTargeted && editable {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.accentColor.opacity(0.08))
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: isDropTargeted)
            .onTapGesture {
                session.selectWell(slot)
                if editable {
                    wellFocusKey = key
                }
            }
            .focusable(editable)
            .focused($wellFocusKey, equals: key)
            .onKeyPress(.delete) {
                clearFromKeyPress()
            }
            .onKeyPress(.deleteForward) {
                clearFromKeyPress()
            }
            .dropDestination(for: URL.self, action: { urls, _ in
                handleDrop(urls)
            }, isTargeted: { targeted in
                if editable {
                    isDropTargeted = targeted
                }
            })
            .contextMenu {
                if editable {
                    Button("Clear") {
                        Task { await session.clearWell(slot: slot, in: asset.url) }
                    }
                    .disabled(entry.url == nil)
                }
                Button("Show in Finder") {
                    if let fileURL = entry.url {
                        session.showInFinder(fileURL)
                    }
                }
                .disabled(entry.url == nil)
            }
            Text(slotTitle)
                .font(chrome.font(11))
                .lineLimit(1)
                .truncationMode(.middle)
            Text(entry.url != nil ? (entry.filename ?? "") : "No image")
                .font(chrome.font(10))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Text(entry.url.flatMap(pixelSize) ?? "")
                .font(chrome.font(10))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .task(id: entry.url) {
            nsImage = entry.url.flatMap(NSImage.init(contentsOf:))
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(slotTitle), \(entry.url != nil ? (entry.filename ?? "Image") : "No image")")
        .accessibilityIdentifier("assetCatalog.well.\(slot.idiom).\(slot.scale ?? "single").\(slot.dark ? "dark" : "any")")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private func clearFromKeyPress() -> KeyPress.Result {
        guard editable, entry.url != nil else { return .ignored }
        Task { await session.clearWell(slot: slot, in: asset.url) }
        return .handled
    }

    private func handleDrop(_ urls: [URL]) -> Bool {
        guard editable else { return false }
        guard let file = urls.first(where: { url in
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && !isDirectory.boolValue
        }) else { return false }
        Task { await session.dropImage(file, slot: slot, in: asset.url) }
        return true
    }
}

private struct ColorSwatchWell: View {
    let asset: AssetCatalog.Asset
    let slot: AssetColorSlot
    let color: AssetCatalog.Asset.Color?
    let editable: Bool
    let session: AssetCatalogSession
    let chrome: ChromeText

    private var isSelected: Bool { session.selectedColorSlot == slot }

    var body: some View {
        VStack(spacing: 6) {
            swatch
                .onTapGesture {
                    session.selectColorSlot(slot)
                    if editable {
                        session.openColorWell(slot: slot, in: asset.url)
                    }
                }
                .contextMenu {
                    Button("Edit Color…") {
                        session.openColorWell(slot: slot, in: asset.url)
                    }
                    .disabled(!editable)
                }
            Text(slot.dark ? "Dark Appearance" : "Any Appearance")
                .font(chrome.font(11))
            Text(detailText)
                .font(chrome.font(10))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(slot.dark ? "Dark Appearance" : "Any Appearance")
        .accessibilityValue(color?.hex ?? "No color")
        .accessibilityIdentifier("assetCatalog.colorWell.\(slot.dark ? "dark" : "any")")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    @ViewBuilder
    private var swatch: some View {
        if let color, !color.isSystemColor {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color(nsColor: NSColor(
                    srgbRed: color.red,
                    green: color.green,
                    blue: color.blue,
                    alpha: color.alpha
                )))
                .frame(height: 140)
                .overlay {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.12), lineWidth: isSelected ? 2 : 1)
                }
        } else if let color, let systemName = color.systemColorName {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.secondary.opacity(0.25))
                .frame(height: 140)
                .overlay {
                    Text(systemName)
                        .font(chrome.font(11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.12), lineWidth: isSelected ? 2 : 1)
                }
        } else {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
                .frame(height: 140)
                .overlay {
                    Text("No color")
                        .font(chrome.font(11))
                        .foregroundStyle(.secondary)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(
                            isSelected ? Color.accentColor : Color.primary.opacity(0.25),
                            style: StrokeStyle(lineWidth: isSelected ? 2 : 1, dash: [6, 4])
                        )
                }
        }
    }

    private var detailText: String {
        guard let color, !color.isSystemColor else {
            if let color, let systemName = color.systemColorName {
                return systemName
            }
            return "No color"
        }
        let r = Int((min(max(color.red, 0), 1) * 255).rounded())
        let g = Int((min(max(color.green, 0), 1) * 255).rounded())
        let b = Int((min(max(color.blue, 0), 1) * 255).rounded())
        return "\(color.hex) · \(r), \(g), \(b)"
    }
}

private struct FileRow: View {
    let url: URL
    let chrome: ChromeText

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "doc")
                .font(chrome.font(12))
                .foregroundStyle(.secondary)
                .frame(width: chrome.scaled(14))
            Text(url.lastPathComponent)
                .font(chrome.font(12))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            Text(byteCount)
                .font(chrome.font(11))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.horizontal, 10)
        .frame(height: chrome.height(30))
    }

    private var byteCount: String {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber else { return "" }
        return ByteCountFormatter.string(fromByteCount: size.int64Value, countStyle: .file)
    }
}

private struct Checkerboard: View {
    @Environment(\.colorScheme) private var colorScheme

    private let square: CGFloat = 8

    var body: some View {
        Canvas { context, size in
            let base: Color = colorScheme == .dark
                ? Color(nsColor: .controlBackgroundColor)
                : Color(nsColor: .textBackgroundColor)
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(base))
            let squareColor: Color = colorScheme == .dark
                ? Color.white.opacity(0.06)
                : Color.black.opacity(0.06)
            var row = 0
            var y: CGFloat = 0
            while y < size.height {
                var column = 0
                var x: CGFloat = 0
                while x < size.width {
                    if (row + column).isMultiple(of: 2) {
                        context.fill(Path(CGRect(x: x, y: y, width: square, height: square)), with: .color(squareColor))
                    }
                    x += square
                    column += 1
                }
                y += square
                row += 1
            }
        }
        .drawingGroup()
    }
}

private func pixelSize(_ url: URL) -> String? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let width = properties[kCGImagePropertyPixelWidth] as? Int,
          let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
    return "\(width) × \(height) px"
}

private func displayPlatform(_ value: String) -> String {
    switch value.lowercased() {
    case "ios": return "iOS"
    case "ipados": return "iPadOS"
    case "macos", "mac": return "macOS"
    case "tvos", "tv": return "tvOS"
    case "watchos": return "watchOS"
    case "visionos": return "visionOS"
    default: return value.capitalized
    }
}

private func displayIdiom(_ value: String?) -> String? {
    guard let value else { return nil }
    switch value.lowercased() {
    case "universal": return "Universal"
    case "iphone": return "iPhone"
    case "ipad": return "iPad"
    case "mac": return "Mac"
    case "tv": return "TV"
    case "watch": return "Watch"
    case "vision": return "Vision"
    default: return value.capitalized
    }
}

private extension AssetCatalog.Asset.Kind {
    var icon: String {
        switch self {
        case .image, .appIcon: "photo"
        case .color: "paintpalette"
        case .data: "doc"
        case .symbol: "square.on.circle"
        case .other: "shippingbox"
        }
    }
}