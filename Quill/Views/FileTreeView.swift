import SwiftUI
import AppKit

struct FileNode: Identifiable, Hashable {
    let url: URL
    let isDirectory: Bool
    let children: [FileNode]

    var id: String { url.path }
    var name: String { url.lastPathComponent }
}

enum FileTree {
    private static let hiddenNames: Set<String> = [
        ".git", ".build", "build", "DerivedData", "xcuserdata", ".DS_Store", ".swiftpm",
    ]

    static func build(root: URL) -> [FileNode] {
        contents(of: root)
    }

    static func icon(for url: URL, isDirectory: Bool) -> String {
        if isDirectory {
            return url.pathExtension.lowercased() == "xcassets" ? "photo.on.rectangle" : "folder"
        }
        switch url.pathExtension.lowercased() {
        case "swift": return "swift"
        case "xcassets": return "photo.on.rectangle"
        case "plist", "json": return "curlybraces"
        default: return "doc.text"
        }
    }

    private static func contents(of directory: URL) -> [FileNode] {
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
            options: []
        )) ?? []

        var nodes: [FileNode] = []
        for entry in entries {
            let name = entry.lastPathComponent
            if hiddenNames.contains(name) { continue }
            let ext = entry.pathExtension.lowercased()
            if ext == "xcodeproj" || ext == "xcworkspace" { continue }

            let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            let isDirectory = values?.isDirectory == true && values?.isPackage != true
            nodes.append(FileNode(
                url: entry,
                isDirectory: isDirectory,
                children: isDirectory ? contents(of: entry) : []
            ))
        }

        return nodes.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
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
    let onOpen: (URL) -> Void

    @State private var nodes: [FileNode] = []
    @State private var collapsed: Set<String> = []

    private var rows: [VisibleFileRow] {
        flatten(nodes, depth: 0)
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(rows) { row in
                    FileRow(
                        node: row.node,
                        depth: row.depth,
                        isExpanded: row.isExpanded,
                        onToggle: { toggle(row.node) },
                        onOpen: onOpen
                    )
                }
            }
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear(perform: reload)
        .onChange(of: version) { reload() }
        .onChange(of: root) { reload() }
    }

    private func reload() {
        nodes = FileTree.build(root: root)
    }

    private func toggle(_ node: FileNode) {
        if collapsed.contains(node.id) {
            collapsed.remove(node.id)
        } else {
            collapsed.insert(node.id)
        }
    }

    private func flatten(_ nodes: [FileNode], depth: Int) -> [VisibleFileRow] {
        var result: [VisibleFileRow] = []
        for node in nodes {
            let isExpanded = !collapsed.contains(node.id)
            result.append(VisibleFileRow(node: node, depth: depth, isExpanded: isExpanded))
            if node.isDirectory && isExpanded {
                result.append(contentsOf: flatten(node.children, depth: depth + 1))
            }
        }
        return result
    }
}

private struct FileRow: View {
    let node: FileNode
    let depth: Int
    let isExpanded: Bool
    let onToggle: () -> Void
    let onOpen: (URL) -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: act) {
            HStack(spacing: 5) {
                if node.isDirectory {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: 8)
                } else {
                    Color.clear.frame(width: 8)
                }

                Image(systemName: FileTree.icon(for: node.url, isDirectory: node.isDirectory))
                    .font(.system(size: 11))
                    .foregroundStyle(node.isDirectory ? .secondary : .primary)
                    .frame(width: 14)

                Text(node.name)
                    .font(.system(size: 11))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(.primary)

                Spacer(minLength: 0)
            }
            .padding(.leading, CGFloat(depth) * 12 + 10)
            .padding(.trailing, 8)
            .frame(height: 20)
            .contentShape(Rectangle())
            .background(isHovering ? Color.primary.opacity(0.06) : Color.clear)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }

    private func act() {
        if node.isDirectory {
            onToggle()
        } else {
            onOpen(node.url)
        }
    }
}
