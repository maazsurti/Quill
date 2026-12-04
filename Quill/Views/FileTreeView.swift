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

    var id: String { relativePath }
    var name: String { url.lastPathComponent }
    var icon: FileIconSpec { FileIcon.spec(for: url, isDirectory: isDirectory) }
}

enum FileTree {
    static func build(root: URL) -> [FileNode] {
        contents(of: root, root: root)
    }

    static func visibleRows(nodes: [FileNode], expanded: Set<String>) -> [VisibleFileRow] {
        flatten(nodes, depth: 0, expanded: expanded)
    }

    private static func contents(of directory: URL, root: URL) -> [FileNode] {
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
            nodes.append(FileNode(
                url: entry,
                relativePath: relativePath,
                isDirectory: isExpandedFolder,
                children: isExpandedFolder ? contents(of: entry, root: root) : []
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
    let onOpen: (URL) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        FileTreeOutlineView(
            root: root,
            version: version,
            activeURL: activeURL,
            reveal: reveal,
            reduceMotion: reduceMotion,
            onOpen: onOpen
        )
    }
}

private final class FileTreeItem: NSObject {
    let node: FileNode

    init(node: FileNode) {
        self.node = node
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

    func configure(with node: FileNode) {
        let spec = node.icon
        iconView.image = NSImage(systemSymbolName: spec.symbol, accessibilityDescription: nil)
        iconView.contentTintColor = NSColor(spec.tone.color)
        titleField.stringValue = node.name
        toolTip = node.url.path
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
        outline.selectionHighlightStyle = .sourceList
        outline.backgroundColor = .clear
        outline.gridStyleMask = []
        outline.allowsMultipleSelection = false
        outline.autosaveExpandedItems = false
        outline.autoresizesOutlineColumn = true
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
        outline.autoresizingMask = [.width]
        context.coordinator.outline = outline
        outline.dataSource = context.coordinator
        outline.delegate = context.coordinator
        outline.target = context.coordinator
        outline.action = #selector(Coordinator.rowClicked(_:))
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        guard let outline = coordinator.outline else { return }

        if coordinator.root.standardizedFileURL != root.standardizedFileURL || coordinator.version != version {
            coordinator.root = root
            coordinator.version = version
            coordinator.items = [:]
            coordinator.nodes = FileTree.build(root: root)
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
        var nodes: [FileNode] = []
        var items: [String: FileTreeItem] = [:]
        var expanded: Set<String> = []
        var lastActivePath: String?
        var lastRevealToken: UUID?
        var suppressSelection = false
        var lastSelectionOpenedPath: String?

        init(_ parent: FileTreeOutlineView) {
            self.parent = parent
            super.init()
        }

        private func treeItem(for node: FileNode) -> FileTreeItem {
            if let item = items[node.relativePath] { return item }
            let item = FileTreeItem(node: node)
            items[node.relativePath] = item
            return item
        }

        private func node(at path: String) -> FileNode? {
            var current = nodes
            var result: FileNode?
            for component in path.split(separator: "/") {
                guard let match = current.first(where: { $0.name == component }) else { return nil }
                result = match
                current = match.children
            }
            return result
        }

        private func item(at path: String) -> FileTreeItem? {
            guard let node = node(at: path) else { return nil }
            return treeItem(for: node)
        }

        private func children(of item: Any?) -> [FileNode] {
            guard let item else { return nodes }
            return (item as? FileTreeItem)?.node.children ?? []
        }

        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            children(of: item).count
        }

        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            treeItem(for: children(of: item)[index])
        }

        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
            (item as? FileTreeItem)?.node.isDirectory == true
        }

        func outlineView(
            _ outlineView: NSOutlineView,
            objectValueFor tableColumn: NSTableColumn?,
            byItem item: Any?
        ) -> Any? {
            (item as? FileTreeItem)?.node.name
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
            cell.configure(with: item.node)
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
            (item as? FileTreeItem)?.node.url.path ?? ""
        }

        func outlineViewItemDidExpand(_ notification: Notification) {
            guard let item = notification.userInfo?["NSObject"] as? FileTreeItem else { return }
            expanded.insert(item.node.relativePath)
            FileTreeExpansion.save(expanded, for: root)
        }

        func outlineViewItemDidCollapse(_ notification: Notification) {
            guard let item = notification.userInfo?["NSObject"] as? FileTreeItem else { return }
            expanded.remove(item.node.relativePath)
            FileTreeExpansion.save(expanded, for: root)
        }

        @objc func rowClicked(_ outlineView: NSOutlineView) {
            let row = outlineView.clickedRow >= 0 ? outlineView.clickedRow : outlineView.selectedRow
            guard row >= 0, let item = outlineView.item(atRow: row) as? FileTreeItem else { return }
            let path = item.node.relativePath
            defer { lastSelectionOpenedPath = nil }
            if item.node.isDirectory {
                animateExpansion {
                    if outlineView.isItemExpanded(item) {
                        outlineView.animator().collapseItem(item)
                    } else {
                        outlineView.animator().expandItem(item)
                    }
                }
            } else if lastSelectionOpenedPath != path {
                parent.onOpen(item.node.url)
            }
        }

        func outlineViewSelectionDidChange(_ notification: Notification) {
            guard let outline, !suppressSelection else { return }
            let row = outline.selectedRow
            guard row >= 0, let item = outline.item(atRow: row) as? FileTreeItem, !item.node.isDirectory else { return }
            lastSelectionOpenedPath = item.node.relativePath
            parent.onOpen(item.node.url)
            scrollTo(row: row)
        }

        func restoreExpansion() {
            guard let outline else { return }
            let paths = expanded.sorted { $0.split(separator: "/").count < $1.split(separator: "/").count }
            withoutAnimation {
                for path in paths {
                    guard let item = self.item(at: path) else { continue }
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
            guard !relative.isEmpty, node(at: relative) != nil else { return }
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
