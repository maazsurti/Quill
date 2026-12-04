import AppKit
import SwiftUI

struct FileTreeReveal: Equatable, Sendable {
    let url: URL
    let token: UUID
}

struct FileNode: Identifiable, Hashable, Codable {
    let url: URL
    let relativePath: String
    let isDirectory: Bool
    var children: [FileNode]
    let isPackage: Bool

    init(url: URL, relativePath: String, isDirectory: Bool, children: [FileNode], isPackage: Bool = false) {
        self.url = url
        self.relativePath = relativePath
        self.isDirectory = isDirectory
        self.children = children
        self.isPackage = isPackage
    }

    var id: String { relativePath }
    var name: String { url.lastPathComponent }
    var icon: FileIconSpec { FileIcon.spec(for: url, isDirectory: isDirectory, isPackage: isPackage) }
}

enum FileTree {
    static let entryLimit = 20_000

    static func build(root: URL, localPackages: Set<URL> = []) -> [FileNode] {
        contents(of: root, root: root, localPackages: localPackages, prefix: "", budget: ScanBudget(limit: entryLimit))
    }

    static func refreshChildren(of directory: URL, root: URL, prefix: String, localPackages: Set<URL>) -> [FileNode] {
        contents(of: directory, root: root, localPackages: localPackages, prefix: prefix, budget: ScanBudget(limit: entryLimit))
    }

    static func replacingChildren(in nodes: [FileNode], at path: String, with children: [FileNode]) -> [FileNode] {
        nodes.map { node in
            if node.relativePath == path {
                var copy = node
                copy.children = children
                return copy
            }
            guard !node.children.isEmpty else { return node }
            var copy = node
            copy.children = replacingChildren(in: node.children, at: path, with: children)
            return copy
        }
    }

    static func buildPackageContents(root: URL, prefix: String) -> [FileNode] {
        build(root: root).map { prefixed($0, prefix: prefix) }
    }

    private static func prefixed(_ node: FileNode, prefix: String) -> FileNode {
        FileNode(
            url: node.url,
            relativePath: "\(prefix)/\(node.relativePath)",
            isDirectory: node.isDirectory,
            children: node.children.map { prefixed($0, prefix: prefix) },
            isPackage: node.isPackage
        )
    }

    static func visibleRows(nodes: [FileNode], expanded: Set<String>) -> [VisibleFileRow] {
        flatten(nodes, depth: 0, expanded: expanded)
    }

    private static func contents(
        of directory: URL,
        root: URL,
        localPackages: Set<URL>,
        prefix: String,
        budget: ScanBudget
    ) -> [FileNode] {
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
            options: []
        )) ?? []

        var nodes: [FileNode] = []
        for entry in entries {
            guard budget.remaining > 0 else { break }
            budget.remaining -= 1
            let name = entry.lastPathComponent
            if ProjectFileFilter.isHidden(name) || ProjectFileFilter.isExcludedDirectory(name) {
                continue
            }

            let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            let isExpandedFolder = values?.isDirectory == true
                && values?.isPackage != true
                && !ProjectFileFilter.isBundle(name)

            let directPath = relativePath(from: root, to: entry)
            let relativePath = prefix.isEmpty ? directPath : "\(prefix)/\(directPath)"
            let isPackage = localPackages.contains(entry.resolvingSymlinksInPath())
            nodes.append(FileNode(
                url: entry,
                relativePath: relativePath,
                isDirectory: isExpandedFolder,
                children: isExpandedFolder
                    ? contents(of: entry, root: root, localPackages: localPackages, prefix: relativePath, budget: budget)
                    : [],
                isPackage: isPackage
            ))
        }

        return nodes.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    static func relativePath(from root: URL, to url: URL) -> String {
        let rootPath = root.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        if path == rootPath { return "" }
        if path.hasPrefix(rootPath + "/") {
            return String(path.dropFirst(rootPath.count + 1))
        }
        return url.lastPathComponent
    }

    private static func flatten(
        _ nodes: [FileNode],
        depth: Int,
        expanded: Set<String>
    ) -> [VisibleFileRow] {
        var result: [VisibleFileRow] = []
        for node in nodes {
            let isExpanded = expanded.contains(node.relativePath)
            result.append(VisibleFileRow(node: node, depth: depth, isExpanded: isExpanded))
            if node.isDirectory && isExpanded {
                result.append(contentsOf: flatten(node.children, depth: depth + 1, expanded: expanded))
            }
        }
        return result
    }
}

private final class ScanBudget {
    var remaining: Int

    init(limit: Int) {
        remaining = limit
    }
}

struct FileTreeCache: Codable {
    let root: String
    var signatures: [String: Double]
    var nodes: [FileNode]
}

enum FileTreeCacheStore {
    static func fileURL(for root: URL) -> URL? {
        guard let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let name = Data(root.standardizedFileURL.path.utf8).base64EncodedString()
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: "+", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return folder.appendingPathComponent("Quill/FileTreeCache/\(name).json")
    }

    static func signature(of directory: URL) -> Double? {
        guard let date = try? FileManager.default.attributesOfItem(atPath: directory.path)[.modificationDate] as? Date else { return nil }
        return date.timeIntervalSinceReferenceDate
    }

    static func signatures(in nodes: [FileNode], root: URL) -> [String: Double] {
        var result: [String: Double] = [:]
        if let rootSignature = signature(of: root) { result[""] = rootSignature }
        func visit(_ list: [FileNode]) {
            for node in list where node.isDirectory {
                if let signature = signature(of: node.url) { result[node.relativePath] = signature }
                visit(node.children)
            }
        }
        visit(nodes)
        return result
    }

    static func load(root: URL) -> FileTreeCache? {
        guard let url = fileURL(for: root),
              let data = try? Data(contentsOf: url),
              let cache = try? JSONDecoder().decode(FileTreeCache.self, from: data),
              cache.root == root.standardizedFileURL.path,
              let current = signature(of: root),
              let stored = cache.signatures[""],
              abs(current - stored) < 0.001 else { return nil }
        return cache
    }

    static func stalePaths(in cache: FileTreeCache, root: URL) -> Set<String> {
        var result: Set<String> = []
        for (path, stored) in cache.signatures where path != "" {
            let directory = root.appendingPathComponent(path)
            guard let current = signature(of: directory), abs(current - stored) > 0.001 else { continue }
            result.insert(path)
        }
        return result
    }

    static func save(_ cache: FileTreeCache, root: URL) {
        guard let url = fileURL(for: root), let data = try? JSONEncoder().encode(cache) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}

enum FileTreeExpansion {
    static func defaultsKey(for root: URL) -> String {
        "Quill.fileTree.expanded.\(root.standardizedFileURL.path)"
    }

    static func load(for root: URL, defaults: UserDefaults = .standard) -> Set<String> {
        Set(defaults.stringArray(forKey: defaultsKey(for: root)) ?? [])
    }

    static func save(_ expanded: Set<String>, for root: URL, defaults: UserDefaults = .standard) {
        defaults.set(expanded.sorted(), forKey: defaultsKey(for: root))
    }
}

struct VisibleFileRow: Identifiable {
    let node: FileNode
    let depth: Int
    let isExpanded: Bool

    var id: String { node.id }
}

struct FileTreeView: View {
    let root: URL
    let version: Int
    let activeURL: URL?
    let reveal: FileTreeReveal?
    let dependencies: [PackageDependency]
    let localPackages: Set<URL>
    let onOpen: (URL) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        FileTreeOutlineView(
            root: root,
            version: version,
            activeURL: activeURL,
            reveal: reveal,
            dependencies: dependencies,
            localPackages: localPackages,
            reduceMotion: reduceMotion,
            onOpen: onOpen
        )
    }
}

@MainActor private final class FileTreeItem: NSObject {
    let path: String
    let node: FileNode?
    let dependency: PackageDependency?
    let isHeader: Bool
    var children: [FileTreeItem]
    let iconKind: String
    let displayTitle: NSAttributedString
    let accessibilityID: String
    let iconImage: NSImage?
    let iconTint: NSColor?

    init(node: FileNode) {
        path = node.relativePath
        self.node = node
        dependency = nil
        isHeader = false
        children = node.children.map { FileTreeItem(node: $0) }
        let spec = node.icon
        let usesPackageImage = spec.usesXcodePackageImage
        iconKind = usesPackageImage ? "package" : spec.symbol
        accessibilityID = "file.row." + iconKind
        displayTitle = NSAttributedString(string: node.name, attributes: [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: NSColor.labelColor
        ])
        if usesPackageImage, let image = XcodeIconProvider.packageImage() {
            iconImage = image
            iconTint = nil
        } else {
            iconImage = NSImage(systemSymbolName: spec.symbol, accessibilityDescription: nil)
            iconTint = NSColor(spec.tone.color)
        }
    }

    init(headerWith children: [FileTreeItem]) {
        path = "__package_dependencies__"
        node = nil
        dependency = nil
        isHeader = true
        self.children = children
        iconKind = "package"
        accessibilityID = "navigator.packageDependencies"
        displayTitle = NSAttributedString(string: "Package Dependencies", attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor.secondaryLabelColor
        ])
        iconImage = nil
        iconTint = nil
    }

    init(dependency: PackageDependency, children: [FileTreeItem]) {
        path = "__package__\(dependency.id)"
        node = nil
        self.dependency = dependency
        isHeader = false
        self.children = children
        iconKind = "package"
        accessibilityID = "file.row.package"
        displayTitle = NSAttributedString(string: dependency.name, attributes: [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: NSColor.labelColor
        ])
        iconImage = XcodeIconProvider.packageImage()
        iconTint = nil
    }

    var title: String { node?.name ?? dependency?.name ?? "Package Dependencies" }
    var url: URL? { node?.url ?? dependency?.checkoutURL }
    var isPackageItem: Bool { isHeader || dependency != nil }
    var isExpandable: Bool { isHeader || node?.isDirectory == true || (dependency != nil && !children.isEmpty) }
}

private final class FileTreeCellView: NSTableCellView {
    static let height: CGFloat = 22
    static let identifier = NSUserInterfaceItemIdentifier("FileTreeCell")

    private let iconView = NSImageView(frame: NSRect(x: 0, y: 0, width: 16, height: 16))
    private let titleField = NSTextField(labelWithString: "")
    private let versionField = NSTextField(labelWithString: "")
    private var iconSize: CGFloat = 16

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        iconView.imageScaling = .scaleProportionallyDown
        titleField.font = .systemFont(ofSize: 12)
        titleField.lineBreakMode = .byTruncatingMiddle
        titleField.maximumNumberOfLines = 1
        titleField.textColor = .labelColor
        versionField.font = .systemFont(ofSize: 11)
        versionField.textColor = .tertiaryLabelColor
        versionField.alignment = .right
        versionField.lineBreakMode = .byTruncatingHead
        versionField.maximumNumberOfLines = 1
        versionField.isHidden = true
        addSubview(iconView)
        addSubview(titleField)
        addSubview(versionField)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(with item: FileTreeItem) {
        setAccessibilityIdentifier(item.accessibilityID)
        iconSize = item.dependency == nil ? 16 : 12
        iconView.image = item.iconImage
        iconView.contentTintColor = item.iconTint
        titleField.attributedStringValue = item.displayTitle
        versionField.stringValue = item.dependency?.version ?? ""
        versionField.isHidden = item.dependency == nil
        toolTip = item.url?.path ?? ""
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let availableHeight = bounds.height
        let iconY = (availableHeight - iconSize) / 2
        iconView.frame = NSRect(x: 0, y: iconY, width: iconSize, height: iconSize)
        let textY = (availableHeight - titleField.intrinsicContentSize.height) / 2
        let versionWidth = versionField.isHidden ? 0 : versionField.intrinsicContentSize.width
        let trailing = versionWidth + (versionField.isHidden ? 0 : 14)
        titleField.frame = NSRect(
            x: 22,
            y: textY,
            width: max(0, bounds.width - 22 - trailing),
            height: titleField.intrinsicContentSize.height
        )
        if !versionField.isHidden {
            let versionHeight = versionField.intrinsicContentSize.height
            versionField.frame = NSRect(
                x: bounds.width - versionWidth - 8,
                y: (availableHeight - versionHeight) / 2,
                width: versionWidth,
                height: versionHeight
            )
        }
    }
}

private final class FileTreeHeaderRowView: NSTableRowView {
    override func drawBackground(in dirtyRect: NSRect) {}

    override func drawSelection(in dirtyRect: NSRect) {}

    override func drawSeparator(in dirtyRect: NSRect) {
        let line = NSRect(x: 8, y: bounds.height - 7, width: max(0, bounds.width - 16), height: 1)
        NSColor.separatorColor.setFill()
        line.fill()
    }
}

private final class FileTreeHeaderCellView: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("FileTreeHeaderCell")

    private let titleField = NSTextField(labelWithString: "")
    private let disclosureButton = NSButton(frame: NSRect(x: 0, y: 0, width: 12, height: 12))
    private var toggleSection: (() -> Bool)?
    private var hoverArea: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        titleField.lineBreakMode = .byTruncatingMiddle
        titleField.maximumNumberOfLines = 1
        disclosureButton.isBordered = false
        disclosureButton.imageScaling = .scaleProportionallyDown
        disclosureButton.contentTintColor = .secondaryLabelColor
        disclosureButton.alphaValue = 0
        disclosureButton.target = self
        disclosureButton.action = #selector(toggleDisclosure)
        disclosureButton.setAccessibilityLabel("Package Dependencies")
        addSubview(disclosureButton)
        addSubview(titleField)
        setAccessibilityIdentifier("navigator.packageDependencies")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(with item: FileTreeItem, expanded: Bool, toggle: @escaping () -> Bool) {
        titleField.attributedStringValue = item.displayTitle
        setAccessibilityIdentifier(item.accessibilityID)
        toggleSection = toggle
        updateDisclosure(expanded: expanded)
        needsLayout = true
    }

    @objc private func toggleDisclosure() {
        updateDisclosure(expanded: toggleSection?() ?? false)
    }

    private func updateDisclosure(expanded: Bool) {
        disclosureButton.image = NSImage(
            systemSymbolName: expanded ? "chevron.down" : "chevron.right",
            accessibilityDescription: nil
        )
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        hoverArea = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        if let hoverArea { addTrackingArea(hoverArea) }
    }

    override func mouseEntered(with event: NSEvent) {
        disclosureButton.alphaValue = 1
    }

    override func mouseExited(with event: NSEvent) {
        disclosureButton.alphaValue = 0
    }

    override func layout() {
        super.layout()
        let height = titleField.intrinsicContentSize.height
        let y = max(0, (bounds.height - 7 - height) / 2)
        titleField.frame = NSRect(
            x: 14,
            y: y,
            width: max(0, bounds.width - 20),
            height: height
        )
        disclosureButton.frame = NSRect(
            x: 0,
            y: y + (height - 12) / 2,
            width: 12,
            height: 12
        )
    }
}

private struct FileTreeOutlineView: NSViewRepresentable {
    let root: URL
    let version: Int
    let activeURL: URL?
    let reveal: FileTreeReveal?
    let dependencies: [PackageDependency]
    let localPackages: Set<URL>
    let reduceMotion: Bool
    let onOpen: (URL) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay

        let outline = NSOutlineView()
        if #available(macOS 26, *) {
            outline.style = .inset
        }
        outline.headerView = nil
        outline.rowHeight = FileTreeCellView.height
        outline.indentationPerLevel = 14
        outline.backgroundColor = .clear
        outline.gridStyleMask = []
        outline.allowsMultipleSelection = false
        outline.autosaveExpandedItems = false
        outline.autoresizesOutlineColumn = false
        outline.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        outline.focusRingType = .none
        outline.target = context.coordinator
        outline.action = #selector(Coordinator.rowClicked(_:))
        outline.setAccessibilityIdentifier("FileTree")
        outline.setAccessibilityLabel("Project files")

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("FileTreeColumn"))
        column.title = ""
        column.width = 280
        column.resizingMask = .autoresizingMask
        outline.addTableColumn(column)
        outline.outlineTableColumn = column

        scrollView.documentView = outline
        scrollView.hasHorizontalScroller = false
        outline.autoresizingMask = [.width]
        outline.sizeLastColumnToFit()
        context.coordinator.outline = outline
        outline.dataSource = context.coordinator
        outline.delegate = context.coordinator
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        guard let outline = coordinator.outline else { return }

        let rootChanged = coordinator.root.standardizedFileURL != root.standardizedFileURL
        let packagesChanged = coordinator.dependencies != dependencies
            || coordinator.localPackages != localPackages
        if rootChanged || packagesChanged {
            coordinator.root = root
            coordinator.version = version
            coordinator.dependencies = dependencies
            coordinator.localPackages = localPackages
            coordinator.loadFull(force: packagesChanged)
            coordinator.lastActivePath = nil
            coordinator.lastRevealToken = nil
        } else if coordinator.version != version {
            coordinator.version = version
            coordinator.refreshVisible()
        }

        if let url = activeURL {
            let path = FileTree.relativePath(from: root, to: url)
            if !path.isEmpty && path != coordinator.lastActivePath {
                coordinator.lastActivePath = path
                coordinator.select(path: path)
            }
        } else {
            coordinator.lastActivePath = nil
        }

        if let reveal, reveal.token != coordinator.lastRevealToken {
            coordinator.lastRevealToken = reveal.token
            coordinator.reveal(reveal.url)
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
        var parent: FileTreeOutlineView
        weak var outline: NSOutlineView?
        var root = URL(fileURLWithPath: "/")
        var version = -1
        var loadToken = 0
        var dependencies: [PackageDependency] = []
        var localPackages: Set<URL> = []
        var nodes: [FileNode] = []
        var roots: [FileTreeItem] = []
        var items: [String: FileTreeItem] = [:]
        var expanded: Set<String> = []
        var packageExpanded: Set<String> = []
        var lastActivePath: String?
        var lastRevealToken: UUID?
        var suppressSelection = false
        var lastSelectionOpenedPath: String?

        init(_ parent: FileTreeOutlineView) {
            self.parent = parent
            super.init()
        }

        func treeItem(for node: FileNode) -> FileTreeItem {
            if let item = items[node.relativePath] { return item }
            let item = FileTreeItem(node: node)
            items[node.relativePath] = item
            return item
        }

        private func item(at path: String) -> FileTreeItem? {
            items[path]
        }

        private func children(of item: Any?) -> [FileTreeItem] {
            guard let item else { return roots }
            return (item as? FileTreeItem)?.children ?? []
        }

        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            children(of: item).count
        }

        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            children(of: item)[index]
        }

        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
            (item as? FileTreeItem)?.isExpandable == true
        }

        func outlineView(
            _ outlineView: NSOutlineView,
            objectValueFor tableColumn: NSTableColumn?,
            byItem item: Any?
        ) -> Any? {
            (item as? FileTreeItem)?.title
        }

        func outlineView(
            _ outlineView: NSOutlineView,
            viewFor tableColumn: NSTableColumn?,
            item: Any
        ) -> NSView? {
            guard let tableColumn, let item = item as? FileTreeItem else { return nil }
            if item.isHeader {
                let header = outlineView.makeView(withIdentifier: FileTreeHeaderCellView.identifier, owner: self) as? FileTreeHeaderCellView ?? {
                    let cell = FileTreeHeaderCellView(frame: NSRect(x: 0, y: 0, width: tableColumn.width, height: 32))
                    cell.identifier = FileTreeHeaderCellView.identifier
                    return cell
                }()
                header.configure(with: item, expanded: outlineView.isItemExpanded(item)) { [weak self, weak outlineView] in
                    guard let self, let outlineView else { return false }
                    self.animateExpansion {
                        if outlineView.isItemExpanded(item) {
                            outlineView.animator().collapseItem(item)
                        } else {
                            outlineView.animator().expandItem(item)
                        }
                    }
                    return outlineView.isItemExpanded(item)
                }
                return header
            }
            let cell = outlineView.makeView(withIdentifier: FileTreeCellView.identifier, owner: self) as? FileTreeCellView ?? {
                let cell = FileTreeCellView(frame: NSRect(x: 0, y: 0, width: tableColumn.width, height: FileTreeCellView.height))
                cell.identifier = FileTreeCellView.identifier
                return cell
            }()
            cell.configure(with: item)
            return cell
        }

        func outlineView(_ outlineView: NSOutlineView, shouldShowOutlineCellForItem item: Any) -> Bool {
            (item as? FileTreeItem)?.isHeader != true
        }

        func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
            guard let item = item as? FileTreeItem, item.isHeader else { return nil }
            let row = FileTreeHeaderRowView()
            row.setAccessibilityIdentifier("navigator.packageDependencies")
            return row
        }

        func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
            (item as? FileTreeItem)?.isHeader == true ? 32 : FileTreeCellView.height
        }

        func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
            (item as? FileTreeItem)?.isHeader != true
        }

        func outlineView(
            _ outlineView: NSOutlineView,
            toolTipFor cell: NSCell,
            rect: NSRectPointer,
            tableColumn: NSTableColumn?,
            item: Any,
            mouseLocation: NSPoint
        ) -> String {
            (item as? FileTreeItem)?.url?.path ?? ""
        }

        func outlineViewItemDidExpand(_ notification: Notification) {
            guard let item = notification.userInfo?["NSObject"] as? FileTreeItem else { return }
            if item.isPackageItem {
                packageExpanded.insert(item.path)
                return
            }
            expanded.insert(item.path)
            persistExpansion()
        }

        func outlineViewItemDidCollapse(_ notification: Notification) {
            guard let item = notification.userInfo?["NSObject"] as? FileTreeItem else { return }
            if item.isPackageItem {
                packageExpanded.remove(item.path)
                return
            }
            expanded.remove(item.path)
            persistExpansion()
        }

        @objc func rowClicked(_ outlineView: NSOutlineView) {
            let row = outlineView.clickedRow >= 0 ? outlineView.clickedRow : outlineView.selectedRow
            guard row >= 0, let item = outlineView.item(atRow: row) as? FileTreeItem else { return }
            let path = item.path
            defer { lastSelectionOpenedPath = nil }
            if item.isExpandable {
                animateExpansion {
                    if outlineView.isItemExpanded(item) {
                        outlineView.animator().collapseItem(item)
                    } else {
                        outlineView.animator().expandItem(item)
                    }
                }
            } else if let url = item.url, lastSelectionOpenedPath != path {
                parent.onOpen(url)
            }
        }

        func outlineViewSelectionDidChange(_ notification: Notification) {
            guard let outline, !suppressSelection else { return }
            let row = outline.selectedRow
            guard row >= 0, let item = outline.item(atRow: row) as? FileTreeItem,
                  let node = item.node, !node.isDirectory else { return }
            lastSelectionOpenedPath = item.path
            parent.onOpen(node.url)
            scrollTo(row: row)
        }

        func loadFull(force: Bool = false) {
            let token = loadToken + 1
            loadToken = token
            let rootPath = root.standardizedFileURL.path
            let localPackages = self.localPackages
            expanded = FileTreeExpansion.load(for: root)
            Task.detached(priority: .userInitiated) {
                let root = URL(fileURLWithPath: rootPath)
                let nodes: [FileNode]
                if !force, let cache = FileTreeCacheStore.load(root: root),
                   FileTreeCacheStore.stalePaths(in: cache, root: root).isEmpty {
                    nodes = cache.nodes
                } else {
                    nodes = FileTree.build(root: root, localPackages: localPackages)
                    let cache = FileTreeCache(
                        root: root.standardizedFileURL.path,
                        signatures: FileTreeCacheStore.signatures(in: nodes, root: root),
                        nodes: nodes
                    )
                    FileTreeCacheStore.save(cache, root: root)
                }
                await MainActor.run { [weak self] in
                    guard let self, self.loadToken == token else { return }
                    self.apply(nodes: nodes)
                    self.outline?.reloadData()
                    self.restoreExpansion()
                }
            }
        }

        func refreshVisible() {
            guard let outline else { return }
            var paths: Set<String> = [""]
            for path in expanded {
                guard let item = item(at: path), item.node?.isDirectory == true,
                      outline.isItemExpanded(item) else { continue }
                paths.insert(path)
            }
            let token = loadToken + 1
            loadToken = token
            let rootPath = root.standardizedFileURL.path
            let localPackages = self.localPackages
            Task.detached(priority: .userInitiated) {
                let root = URL(fileURLWithPath: rootPath)
                var updates: [String: [FileNode]] = [:]
                for path in paths {
                    let directory = path.isEmpty ? root : root.appendingPathComponent(path)
                    updates[path] = FileTree.refreshChildren(
                        of: directory,
                        root: root,
                        prefix: path,
                        localPackages: localPackages
                    )
                }
                await MainActor.run { [weak self] in
                    guard let self, self.loadToken == token else { return }
                    for (path, children) in updates.sorted(by: { $0.key.count < $1.key.count }) {
                        if path.isEmpty {
                            self.apply(nodes: children)
                        } else if let item = self.item(at: path) {
                            self.nodes = FileTree.replacingChildren(in: self.nodes, at: path, with: children)
                            item.children = children.map { self.treeItem(for: $0) }
                        }
                    }
                    outline.reloadData()
                    self.restoreExpansion()
                }
            }
        }

        private func apply(nodes: [FileNode]) {
            self.nodes = nodes
            items = [:]
            roots = nodes.map { treeItem(for: $0) }
            if !dependencies.isEmpty {
                let packageItems = dependencies.map { dependency -> FileTreeItem in
                    let files = dependency.checkoutURL.map {
                        FileTree.buildPackageContents(root: $0, prefix: dependency.id)
                    } ?? []
                    return FileTreeItem(dependency: dependency, children: files.map { treeItem(for: $0) })
                }
                roots.append(FileTreeItem(headerWith: packageItems))
            }
        }

        private func persistExpansion() {
            let paths = expanded.sorted()
            let rootPath = root.standardizedFileURL.path
            Task.detached(priority: .utility) {
                FileTreeExpansion.save(Set(paths), for: URL(fileURLWithPath: rootPath))
            }
        }

        func restoreExpansion() {
            guard let outline else { return }
            let paths = expanded.sorted { $0.split(separator: "/").count < $1.split(separator: "/").count }
            let packagePaths = packageExpanded.sorted { $0.count < $1.count }
            withoutAnimation {
                for path in paths + packagePaths {
                    guard let item = self.item(at: path), item.isExpandable else { continue }
                    outline.expandItem(item)
                }
            }
        }

        func select(path: String) {
            guard let outline, let item = item(at: path) else { return }
            let row = outline.row(forItem: item)
            guard row >= 0 else { return }
            suppressSelection = true
            outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            suppressSelection = false
            scrollTo(row: row)
        }

        func reveal(_ url: URL) {
            guard let outline else { return }
            let relative = FileTree.relativePath(from: root, to: url)
            guard !relative.isEmpty, item(at: relative) != nil else { return }
            let components = relative.split(separator: "/").map(String.init)
            var prefix: [String] = []
            var ancestors: [FileTreeItem] = []
            for component in components.dropLast() {
                prefix.append(component)
                if let item = item(at: prefix.joined(separator: "/")) {
                    ancestors.append(item)
                }
            }
            if parent.reduceMotion {
                withoutAnimation {
                    for ancestor in ancestors { outline.expandItem(ancestor) }
                }
            } else {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.18
                    context.allowsImplicitAnimation = false
                    for ancestor in ancestors { outline.animator().expandItem(ancestor) }
                }
            }
            select(path: relative)
        }

        private func animateExpansion(_ changes: () -> Void) {
            if parent.reduceMotion {
                withoutAnimation(changes)
                return
            }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                context.allowsImplicitAnimation = false
                changes()
            }
        }

        private func withoutAnimation(_ changes: () -> Void) {
            NSAnimationContext.beginGrouping()
            NSAnimationContext.current.duration = 0
            changes()
            NSAnimationContext.endGrouping()
        }

        private func scrollTo(row: Int) {
            guard let outline else { return }
            outline.scrollRowToVisible(row)
            let visibleRect = outline.visibleRect
            let rows = outline.rows(in: visibleRect)
            guard !rows.contains(row) else { return }
            let centerY = outline.rect(ofRow: row).midY - visibleRect.height / 2
            outline.scroll(NSPoint(x: 0, y: centerY))
        }
    }
}
