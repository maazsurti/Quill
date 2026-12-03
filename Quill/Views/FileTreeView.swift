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
    @State private var selectedPath: String?
    @State private var scrolledPath: String?

    private var rows: [VisibleFileRow] {
        FileTree.visibleRows(nodes: nodes, expanded: expanded)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { row in
                        FileRow(
                            node: row.node,
                            depth: row.depth,
                            isExpanded: row.isExpanded,
                            isActive: row.node.url.standardizedFileURL == activeURL?.standardizedFileURL,
                            isSelected: row.node.relativePath == selectedPath,
                            onToggle: { toggle(row.node) },
                            onOpen: onOpen
                        )
                        .id(row.id)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: selectedPath) {
                guard let selectedPath, scrolledPath != selectedPath else { return }
                scrolledPath = selectedPath
                proxy.scrollTo(selectedPath, anchor: .center)
            }
        }
        .onAppear(perform: reloadIfNeeded)
        .onChange(of: version) { reload() }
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

    private func applyReveal(_ url: URL) {
        guard loadedRoot?.standardizedFileURL == root.standardizedFileURL else { return }
        let relative = FileTree.relativePath(from: root, to: url)
        guard !relative.isEmpty else { return }
        var components = relative.split(separator: "/").map(String.init)
        components.removeLast()
        var prefix: [String] = []
        for component in components {
            prefix.append(component)
            expanded.insert(prefix.joined(separator: "/"))
        }
        FileTreeExpansion.save(expanded, for: root)
        selectedPath = relative
    }

    private func reloadIfNeeded() {
        if loadedRoot?.standardizedFileURL != root.standardizedFileURL {
            loadedRoot = root
            expanded = FileTreeExpansion.load(for: root)
            reload()
        }
        if let reveal { applyReveal(reveal.url) }
    }

    private func reload() {
        nodes = FileTree.build(root: root)
    }

    private func toggle(_ node: FileNode) {
        if expanded.contains(node.relativePath) {
            expanded.remove(node.relativePath)
        } else {
            expanded.insert(node.relativePath)
        }
        FileTreeExpansion.save(expanded, for: root)
    }
}

private struct FileRow: View {
    let node: FileNode
    let depth: Int
    let isExpanded: Bool
    let isActive: Bool
    let isSelected: Bool
    let onToggle: () -> Void
    let onOpen: (URL) -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: act) {
            HStack(spacing: 6) {
                if node.isDirectory {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: 10)
                } else {
                    Color.clear.frame(width: 10)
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
            .frame(height: 22)
            .contentShape(Rectangle())
            .background(background, in: .rect(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(node.url.path)
    }

    private var background: Color {
        if isSelected { return Color.accentColor.opacity(0.32) }
        if isActive { return Color.accentColor.opacity(0.22) }
        if isHovering { return Color.primary.opacity(0.06) }
        return .clear
    }

    private func act() {
        if node.isDirectory {
            onToggle()
        } else {
            onOpen(node.url)
        }
    }
}
