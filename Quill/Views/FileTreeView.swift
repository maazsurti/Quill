import AppKit
import SwiftUI

struct FileTreeReveal: Equatable, Sendable {
    let url: URL
    let token: UUID
}

struct FileNode: Identifiable, Hashable {
    let url: URL
    let relativePath: String
    let isDirectory: Bool
    let children: [FileNode]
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
    static func build(root: URL, localPackages: Set<URL> = []) -> [FileNode] {
        contents(of: root, root: root, localPackages: localPackages)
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

    private static func contents(of directory: URL, root: URL, localPackages: Set<URL>) -> [FileNode] {
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
            options: []
        )) ?? []

        var nodes: [FileNode] = []
        for entry in entries {
            let name = entry.lastPathComponent
            if ProjectFileFilter.isHidden(name) || ProjectFileFilter.isExcludedDirectory(name) {
                continue
            }

            let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            let isExpandedFolder = values?.isDirectory == true
                && values?.isPackage != true
                && !ProjectFileFilter.isBundle(name)

            let relativePath = relativePath(from: root, to: entry)
            let isPackage = localPackages.contains(entry.resolvingSymlinksInPath())
            nodes.append(FileNode(
                url: entry,
                relativePath: relativePath,
                isDirectory: isExpandedFolder,
                children: isExpandedFolder
                    ? contents(of: entry, root: root, localPackages: localPackages)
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

private final class FileTreeItem: NSObject {
    let path: String
    let node: FileNode?
    let dependency: PackageDependency?
    let isHeader: Bool
    let children: [FileTreeItem]

    init(node: FileNode) {
        path = node.relativePath
        self.node = node
        dependency = nil
        isHeader = false
        children = node.children.map { FileTreeItem(node: $0) }
    }

    init(headerWith children: [FileTreeItem]) {
        path = "__package_dependencies__"
        node = nil
        dependency = nil
        isHeader = true
        self.children = children
    }

    init(dependency: PackageDependency, children: [FileTreeItem]) {
        path = "__package__\(dependency.id)"
        node = nil
        self.dependency = dependency
        isHeader = false
        self.children = children
    }

    var title: String { node?.name ?? dependency?.name ?? "Package Dependencies" }
    var subtitle: String? { dependency?.version }
    var url: URL? { node?.url ?? dependency?.checkoutURL }
    var isPackageItem: Bool { isHeader || dependency != nil }
    var isExpandable: Bool { isHeader || node?.isDirectory == true || (dependency != nil && !children.isEmpty) }
    var usesPackageIcon: Bool {
        isHeader || node?.icon.usesXcodePackageImage == true || dependency != nil
    }
    var iconKind: String {
        usesPackageIcon ? "package" : (node?.icon.symbol ?? "plain")
    }
}

private final class FileTreeCellView: NSTableCellView {
    static let height: CGFloat = 22
    static let identifier = NSUserInterfaceItemIdentifier("FileTreeCell")

    private let iconView = NSImageView(frame: NSRect(x: 0, y: 0, width: 16, height: 16))
    private let titleField = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        iconView.imageScaling = .scaleProportionallyDown
        titleField.font = .systemFont(ofSize: 12)
        titleField.lineBreakMode = .byTruncatingMiddle
        titleField.maximumNumberOfLines = 1
        titleField.textColor = .labelColor
        addSubview(iconView)
        addSubview(titleField)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(with item: FileTreeItem) {
        setAccessibilityIdentifier("file.row." + item.iconKind)
        if item.usesPackageIcon, let image = XcodeIconProvider.packageImage() {
            iconView.image = image
            iconView.contentTintColor = nil
        } else if let spec = item.node?.icon {
            iconView.image = NSImage(systemSymbolName: spec.symbol, accessibilityDescription: nil)
            iconView.contentTintColor = NSColor(spec.tone.color)
        } else {
            iconView.image = nil
            iconView.contentTintColor = nil
        }
        let font: NSFont = .systemFont(ofSize: 12)
        let text = NSMutableAttributedString(string: item.title, attributes: [
            .font: font,
            .foregroundColor: NSColor.labelColor
        ])
        if let subtitle = item.subtitle {
            text.append(NSAttributedString(string: "  \(subtitle)", attributes: [
                .font: font,
                .foregroundColor: NSColor.secondaryLabelColor
            ]))
        }
        titleField.attributedStringValue = text
        toolTip = item.url?.path ?? ""
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let availableHeight = bounds.height
        let iconY = (availableHeight - 16) / 2
        iconView.frame = NSRect(x: 0, y: iconY, width: 16, height: 16)
        let textY = (availableHeight - titleField.intrinsicContentSize.height) / 2
        titleField.frame = NSRect(
            x: 22,
            y: textY,
            width: max(0, bounds.width - 22),
            height: titleField.intrinsicContentSize.height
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

        if coordinator.root.standardizedFileURL != root.standardizedFileURL
            || coordinator.version != version
            || coordinator.dependencies != dependencies
            || coordinator.localPackages != localPackages {
            coordinator.root = root
            coordinator.version = version
            coordinator.dependencies = dependencies
            coordinator.localPackages = localPackages
            coordinator.items = [:]
            coordinator.nodes = FileTree.build(root: root, localPackages: localPackages)
            coordinator.roots = coordinator.nodes.map { coordinator.treeItem(for: $0) }
            if !dependencies.isEmpty {
                let packageItems = dependencies.map { dependency -> FileTreeItem in
                    let files = dependency.checkoutURL.map {
                        FileTree.buildPackageContents(root: $0, prefix: dependency.id)
                    } ?? []
                    return FileTreeItem(dependency: dependency, children: files.map { coordinator.treeItem(for: $0) })
                }
                coordinator.roots.append(FileTreeItem(headerWith: packageItems))
            }
            coordinator.expanded = FileTreeExpansion.load(for: root)
            outline.reloadData()
            coordinator.restoreExpansion()
            coordinator.lastActivePath = nil
            coordinator.lastRevealToken = nil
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
            let cell = outlineView.makeView(withIdentifier: FileTreeCellView.identifier, owner: self) as? FileTreeCellView ?? {
                let cell = FileTreeCellView(frame: NSRect(x: 0, y: 0, width: tableColumn.width, height: FileTreeCellView.height))
                cell.identifier = FileTreeCellView.identifier
                return cell
            }()
            cell.configure(with: item)
            return cell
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
            FileTreeExpansion.save(expanded, for: root)
        }

        func outlineViewItemDidCollapse(_ notification: Notification) {
            guard let item = notification.userInfo?["NSObject"] as? FileTreeItem else { return }
            if item.isPackageItem {
                packageExpanded.remove(item.path)
                return
            }
            expanded.remove(item.path)
            FileTreeExpansion.save(expanded, for: root)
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
                NSAnimationContext.beginGrouping()
                NSAnimationContext.current.duration = 0.2
                for ancestor in ancestors { outline.animator().expandItem(ancestor) }
                NSAnimationContext.endGrouping()
            }
            select(path: relative)
        }

        private func animateExpansion(_ changes: () -> Void) {
            if parent.reduceMotion {
                withoutAnimation(changes)
                return
            }
            NSAnimationContext.beginGrouping()
            NSAnimationContext.current.duration = 0.2
            NSAnimationContext.current.allowsImplicitAnimation = true
            changes()
            NSAnimationContext.endGrouping()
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
