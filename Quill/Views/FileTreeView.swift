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

    @State private var nodes: [FileNode] = []
    @State private var expanded: Set<String> = []
    @State private var loadedRoot: URL?
    @State private var selection: String?
    @State private var scrolledPath: String?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var rows: [VisibleFileRow] {
        FileTree.visibleRows(nodes: nodes, expanded: expanded)
    }

    var body: some View {
        ScrollViewReader { proxy in
            List(selection: $selection) {
                ForEach(rows) { row in
                    rowView(row)
                }
            }
            .listStyle(.sidebar)
            .environment(\.defaultMinListRowHeight, FileRow.height)
            .environment(\.sidebarRowSize, .small)
            .scrollContentBackground(.hidden)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .onChange(of: scrolledPath) { _, path in
                guard let path else { return }
                proxy.scrollTo(path, anchor: .center)
            }
        }
        .onAppear(perform: reloadIfNeeded)
        .onChange(of: version) { reload() }
        .onChange(of: selection) { _, path in
            guard let path, let node = node(relativePath: path) else { return }
            scrolledPath = path
            if !node.isDirectory {
                onOpen(node.url)
            }
        }
        .onChange(of: activeURL) { _, url in
            guard let url else { return }
            let relative = FileTree.relativePath(from: root, to: url)
            guard !relative.isEmpty else { return }
            selectRow(relativePath: relative)
        }
        .onChange(of: root) {
            loadedRoot = nil
            reloadIfNeeded()
        }
        .onChange(of: reveal) { _, request in
            guard let request, request.url.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path)
            else { return }
            applyReveal(request.url)
        }
    }

    private func node(relativePath: String) -> FileNode? {
        rows.first { $0.node.relativePath == relativePath }?.node
    }

    private func selectRow(relativePath: String) {
        selection = relativePath
        scrolledPath = relativePath
    }

    private func applyReveal(_ url: URL, animated: Bool = true) {
        guard loadedRoot?.standardizedFileURL == root.standardizedFileURL else { return }
        let relative = FileTree.relativePath(from: root, to: url)
        guard !relative.isEmpty else { return }
        var components = relative.split(separator: "/").map(String.init)
        components.removeLast()
        withAnimation(animated ? expansionAnimation : nil) {
            var prefix: [String] = []
            for component in components {
                prefix.append(component)
                expanded.insert(prefix.joined(separator: "/"))
            }
        }
        FileTreeExpansion.save(expanded, for: root)
        selectRow(relativePath: relative)
    }

    private var expansionAnimation: Animation? {
        reduceMotion ? nil : .easeInOut(duration: 0.2)
    }

    private func reloadIfNeeded() {
        if loadedRoot?.standardizedFileURL != root.standardizedFileURL {
            loadedRoot = root
            expanded = FileTreeExpansion.load(for: root)
            reload()
        }
        if let reveal { applyReveal(reveal.url, animated: false) }
    }

    private func reload() {
        nodes = FileTree.build(root: root)
    }

    private func rowView(_ row: VisibleFileRow) -> some View {
        FileRow(
            node: row.node,
            depth: row.depth,
            isExpanded: row.isExpanded,
            onSelect: { activate(row.node) },
            onToggle: { toggle(row.node) }
        )
        .tag(row.node.relativePath)
        .listRowInsets(Self.rowInsets)
        .listRowSeparator(.hidden)
        .id(row.node.relativePath)
    }

    private static let rowInsets = EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 8)

    private func activate(_ node: FileNode) {
        selection = node.relativePath
        scrolledPath = node.relativePath
        if node.isDirectory {
            toggle(node)
        } else {
            onOpen(node.url)
        }
    }

    private func toggle(_ node: FileNode) {
        withAnimation(expansionAnimation) {
            if expanded.contains(node.relativePath) {
                expanded.remove(node.relativePath)
            } else {
                expanded.insert(node.relativePath)
            }
        }
        FileTreeExpansion.save(expanded, for: root)
    }
}

private struct FileRow: View {
    static let height: CGFloat = 22

    let node: FileNode
    let depth: Int
    let isExpanded: Bool
    let onSelect: () -> Void
    let onToggle: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            if node.isDirectory {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .frame(width: 10, height: 16)
                    .onTapGesture(perform: onToggle)
            } else {
                Color.clear.frame(width: 10, height: 16)
            }

            FileIconView(spec: node.icon, size: 12)
                .frame(width: 16, height: 16)

            Text(node.name)
                .font(.system(size: 12))
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(.primary)

            Spacer(minLength: 0)
        }
        .padding(.leading, min(CGFloat(depth) * 14, 112) + 4)
        .padding(.trailing, 8)
        .frame(height: Self.height)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .help(node.url.path)
    }
}
