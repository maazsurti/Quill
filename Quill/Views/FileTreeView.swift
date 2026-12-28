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

    init(url: URL, relativePath: String, isDirectory: Bool, children: [FileNode]) {
        self.url = url
        self.relativePath = relativePath
        self.isDirectory = isDirectory
        self.children = children
    }

    var id: String { relativePath }
    var name: String { url.lastPathComponent }
    var icon: FileIconSpec { FileIcon.spec(for: url, isDirectory: isDirectory) }
}

enum FileTree {
    static let entryLimit = 20_000

    static func isRootDotEntry(_ name: String) -> Bool {
        name.hasPrefix(".") && name != ".git" && name != ".build"
    }

    static func build(root: URL, localPackages: Set<URL> = [], hiddenPaths: Set<URL> = [], includeRootDotEntries: Bool = true) -> [FileNode] {
        contents(of: root, root: root, localPackages: localPackages, hiddenPaths: hiddenPaths, prefix: "", budget: ScanBudget(limit: entryLimit), includeRootDotEntries: includeRootDotEntries)
    }

    static func topLevel(root: URL, localPackages: Set<URL> = [], hiddenPaths: Set<URL> = []) -> [FileNode] {
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
            options: []
        )) ?? []
        var nodes: [FileNode] = []
        for entry in entries {
            let name = entry.lastPathComponent
            if !isRootDotEntry(name) && (ProjectFileFilter.isHidden(name) || ProjectFileFilter.isExcludedDirectory(name)) {
                continue
            }
            if hiddenPaths.contains(entry.resolvingSymlinksInPath()) {
                continue
            }
            if localPackages.contains(entry.resolvingSymlinksInPath()) {
                continue
            }
            let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            let isDirectory = values?.isDirectory == true
                && values?.isPackage != true
                && !ProjectFileFilter.isBundle(name)
            nodes.append(FileNode(
                url: entry,
                relativePath: relativePath(from: root, to: entry),
                isDirectory: isDirectory,
                children: []
            ))
        }
        return nodes.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    static func refreshChildren(of directory: URL, root: URL, prefix: String, localPackages: Set<URL>, hiddenPaths: Set<URL> = []) -> [FileNode] {
        contents(of: directory, root: root, localPackages: localPackages, hiddenPaths: hiddenPaths, prefix: prefix, budget: ScanBudget(limit: entryLimit))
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
        build(root: root, includeRootDotEntries: false).map { prefixed($0, prefix: prefix) }
    }

    private static func prefixed(_ node: FileNode, prefix: String) -> FileNode {
        FileNode(
            url: node.url,
            relativePath: "\(prefix)/\(node.relativePath)",
            isDirectory: node.isDirectory,
            children: node.children.map { prefixed($0, prefix: prefix) }
        )
    }

    static func visibleRows(nodes: [FileNode], expanded: Set<String>) -> [VisibleFileRow] {
        flatten(nodes, depth: 0, expanded: expanded)
    }

    private struct ScanResult {
        var nodes: [FileNode]
        var removedPackage = false
    }

    private static func contents(
        of directory: URL,
        root: URL,
        localPackages: Set<URL>,
        hiddenPaths: Set<URL>,
        prefix: String,
        budget: ScanBudget,
        includeRootDotEntries: Bool = true
    ) -> [FileNode] {
        scan(of: directory, root: root, localPackages: localPackages, hiddenPaths: hiddenPaths, prefix: prefix, budget: budget, includeRootDotEntriesAtThisLevel: prefix.isEmpty && includeRootDotEntries).nodes
    }

    private static func scan(
        of directory: URL,
        root: URL,
        localPackages: Set<URL>,
        hiddenPaths: Set<URL>,
        prefix: String,
        budget: ScanBudget,
        includeRootDotEntriesAtThisLevel: Bool
    ) -> ScanResult {
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
            options: []
        )) ?? []

        var nodes: [FileNode] = []
        var removedPackage = false
        for entry in entries {
            guard budget.remaining > 0 else { break }
            budget.remaining -= 1
            let name = entry.lastPathComponent
            let isAllowedDotEntry = includeRootDotEntriesAtThisLevel && isRootDotEntry(name)
            if !isAllowedDotEntry && (ProjectFileFilter.isHidden(name) || ProjectFileFilter.isExcludedDirectory(name)) {
                continue
            }
            if hiddenPaths.contains(entry.resolvingSymlinksInPath()) {
                continue
            }
            if localPackages.contains(entry.resolvingSymlinksInPath()) {
                removedPackage = true
                continue
            }

            let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            let isExpandedFolder = values?.isDirectory == true
                && values?.isPackage != true
                && !ProjectFileFilter.isBundle(name)

            let relativePath = relativePath(from: root, to: entry)
            var children: [FileNode] = []
            if isExpandedFolder {
                let contents = scan(of: entry, root: root, localPackages: localPackages, hiddenPaths: hiddenPaths, prefix: relativePath, budget: budget, includeRootDotEntriesAtThisLevel: false)
                children = contents.nodes
                if children.isEmpty && contents.removedPackage {
                    removedPackage = true
                    continue
                }
            }
            nodes.append(FileNode(
                url: entry,
                relativePath: relativePath,
                isDirectory: isExpandedFolder,
                children: children
            ))
        }

        return ScanResult(
            nodes: nodes.sorted { lhs, rhs in
                if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            },
            removedPackage: removedPackage
        )
    }

    static func canonicalPath(_ url: URL) -> String {
        var parts = url.standardizedFileURL.path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        var resolved: [String] = []
        var index = 0
        var restarts = 0
        while index < parts.count {
            resolved.append(parts[index])
            let current = "/" + resolved.joined(separator: "/")
            if let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: current) {
                let destParts = destination.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
                if destination.hasPrefix("/") {
                    resolved = destParts
                } else {
                    resolved = Array(resolved.dropLast()) + destParts
                }
                parts = resolved + parts.suffix(from: index + 1)
                resolved = []
                index = 0
                restarts += 1
                if restarts > 40 { break }
                continue
            }
            index += 1
        }
        return "/" + resolved.joined(separator: "/")
    }

    static func relativePath(from root: URL, to url: URL) -> String {
        let rootStandard = root.standardizedFileURL.path
        let pathStandard = url.standardizedFileURL.path
        if pathStandard == rootStandard { return "" }
        if pathStandard.hasPrefix(rootStandard + "/") {
            return String(pathStandard.dropFirst(rootStandard.count + 1))
        }
        let rootPath = canonicalPath(root)
        let path = canonicalPath(url)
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
    var schemaVersion: Int = 0
}

enum FileTreeCacheStore {
    static let currentSchemaVersion = 1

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
              cache.schemaVersion == currentSchemaVersion,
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
            guard let current = signature(of: directory) else {
                result.insert(path)
                continue
            }
            if abs(current - stored) > 0.001 {
                result.insert(path)
            }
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

enum FileTreeEmptyState: Equatable {
    case none
    case noFiles
    case noMatches
}

struct FileTreeView: View {
    let root: URL
    let projectURL: URL
    let projectName: String
    var projectIcon: NSImage? = nil
    let version: Int
    let activeURL: URL?
    let reveal: FileTreeReveal?
    let dependencies: [PackageDependency]
    let localPackages: Set<URL>
    let hiddenPaths: Set<URL>
    let isPackageActionRunning: Bool
    let filter: String
    let navigator: NavigatorActions
    let rename: NavigatorRenameRequest?
    let onAddPackage: () -> Void
    let onResetPackageCaches: () -> Void
    let onResolvePackages: () -> Void
    let onUpdatePackages: () -> Void
    var bottomInset: CGFloat = 0
    let onOpen: (URL) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(NavigatorSize.storageKey) private var sidebarFontSize: Double = NavigatorSize.defaultSize
    @State private var isTreeLoading = false
    @State private var treeEmptyState: FileTreeEmptyState = .none

    private var navigatorSize: NavigatorSize {
        NavigatorSize(fontSize: NavigatorSize.clamp(sidebarFontSize))
    }

    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    private var effectiveSize: NavigatorSize {
        NavigatorSize(fontSize: navigatorSize.fontSize * chrome.scale)
    }

    var body: some View {
        FileTreeOutlineView(
            root: root,
            projectURL: projectURL,
            projectName: projectName,
            projectIcon: projectIcon,
            version: version,
            activeURL: activeURL,
            reveal: reveal,
            dependencies: dependencies,
            localPackages: localPackages,
            hiddenPaths: hiddenPaths,
            isPackageActionRunning: isPackageActionRunning,
            filter: filter,
            navigator: navigator,
            rename: rename,
            onAddPackage: onAddPackage,
            onResetPackageCaches: onResetPackageCaches,
            onResolvePackages: onResolvePackages,
            onUpdatePackages: onUpdatePackages,
            bottomInset: bottomInset,
            size: effectiveSize,
            reduceMotion: reduceMotion,
            onLoadingChange: { isTreeLoading = $0 },
            onEmptyStateChange: { treeEmptyState = $0 },
            onOpen: onOpen
        )
        .padding(.horizontal, 8)
        .overlay(alignment: .top) {
            if isTreeLoading {
                ProgressView()
                    .controlSize(.small)
                    .padding(.top, 8)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .topLeading) {
            if !isTreeLoading, treeEmptyState != .none {
                Text(treeEmptyState == .noFiles ? "No Files" : "No Matches")
                    .font(chrome.font(navigatorSize.fontSize))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 22)
                    .padding(.top, effectiveSize.rowHeight + 4)
                    .allowsHitTesting(false)
            }
        }
    }
}

@MainActor private final class FileTreeItem: NSObject {
    static let truncatingMiddleStyle: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingMiddle
        return style
    }()

    private struct SymbolKey: Hashable {
        let name: String
        let pointSize: CGFloat
    }

    private static var symbolCache: [SymbolKey: NSImage] = [:]

    static func symbolImage(named name: String, pointSize: CGFloat) -> NSImage? {
        let key = SymbolKey(name: name, pointSize: pointSize)
        if let cached = symbolCache[key] { return cached }
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: pointSize, weight: .regular)) else {
            return nil
        }
        symbolCache[key] = image
        return image
    }

    static func projectIconImage(_ icon: NSImage?, size: NavigatorSize) -> NSImage? {
        icon ?? XcodeIconProvider.projectImage()
            ?? symbolImage(named: "shippingbox", pointSize: size.iconSize)
    }

    let path: String
    let node: FileNode?
    let rootURL: URL?
    let dependency: PackageDependency?
    let isHeader: Bool
    var children: [FileTreeItem]
    let iconKind: String
    let displayTitle: NSAttributedString
    let accessibilityID: String
    var iconImage: NSImage?
    let iconTint: NSColor?
    let isLoading: Bool
    let failure: String?
    let trailingText: String?
    var isPackageContent = false

    init(node: FileNode, size: NavigatorSize) {
        path = node.relativePath
        self.node = node
        dependency = nil
        rootURL = nil
        isHeader = false
                        children = node.children.map { FileTreeItem(node: $0, size: size) }
        let spec = node.icon
        iconKind = spec.symbol
        accessibilityID = "file.row." + iconKind
        displayTitle = NSAttributedString(string: node.name, attributes: [
            .font: NSFont.systemFont(ofSize: size.fontSize),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: FileTreeItem.truncatingMiddleStyle
        ])
        iconImage = Self.symbolImage(named: spec.symbol, pointSize: size.iconSize)
        iconTint = NSColor(spec.tone.color)
        isLoading = false
        failure = nil
        trailingText = nil
    }

    init(headerWith children: [FileTreeItem], size: NavigatorSize) {
        path = "__package_dependencies__"
        node = nil
        dependency = nil
        rootURL = nil
        isHeader = true
                        self.children = children
        iconKind = "package"
        accessibilityID = "navigator.packageDependencies"
        displayTitle = NSAttributedString(string: "Package Dependencies", attributes: [
            .font: NSFont.systemFont(ofSize: size.headerFontSize, weight: .bold),
            .foregroundColor: NSColor.secondaryLabelColor
        ])
        iconImage = nil
        iconTint = nil
        isLoading = false
        failure = nil
        trailingText = nil
    }

    init(dependency: PackageDependency, children: [FileTreeItem], size: NavigatorSize) {
        path = "__package__\(dependency.id)"
        node = nil
        rootURL = nil
        self.dependency = dependency
        isHeader = false
                        self.children = children
        iconKind = "package"
        accessibilityID = "file.row.package"
        displayTitle = NSAttributedString(string: dependency.name, attributes: [
            .font: NSFont.systemFont(ofSize: size.fontSize),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: FileTreeItem.truncatingMiddleStyle
        ])
        iconImage = XcodeIconProvider.packageImage()
        iconTint = nil
        isLoading = dependency.isLoading
        failure = dependency.failure
        trailingText = dependency.isLoading ? nil : (dependency.failure != nil ? "Not resolved" : (dependency.version.isEmpty ? nil : dependency.version))
    }

    init(rootWith children: [FileTreeItem], url: URL, title: String, size: NavigatorSize, icon: NSImage? = nil) {
        path = "__root__"
        node = nil
        dependency = nil
        isHeader = false
        self.children = children
        rootURL = url
        iconKind = "project"
        accessibilityID = "file.row.project"
        displayTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: size.fontSize),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: FileTreeItem.truncatingMiddleStyle
        ])
        iconImage = Self.projectIconImage(icon, size: size)
        iconTint = nil
        isLoading = false
        failure = nil
        trailingText = nil
    }

    init(dotfilesWith children: [FileTreeItem], url: URL, size: NavigatorSize) {
        path = "__dotfiles__"
        node = nil
        dependency = nil
        isHeader = false
        self.children = children
        rootURL = url
        iconKind = "folder"
        accessibilityID = "file.row.dotfiles"
        displayTitle = NSAttributedString(string: "Dotfiles", attributes: [
            .font: NSFont.systemFont(ofSize: size.fontSize),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: FileTreeItem.truncatingMiddleStyle
        ])
        iconImage = Self.symbolImage(named: "folder", pointSize: size.iconSize)
        iconTint = nil
        isLoading = false
        failure = nil
        trailingText = nil
    }

    var title: String { node?.name ?? dependency?.name ?? (isDotfiles ? "Dotfiles" : "Package Dependencies") }
    var url: URL? { node?.url ?? dependency?.checkoutURL ?? rootURL }
    var isPackageItem: Bool { isHeader || dependency != nil }
    var isRoot: Bool { path == "__root__" }
    var isDotfiles: Bool { path == "__dotfiles__" }
    var isExpandable: Bool { isHeader || isRoot || (isDotfiles && !children.isEmpty) || node?.isDirectory == true || (dependency != nil && !children.isEmpty) }
    var isProjectContent: Bool { node != nil && !isPackageContent }
    var isDirectoryLike: Bool { isRoot || isDotfiles || node?.isDirectory == true }
}

private final class FileTreeCellView: NSTableCellView {
    static func height(for size: NavigatorSize) -> CGFloat { size.rowHeight }
    static let identifier = NSUserInterfaceItemIdentifier("FileTreeCell")

    private let iconView = NSImageView(frame: .zero)
    private let titleField = NSTextField(labelWithString: "")
    private let trailingField = NSTextField(labelWithString: "")
    private let spinner = NSProgressIndicator(frame: .zero)
    private var size = NavigatorSize(fontSize: NavigatorSize.defaultSize)
    private var item: FileTreeItem?
    private var originalName: String?
    var onCommitName: ((FileTreeItem, String) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        iconView.imageScaling = .scaleProportionallyDown
        titleField.font = .systemFont(ofSize: size.fontSize)
        titleField.lineBreakMode = .byTruncatingMiddle
        titleField.maximumNumberOfLines = 1
        titleField.textColor = .labelColor
        titleField.isEditable = false
        titleField.isSelectable = false
        titleField.isBordered = false
        titleField.drawsBackground = false
        titleField.focusRingType = .none
        titleField.delegate = self
        textField = titleField
        trailingField.font = .systemFont(ofSize: size.fontSize - 1)
        trailingField.textColor = .secondaryLabelColor
        trailingField.lineBreakMode = .byTruncatingTail
        trailingField.maximumNumberOfLines = 1
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        addSubview(iconView)
        addSubview(titleField)
        addSubview(trailingField)
        addSubview(spinner)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(with item: FileTreeItem, size: NavigatorSize, editing: Bool) {
        self.item = item
        self.size = size
        titleField.font = .systemFont(ofSize: size.fontSize)
        titleField.isEditable = editing
        titleField.isSelectable = editing
        titleField.isBordered = editing
        titleField.drawsBackground = editing
        titleField.backgroundColor = editing ? .textBackgroundColor : .clear
        titleField.focusRingType = editing ? .default : .none
        trailingField.font = .systemFont(ofSize: size.fontSize - 1)
        setAccessibilityIdentifier(item.accessibilityID)
        iconView.image = item.iconImage
        iconView.contentTintColor = item.iconTint
        titleField.attributedStringValue = item.displayTitle
        trailingField.stringValue = item.trailingText ?? ""
        trailingField.isHidden = item.trailingText == nil
        trailingField.textColor = item.failure == nil ? .secondaryLabelColor : .systemRed
        spinner.isHidden = !item.isLoading
        if item.isLoading {
            spinner.startAnimation(nil)
        } else {
            spinner.stopAnimation(nil)
        }
        let alpha: CGFloat = item.isLoading ? 0.45 : 1
        iconView.alphaValue = alpha
        titleField.alphaValue = alpha
        trailingField.alphaValue = alpha
        toolTip = item.failure ?? item.url?.path ?? ""
        needsLayout = true
    }

    func beginEditing() {
        originalName = titleField.stringValue
        titleField.isEditable = true
        titleField.isSelectable = true
        titleField.isBordered = true
        titleField.drawsBackground = true
        titleField.backgroundColor = .textBackgroundColor
        titleField.focusRingType = .default
        window?.makeFirstResponder(titleField)
        if let editor = titleField.currentEditor() {
            let name = titleField.stringValue
            var length = (name as NSString).length
            if item?.node?.isDirectory == false, let dot = name.lastIndex(of: "."), dot != name.startIndex {
                length = name.distance(from: name.startIndex, to: dot)
            }
            editor.selectedRange = NSRange(location: 0, length: length)
        }
    }

    override func layout() {
        super.layout()
        let availableHeight = bounds.height
        let iconSize = size.iconSize
        let iconY = (availableHeight - iconSize) / 2
        iconView.frame = NSRect(x: 0, y: iconY, width: iconSize, height: iconSize)
        let textInset = iconSize + 6
        let textY = (availableHeight - titleField.intrinsicContentSize.height) / 2
        let spinnerSize = spinner.intrinsicContentSize.width
        let trailingWidth = trailingField.isHidden
            ? 0
            : min(
                ceil((trailingField.stringValue as NSString).size(withAttributes: [
                    .font: trailingField.font ?? NSFont.systemFont(ofSize: size.fontSize - 1)
                ]).width) + 10,
                bounds.width * 0.38
            )
        var visibleWidth = bounds.width
        var ancestor = superview
        while let view = ancestor, !(view is NSOutlineView) {
            ancestor = view.superview
        }
        if let outline = ancestor as? NSOutlineView {
            let rightInOutline = convert(NSPoint(x: bounds.maxX, y: 0), to: outline).x
            visibleWidth = max(0, bounds.width - max(0, rightInOutline - outline.bounds.width))
        }
        let trailingX = visibleWidth - max(trailingWidth, spinner.isHidden ? 0 : spinnerSize) - 8
        trailingField.frame = NSRect(
            x: trailingX,
            y: textY,
            width: trailingWidth,
            height: trailingField.intrinsicContentSize.height
        )
        let spinnerX = visibleWidth - spinnerSize - 8
        let titleLimit = spinner.isHidden
            ? (trailingWidth > 0 ? trailingX - 6 : visibleWidth)
            : spinnerX - 6
        titleField.frame = NSRect(
            x: textInset,
            y: textY,
            width: max(0, titleLimit - textInset),
            height: titleField.intrinsicContentSize.height
        )
        spinner.frame = NSRect(
            x: spinnerX,
            y: (availableHeight - spinnerSize) / 2,
            width: spinnerSize,
            height: spinnerSize
        )
    }
}

extension FileTreeCellView: NSTextFieldDelegate {
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard commandSelector == #selector(NSResponder.cancelOperation) else { return false }
        if let originalName {
            titleField.stringValue = originalName
        }
        var ancestor: NSView? = superview
        while let view = ancestor, !(view is NSOutlineView) {
            ancestor = view.superview
        }
        window?.makeFirstResponder(ancestor ?? self)
        return true
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard let item else { return }
        let name = titleField.stringValue
        let editing = titleField.isEditable
        originalName = nil
        titleField.isEditable = false
        titleField.isSelectable = false
        titleField.isBordered = false
        titleField.drawsBackground = false
        titleField.backgroundColor = .clear
        titleField.focusRingType = .none
        guard editing else { return }
        onCommitName?(item, name)
    }
}

private final class FileTreeHeaderCellView: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("FileTreeHeaderCell")

    private let titleField = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        titleField.lineBreakMode = .byTruncatingMiddle
        titleField.maximumNumberOfLines = 1
        addSubview(titleField)
        setAccessibilityIdentifier("navigator.packageDependencies")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(with item: FileTreeItem) {
        titleField.attributedStringValue = item.displayTitle
        setAccessibilityIdentifier(item.accessibilityID)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let height = titleField.intrinsicContentSize.height
        titleField.frame = NSRect(
            x: 0,
            y: max(0, (bounds.height - height) / 2),
            width: bounds.width,
            height: height
        )
    }
}
final class FileTreeOutline: NSOutlineView {
    var bottomContentInset: CGFloat = 0

    override func setFrameSize(_ size: NSSize) {
        var size = size
        if bottomContentInset > 0, size.height > 0, size.height != frame.height,
           let clipHeight = enclosingScrollView?.contentView.frame.height,
           size.height > clipHeight {
            size.height += bottomContentInset
        }
        super.setFrameSize(size)
    }

    var headerMenuProvider: (() -> NSMenu?)?
    var rowMenuProvider: ((Int) -> NSMenu?)?
    var emptyMenuProvider: (() -> NSMenu?)?
    var contextRowHandler: ((Int) -> Void)?
    var keyHandler: ((NSEvent) -> Bool)?
    var undoManagerProvider: (() -> UndoManager?)?

    override var undoManager: UndoManager? {
        undoManagerProvider?() ?? super.undoManager
    }
    var focusHandler: ((Bool) -> Void)?

    func rowIndex(forPath path: String) -> Int {
        for row in 0..<numberOfRows {
            if let item = item(atRow: row) as? FileTreeItem, item.path == path {
                return row
            }
        }
        return -1
    }

    func rowIndex(forURL url: URL) -> Int {
        let target = FileTree.canonicalPath(url)
        for row in 0..<numberOfRows {
            guard let item = item(atRow: row) as? FileTreeItem else { continue }
            if let itemURL = item.url, FileTree.canonicalPath(itemURL) == target {
                return row
            }
        }
        return -1
    }

    func contextMenu(forRow row: Int) -> NSMenu? {
        rowMenuProvider?(row)
    }

    func emptyContextMenu() -> NSMenu? {
        emptyMenuProvider?()
    }

    func selectRowContext(_ row: Int) {
        contextRowHandler?(row)
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { focusHandler?(true) }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { focusHandler?(false) }
        return resigned
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let row = row(at: convert(event.locationInWindow, from: nil))
        guard row >= 0, let item = item(atRow: row) as? FileTreeItem else {
            return emptyMenuProvider?()
        }
        if item.isHeader {
            return headerMenuProvider?()
        }
        return rowMenuProvider?(row)
    }

    override func keyDown(with event: NSEvent) {
        if keyHandler?(event) == true { return }
        super.keyDown(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        let row = row(at: convert(event.locationInWindow, from: nil))
        if row >= 0 { contextRowHandler?(row) }
        super.rightMouseDown(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        let row = row(at: convert(event.locationInWindow, from: nil))
        guard row >= 0, let item = item(atRow: row) as? FileTreeItem, item.isHeader else {
            super.mouseDown(with: event)
            return
        }
        if isItemExpanded(item) {
            collapseItem(item)
        } else {
            expandItem(item)
        }
    }
}

private struct FileTreeOutlineView: NSViewRepresentable {
    let root: URL
    let projectURL: URL
    let projectName: String
    var projectIcon: NSImage? = nil
    let version: Int
    let activeURL: URL?
    let reveal: FileTreeReveal?
    let dependencies: [PackageDependency]
    let localPackages: Set<URL>
    let hiddenPaths: Set<URL>
    let isPackageActionRunning: Bool
    let filter: String
    let navigator: NavigatorActions
    let rename: NavigatorRenameRequest?
    let onAddPackage: () -> Void
    let onResetPackageCaches: () -> Void
    let onResolvePackages: () -> Void
    let onUpdatePackages: () -> Void
    var bottomInset: CGFloat = 0
    let size: NavigatorSize
    let reduceMotion: Bool
    let onLoadingChange: (Bool) -> Void
    let onEmptyStateChange: (FileTreeEmptyState) -> Void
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

        let outline = FileTreeOutline()
        outline.style = .inset
        outline.headerView = nil
        outline.rowHeight = size.rowHeight
        outline.indentationPerLevel = 14
        outline.backgroundColor = .clear
        outline.gridStyleMask = []
        outline.allowsMultipleSelection = false
        outline.autosaveExpandedItems = false
        outline.autoresizesOutlineColumn = false
        outline.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        outline.focusRingType = .none
        outline.bottomContentInset = bottomInset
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
        outline.headerMenuProvider = { [weak coordinator = context.coordinator] in
            coordinator?.packageMenu()
        }
        outline.rowMenuProvider = { [weak coordinator = context.coordinator] row in
            coordinator?.rowMenu(row: row)
        }
        outline.emptyMenuProvider = { [weak coordinator = context.coordinator] in
            coordinator?.emptyMenu()
        }
        outline.contextRowHandler = { [weak coordinator = context.coordinator] row in
            coordinator?.selectContextRow(row)
        }
        outline.keyHandler = { [weak coordinator = context.coordinator] event in
            coordinator?.handleKey(event) ?? false
        }
        outline.undoManagerProvider = { [weak coordinator = context.coordinator] in
            coordinator?.navigator?.undoManager
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        let iconChanged = coordinator.projectIcon !== projectIcon
        coordinator.projectIcon = projectIcon
        if let outline = coordinator.outline as? FileTreeOutline, outline.bottomContentInset != bottomInset {
            outline.bottomContentInset = bottomInset
        }
        coordinator.setNavigator(navigator)
        guard coordinator.outline != nil else { return }
        coordinator.setFilter(filter)
        coordinator.applyRenameRequest(rename)

        let sizeChanged = coordinator.size != size
        coordinator.size = size
        if sizeChanged { coordinator.outline?.rowHeight = size.rowHeight }

        let rootChanged = coordinator.root.standardizedFileURL != root.standardizedFileURL
        let localPackagesChanged = coordinator.localPackages != localPackages
        let hiddenPathsChanged = coordinator.hiddenPaths != hiddenPaths
        let packageListChanged = Set(coordinator.dependencies.map(\.identity)) != Set(dependencies.map(\.identity))
        let packageStateChanged = coordinator.dependencies != dependencies && !packageListChanged
        if rootChanged || localPackagesChanged || hiddenPathsChanged {
            coordinator.root = root
            coordinator.version = version
            coordinator.dependencies = dependencies
            coordinator.localPackages = localPackages
            coordinator.hiddenPaths = hiddenPaths
            if rootChanged {
                coordinator.clearPackageCache()
            }
            coordinator.loadFull(force: localPackagesChanged || hiddenPathsChanged)
            coordinator.lastActivePath = nil
            coordinator.lastRevealToken = nil
        } else if sizeChanged {
            coordinator.dependencies = dependencies
            coordinator.rebuildItems()
        } else if packageListChanged || packageStateChanged {
            coordinator.dependencies = dependencies
            coordinator.updatePackages()
        }
        if coordinator.version != version {
            coordinator.version = version
            if coordinator.renamingPath == nil {
                coordinator.refreshVisible()
            }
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
        if iconChanged {
            coordinator.applyProjectIcon()
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
        var parent: FileTreeOutlineView
        weak var outline: NSOutlineView?
        var root = URL(fileURLWithPath: "/")
        var version = -1
        var projectIcon: NSImage?
        var loadToken = 0
        private var fullLoadInFlight = false
        private var pendingVisibleRefresh = false
        private var visibleRefreshTask: Task<Void, Never>?
        var dependencies: [PackageDependency] = []
        var localPackages: Set<URL> = []
        var hiddenPaths: Set<URL> = []
        var size = NavigatorSize(fontSize: NavigatorSize.defaultSize)
        var nodes: [FileNode] = []
        var roots: [FileTreeItem] = []
        var items: [String: FileTreeItem] = [:]
        private var packageKey: [String] = []
        private var packageHeader: FileTreeItem?
        private var packageFilesCache: [String: [FileNode]] = [:]
        private var packageLoadsInFlight: Set<String> = []
        private var packageCacheGeneration = 0
        var expanded: Set<String> = []
        var isLoadingTree = false
        var packageExpanded: Set<String> = ["__package_dependencies__"]
        var lastActivePath: String?
        var lastRevealToken: UUID?
        var suppressSelection = false
        var suppressExpansionPersistence = false
        var lastSelectionOpenedPath: String?
        var navigator: NavigatorActions?
        var filterText = ""
        var renamingPath: String?
        var lastRenameToken: UUID?
        var pendingRename: URL?
        var pendingSelectionURL: URL?
        var selectedItem: FileTreeItem?

        init(_ parent: FileTreeOutlineView) {
            self.parent = parent
            super.init()
        }

        func setLoadingTree(_ loading: Bool) {
            isLoadingTree = loading
            parent.onLoadingChange(loading)
            if let outline {
                let alpha: CGFloat = loading ? 0.5 : 1
                for row in 0..<outline.numberOfRows {
                    outline.view(atColumn: 0, row: row, makeIfNecessary: false)?.alphaValue = alpha
                }
            }
        }

        func notifyEmptyState() {
            let state: FileTreeEmptyState
            if isLoadingTree {
                state = .none
            } else if let rootItem = roots.first(where: { $0.isRoot }), !children(of: rootItem).isEmpty {
                state = .none
            } else if roots.contains(where: { $0.isRoot }) {
                state = filterText.isEmpty ? .noFiles : .noMatches
            } else {
                state = .none
            }
            let callback = parent.onEmptyStateChange
            Task { @MainActor in
                callback(state)
            }
        }

        func treeItem(for node: FileNode) -> FileTreeItem {
            if let item = items[node.relativePath] { return item }
            let item = FileTreeItem(node: node, size: size)
            register(item)
            return item
        }

        private func register(_ item: FileTreeItem) {
            items[item.path] = item
            for child in item.children {
                register(child)
            }
        }

        private func item(at path: String) -> FileTreeItem? {
            items[path]
        }

        private func restoredItem(for path: String) -> FileTreeItem? {
            if let item = item(at: path) { return item }
            let candidates = items.keys.filter { path.hasSuffix("/" + $0) }
            guard let key = candidates.max(by: { $0.count < $1.count }) else { return nil }
            return item(at: key)
        }

        private func children(of item: Any?) -> [FileTreeItem] {
            let list: [FileTreeItem]
            if let item {
                list = (item as? FileTreeItem)?.children ?? []
            } else {
                list = roots
            }
            guard !filterText.isEmpty else { return list }
            return list.filter(matches)
        }

        private func matches(_ item: FileTreeItem) -> Bool {
            if item.title.localizedCaseInsensitiveContains(filterText) { return true }
            return item.children.contains(where: matches)
        }

        private func isFiltering(_ item: Any) -> Bool {
            !filterText.isEmpty && (item as? FileTreeItem)?.isExpandable == true
        }

        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            children(of: item).count
        }

        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            children(of: item)[index]
        }

        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
            ((item as? FileTreeItem)?.isExpandable == true) && (!filterText.isEmpty ? !children(of: item).isEmpty : true)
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
            guard let item = item as? FileTreeItem else { return nil }
            if item.isHeader {
                let header = outlineView.makeView(withIdentifier: FileTreeHeaderCellView.identifier, owner: self) as? FileTreeHeaderCellView ?? {
                    let cell = FileTreeHeaderCellView(frame: NSRect(x: 0, y: 0, width: outlineView.bounds.width, height: 28))
                    cell.identifier = FileTreeHeaderCellView.identifier
                    return cell
                }()
                header.configure(with: item)
                header.alphaValue = isLoadingTree ? 0.5 : 1
                return header
            }
            guard let tableColumn else { return nil }
            let cell = outlineView.makeView(withIdentifier: FileTreeCellView.identifier, owner: self) as? FileTreeCellView ?? {
                let cell = FileTreeCellView(frame: NSRect(x: 0, y: 0, width: tableColumn.width, height: size.rowHeight))
                cell.identifier = FileTreeCellView.identifier
                return cell
            }()
            cell.onCommitName = { [weak self] item, name in
                self?.commitRename(item: item, name: name)
            }
            cell.configure(with: item, size: size, editing: renamingPath == item.path)
            cell.alphaValue = isLoadingTree ? 0.5 : 1
            return cell
        }

        func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool {
            (item as? FileTreeItem)?.isHeader == true
        }

        func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
            (item as? FileTreeItem)?.isHeader == true ? size.rowHeight + 6 : size.rowHeight
        }

        func outlineView(_ outlineView: NSOutlineView, shouldEdit tableColumn: NSTableColumn?, item: Any) -> Bool {
            (item as? FileTreeItem)?.path == renamingPath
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
            guard !suppressExpansionPersistence else { return }
            guard let item = notification.userInfo?["NSObject"] as? FileTreeItem else { return }
            if item.isPackageItem {
                packageExpanded.insert(item.path)
                return
            }
            expanded.insert(item.path)
            persistExpansion()
        }

        func outlineViewItemDidCollapse(_ notification: Notification) {
            guard !suppressExpansionPersistence else { return }
            guard let item = notification.userInfo?["NSObject"] as? FileTreeItem else { return }
            if item.isPackageItem {
                packageExpanded.remove(item.path)
                return
            }
            expanded.remove(item.path)
            persistExpansion()
        }

        func packageMenu() -> NSMenu {
            let menu = NSMenu(title: "Package Dependencies")
            menu.autoenablesItems = false
            let actions: [(String, Selector)] = [
                ("Add Package Dependencies…", #selector(addPackageDependency)),
                ("Reset Package Caches", #selector(resetPackageCaches)),
                ("Resolve Package Versions", #selector(resolvePackageVersions)),
                ("Update to Latest Package Versions", #selector(updatePackageVersions)),
            ]
            for (index, action) in actions.enumerated() {
                let item = NSMenuItem(title: action.0, action: action.1, keyEquivalent: "")
                item.target = self
                item.isEnabled = !parent.isPackageActionRunning
                menu.addItem(item)
                if index == 0 { menu.addItem(.separator()) }
            }
            return menu
        }

        @objc private func addPackageDependency() {
            parent.onAddPackage()
        }

        @objc private func resetPackageCaches() {
            parent.onResetPackageCaches()
        }

        @objc private func resolvePackageVersions() {
            parent.onResolvePackages()
        }

        @objc private func updatePackageVersions() {
            parent.onUpdatePackages()
        }

        @objc func rowClicked(_ outlineView: NSOutlineView) {
            let row = outlineView.clickedRow >= 0 ? outlineView.clickedRow : outlineView.selectedRow
            guard row >= 0, let item = outlineView.item(atRow: row) as? FileTreeItem else { return }
            updateSelection(item)
            let path = item.path
            defer { lastSelectionOpenedPath = nil }
            if item.isExpandable {
                if outlineView.isItemExpanded(item) {
                    outlineView.collapseItem(item)
                } else {
                    outlineView.expandItem(item)
                }
            } else if let url = item.url, lastSelectionOpenedPath != path {
                parent.onOpen(url)
            }
        }

        func outlineViewSelectionDidChange(_ notification: Notification) {
            guard let outline, !suppressSelection else { return }
            let row = outline.selectedRow
            guard row >= 0, let item = outline.item(atRow: row) as? FileTreeItem else {
                updateSelection(nil)
                return
            }
            updateSelection(item)
            guard let node = item.node, !node.isDirectory else { return }
            lastSelectionOpenedPath = item.path
            parent.onOpen(node.url)
            scrollTo(row: row)
        }


        func setNavigator(_ value: NavigatorActions) {
            navigator = value
            value.applyRename = { [weak self] request in
                self?.applyRenameRequest(request)
            }
            (outline as? FileTreeOutline)?.focusHandler = { [weak value] focused in
                value?.isFocused = focused
            }
        }

        func setFilter(_ text: String) {
            let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard normalized != filterText else { return }
            filterText = normalized
            guard let outline else { return }
            if normalized.isEmpty {
                suppressExpansionPersistence = true
                outline.collapseItem(nil, collapseChildren: true)
                outline.reloadData()
                suppressExpansionPersistence = false
                restoreExpansion()
            } else {
                outline.reloadData()
                suppressExpansionPersistence = true
                outline.expandItem(nil, expandChildren: true)
                suppressExpansionPersistence = false
            }
            if let selectedItem, let row = row(for: selectedItem) {
                outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            } else {
                outline.deselectAll(nil)
                updateSelection(nil)
            }
            notifyEmptyState()
        }

        func applyRenameRequest(_ request: NavigatorRenameRequest?) {
            guard let request, request.token != lastRenameToken else { return }
            lastRenameToken = request.token
            pendingRename = request.url
            runPendingRename()
            navigator?.renameAppliedToken = request.token
        }

        private func expandAncestors(of url: URL) {
            guard let outline else { return }
            let relative = FileTree.relativePath(from: root, to: url)
            guard !relative.isEmpty else { return }
            var ancestors: [FileTreeItem] = []
            if let rootItem = roots.first(where: { $0.isRoot }) {
                ancestors.append(rootItem)
            }
            let components = relative.split(separator: "/").map(String.init)
            if let first = components.first, FileTree.isRootDotEntry(first), let dotfilesItem = item(at: "__dotfiles__") {
                ancestors.append(dotfilesItem)
            }
            var prefix: [String] = []
            for component in components.dropLast() {
                prefix.append(String(component))
                if let ancestor = item(at: prefix.joined(separator: "/")) {
                    ancestors.append(ancestor)
                }
            }
            withoutAnimation {
                for ancestor in ancestors {
                    outline.expandItem(ancestor)
                    if ancestor.node?.isDirectory == true || ancestor.isDotfiles {
                        expanded.insert(ancestor.path)
                    }
                }
            }
            persistExpansion()
        }

        private func runPendingRename() {
            guard let url = pendingRename else {
                runPendingSelection()
                return
            }
            guard let outline, let tree = outline as? FileTreeOutline else { return }
            var row = tree.rowIndex(forURL: url)
            if row < 0 {
                expandAncestors(of: url)
                row = tree.rowIndex(forURL: url)
            }
            guard row >= 0, let item = outline.item(atRow: row) as? FileTreeItem else { return }
            pendingRename = nil
            navigator?.renameRow = row
            suppressSelection = true
            outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            suppressSelection = false
            updateSelection(item)
            beginRename(item, row: row)
        }

        private func beginRename(_ item: FileTreeItem, row: Int) {
            guard let outline, !item.isHeader, item.isProjectContent, item.dependency == nil else { return }
            renamingPath = item.path
            outline.reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: IndexSet(integer: 0))
            if let cell = outline.view(atColumn: 0, row: row, makeIfNecessary: true) as? FileTreeCellView {
                cell.configure(with: item, size: size, editing: true)
                cell.beginEditing()
            }
        }

        private func commitRename(item: FileTreeItem, name: String) {
            guard renamingPath == item.path else { return }
            renamingPath = nil
            navigator?.renameRow = -1
            guard let url = item.url, let navigator else {
                reloadTree()
                return
            }
            if navigator.rename(url: url, to: name) == nil {
                NSSound.beep()
                reloadTree()
            }
        }

        private func reloadTree() {
            guard let outline else { return }
            outline.reloadData()
            restoreExpansion()
        }

        private func updateSelection(_ item: FileTreeItem?) {
            selectedItem = item
            if let item, item.isRoot || item.isDotfiles {
                navigator?.selectedURL = root
                navigator?.selectedIsDirectory = true
            } else {
                navigator?.selectedURL = item?.url
                navigator?.selectedIsDirectory = item?.isDirectoryLike == true || item?.dependency != nil
            }
        }

        private func row(for item: FileTreeItem) -> Int? {
            guard let outline else { return nil }
            let row = outline.row(forItem: item)
            return row >= 0 ? row : nil
        }

        func selectForContext(row: Int, item: FileTreeItem) {
            guard let outline else { return }
            suppressSelection = true
            outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            suppressSelection = false
            updateSelection(item)
            outline.scrollRowToVisible(row)
            outline.window?.makeFirstResponder(outline)
        }

        func selectContextRow(_ row: Int) {
            guard let outline, let item = outline.item(atRow: row) as? FileTreeItem, !item.isHeader else { return }
            selectForContext(row: row, item: item)
        }

        func rowMenu(row: Int) -> NSMenu? {
            guard let outline, let item = outline.item(atRow: row) as? FileTreeItem else { return nil }
            selectForContext(row: row, item: item)
            let menu = NSMenu(title: item.title)
            menu.autoenablesItems = false
            let isFile = item.node.map { !$0.isDirectory } == true
            let canCreate = !item.isPackageContent && item.dependency == nil && !item.isHeader && (item.isRoot || item.node != nil)
            let canEdit = item.isProjectContent

            if isFile {
                addMenuItem(menu, title: "Open", action: #selector(menuOpen(_:)), item: item)
                addMenuItem(menu, title: "Open in New Tab", action: #selector(menuOpenInNewTab(_:)), item: item)
                addMenuItem(menu, title: "Open with External Editor", action: #selector(menuOpenWithExternalEditor(_:)), item: item)
                menu.addItem(.separator())
            }
            if canCreate {
                addMenuItem(menu, title: "New File", action: #selector(menuNewFile(_:)), item: item)
                addMenuItem(menu, title: "New Folder", action: #selector(menuNewFolder(_:)), item: item)
                menu.addItem(.separator())
            }
            if canEdit {
                addMenuItem(menu, title: "Rename", action: #selector(menuRename(_:)), item: item)
                addMenuItem(menu, title: "Duplicate", action: #selector(menuDuplicate(_:)), item: item, key: "d", modifiers: [.command])
                addMenuItem(menu, title: "Move to Trash", action: #selector(menuMoveToTrash(_:)), item: item, key: "\u{8}", modifiers: [.command])
                menu.addItem(.separator())
            }
            addMenuItem(menu, title: "Reveal in Finder", action: #selector(menuReveal(_:)), item: item, key: "r", modifiers: [.command, .shift])
            addMenuItem(menu, title: "Show in Finder", action: #selector(menuShowInFinder(_:)), item: item)
            menu.addItem(.separator())
            addMenuItem(menu, title: "Copy Path", action: #selector(menuCopyPath(_:)), item: item, key: "c", modifiers: [.command, .option])
            addMenuItem(menu, title: "Copy Name", action: #selector(menuCopyName(_:)), item: item)
            menu.addItem(.separator())
            addMenuItem(menu, title: "Refresh Files", action: #selector(menuRefresh(_:)), item: item)
            return menu
        }

        func emptyMenu() -> NSMenu? {
            guard let rootItem = roots.first(where: { $0.isRoot }) else { return nil }
            let menu = NSMenu(title: rootItem.title)
            menu.autoenablesItems = false
            addMenuItem(menu, title: "New File", action: #selector(menuNewFile(_:)), item: rootItem)
            addMenuItem(menu, title: "New Folder", action: #selector(menuNewFolder(_:)), item: rootItem)
            menu.addItem(.separator())
            addMenuItem(menu, title: "Refresh Files", action: #selector(menuRefresh(_:)), item: rootItem)
            return menu
        }

        private func addMenuItem(
            _ menu: NSMenu,
            title: String,
            action: Selector,
            item: FileTreeItem,
            key: String = "",
            modifiers: NSEvent.ModifierFlags = []
        ) {
            let menuItem = NSMenuItem(title: title, action: action, keyEquivalent: key)
            menuItem.keyEquivalentModifierMask = modifiers
            menuItem.target = self
            menuItem.representedObject = item
            menu.addItem(menuItem)
        }

        func handleKey(_ event: NSEvent) -> Bool {
            guard let navigator, let outline, let item = selectedItem else { return false }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if flags.isEmpty, event.keyCode == 36 {
                guard let row = row(for: item) else { return false }
                beginRename(item, row: row)
                return true
            }
            if flags == .command, event.keyCode == 51 {
                navigator.moveToTrash()
                return true
            }
            if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "d" {
                if let destination = navigator.duplicate() {
                    pendingSelectionURL = destination
                }
                return true
            }
            if flags == [.command, .shift], event.charactersIgnoringModifiers?.lowercased() == "r" {
                navigator.revealInFinder()
                return true
            }
            if flags == [.command, .option], event.charactersIgnoringModifiers?.lowercased() == "c" {
                navigator.copyPath()
                return true
            }
            _ = outline
            return false
        }

        @objc private func menuOpen(_ sender: NSMenuItem) {
            guard let item = sender.representedObject as? FileTreeItem else { return }
            updateSelection(item)
            navigator?.open()
        }

        @objc private func menuOpenInNewTab(_ sender: NSMenuItem) {
            guard let item = sender.representedObject as? FileTreeItem else { return }
            updateSelection(item)
            navigator?.openInNewTab()
        }

        @objc private func menuNewFile(_ sender: NSMenuItem) {
            guard let item = sender.representedObject as? FileTreeItem else { return }
            updateSelection(item)
            navigator?.newFile()
        }

        @objc private func menuNewFolder(_ sender: NSMenuItem) {
            guard let item = sender.representedObject as? FileTreeItem else { return }
            updateSelection(item)
            navigator?.newFolder()
        }

        @objc private func menuRename(_ sender: NSMenuItem) {
            guard let item = sender.representedObject as? FileTreeItem, let row = row(for: item) else { return }
            beginRename(item, row: row)
        }

        @objc private func menuOpenWithExternalEditor(_ sender: NSMenuItem) {
            guard let item = sender.representedObject as? FileTreeItem else { return }
            updateSelection(item)
            navigator?.openWithExternalEditor()
        }

        @objc private func menuDuplicate(_ sender: NSMenuItem) {
            guard let item = sender.representedObject as? FileTreeItem else { return }
            updateSelection(item)
            if let destination = navigator?.duplicate() {
                pendingSelectionURL = destination
            }
        }

        private func runPendingSelection() {
            guard let url = pendingSelectionURL, let outline, let tree = outline as? FileTreeOutline else { return }
            var row = tree.rowIndex(forURL: url)
            if row < 0 {
                expandAncestors(of: url)
                row = tree.rowIndex(forURL: url)
            }
            guard row >= 0, let item = outline.item(atRow: row) as? FileTreeItem else { return }
            pendingSelectionURL = nil
            suppressSelection = true
            outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            suppressSelection = false
            updateSelection(item)
            scrollTo(row: row)
        }

        @objc private func menuMoveToTrash(_ sender: NSMenuItem) {
            guard let item = sender.representedObject as? FileTreeItem else { return }
            updateSelection(item)
            navigator?.moveToTrash()
        }

        @objc private func menuReveal(_ sender: NSMenuItem) {
            guard let item = sender.representedObject as? FileTreeItem else { return }
            updateSelection(item)
            navigator?.revealInFinder()
        }

        @objc private func menuShowInFinder(_ sender: NSMenuItem) {
            guard let item = sender.representedObject as? FileTreeItem else { return }
            updateSelection(item)
            navigator?.showInFinder()
        }

        @objc private func menuCopyPath(_ sender: NSMenuItem) {
            guard let item = sender.representedObject as? FileTreeItem else { return }
            updateSelection(item)
            navigator?.copyPath()
        }

        @objc private func menuCopyName(_ sender: NSMenuItem) {
            guard let item = sender.representedObject as? FileTreeItem else { return }
            updateSelection(item)
            navigator?.copyName()
        }

        @objc private func menuRefresh(_ sender: NSMenuItem) {
            navigator?.controller?.refreshFileTree()
        }

        func loadFull(force: Bool = false) {
            let token = loadToken + 1
            loadToken = token
            visibleRefreshTask?.cancel()
            visibleRefreshTask = nil
            pendingVisibleRefresh = false
            fullLoadInFlight = true
            let rootPath = root.standardizedFileURL.path
            let localPackages = self.localPackages
            let hiddenPaths = self.hiddenPaths
            expanded = FileTreeExpansion.load(for: root)
            if nodes.isEmpty {
                Task { @MainActor [weak self] in
                    guard let self, self.loadToken == token else { return }
                    self.setLoadingTree(true)
                    self.outline?.isEnabled = false
                    self.apply(nodes: FileTree.topLevel(root: root, localPackages: localPackages, hiddenPaths: hiddenPaths))
                    self.outline?.reloadData()
                    self.restoreExpansion()
                }
            }
            Task.detached(priority: .userInitiated) {
                let root = URL(fileURLWithPath: rootPath)
                let nodes: [FileNode]
                if !force, let cache = FileTreeCacheStore.load(root: root),
                   FileTreeCacheStore.stalePaths(in: cache, root: root).isEmpty {
                    nodes = cache.nodes
                } else {
                    nodes = FileTree.build(root: root, localPackages: localPackages, hiddenPaths: hiddenPaths)
                    let cache = FileTreeCache(
                        root: root.standardizedFileURL.path,
                        signatures: FileTreeCacheStore.signatures(in: nodes, root: root),
                        nodes: nodes,
                        schemaVersion: FileTreeCacheStore.currentSchemaVersion
                    )
                    FileTreeCacheStore.save(cache, root: root)
                }
                await MainActor.run { [weak self] in
                    guard let self, self.loadToken == token else { return }
                    self.setLoadingTree(false)
                    self.apply(nodes: nodes)
                    self.outline?.isEnabled = true
                    self.outline?.reloadData()
                    self.restoreExpansion()
                    self.runPendingRename()
                    self.fullLoadInFlight = false
                    if self.pendingVisibleRefresh {
                        self.pendingVisibleRefresh = false
                        self.performRefreshVisible()
                    }
                }
            }
        }

        func refreshVisible() {
            if fullLoadInFlight {
                pendingVisibleRefresh = true
                return
            }
            visibleRefreshTask?.cancel()
            visibleRefreshTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(80))
                guard let self, !Task.isCancelled else { return }
                self.performRefreshVisible()
            }
        }

        private func performRefreshVisible() {
            visibleRefreshTask = nil
            guard let outline else { return }
            var paths: Set<String> = [""]
            for path in expanded {
                guard let item = restoredItem(for: path), item.node?.isDirectory == true,
                      outline.isItemExpanded(item) else { continue }
                paths.insert(item.path)
            }
            let token = loadToken + 1
            loadToken = token
            let rootPath = root.standardizedFileURL.path
            let localPackages = self.localPackages
            let hiddenPaths = self.hiddenPaths
            Task.detached(priority: .userInitiated) {
                let root = URL(fileURLWithPath: rootPath)
                var updates: [String: [FileNode]] = [:]
                for path in paths {
                    let directory = path.isEmpty ? root : root.appendingPathComponent(path)
                    updates[path] = FileTree.refreshChildren(
                        of: directory,
                        root: root,
                        prefix: path,
                        localPackages: localPackages,
                        hiddenPaths: hiddenPaths
                    )
                }
                await MainActor.run { [weak self] in
                    guard let self, self.loadToken == token else { return }
                    var changed = false
                    for (path, children) in updates.sorted(by: { $0.key.count < $1.key.count }) {
                        if path.isEmpty {
                            if children != self.nodes {
                                changed = true
                                self.apply(nodes: children)
                            }
                        } else if let item = self.item(at: path),
                                  item.children.compactMap(\.node) != children {
                            changed = true
                            self.nodes = FileTree.replacingChildren(in: self.nodes, at: path, with: children)
                            item.children = children.map { self.treeItem(for: $0) }
                        }
                    }
                    if changed {
                        outline.reloadData()
                        self.restoreExpansion()
                    }
                    self.setLoadingTree(false)
                    self.loadToken += 1
                    self.notifyEmptyState()
                    self.runPendingRename()
                }
            }
        }

        func applyProjectIcon() {
            guard let outline, let rootItem = roots.first(where: { $0.isRoot }) else { return }
            rootItem.iconImage = FileTreeItem.projectIconImage(projectIcon, size: size)
            let row = outline.row(forItem: rootItem)
            guard row >= 0 else { return }
            outline.reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: IndexSet(integer: 0))
        }

        func clearPackageCache() {
            packageFilesCache.removeAll()
            packageLoadsInFlight.removeAll()
            packageCacheGeneration += 1
        }

        private func packageCacheKey(for dependency: PackageDependency) -> String? {
            guard let url = dependency.checkoutURL else { return nil }
            return "\(dependency.id)|\(url.standardizedFileURL.path)"
        }

        private func loadPackageContentsIfNeeded(for dependency: PackageDependency) {
            guard !dependency.isLoading,
                  let checkoutURL = dependency.checkoutURL,
                  let cacheKey = packageCacheKey(for: dependency),
                  packageFilesCache[cacheKey] == nil,
                  !packageLoadsInFlight.contains(cacheKey) else { return }
            packageLoadsInFlight.insert(cacheKey)
            let generation = packageCacheGeneration
            let dependencyID = dependency.id
            let checkoutPath = checkoutURL.standardizedFileURL.path
            Task.detached(priority: .utility) {
                let files = FileTree.buildPackageContents(
                    root: URL(fileURLWithPath: checkoutPath),
                    prefix: dependencyID
                )
                await MainActor.run { [weak self] in
                    guard let self, self.packageCacheGeneration == generation else { return }
                    self.packageLoadsInFlight.remove(cacheKey)
                    self.packageFilesCache[cacheKey] = files
                    guard let packageItem = self.packageHeader?.children.first(where: { $0.dependency?.id == dependencyID }),
                          let currentDependency = packageItem.dependency,
                          !currentDependency.isLoading,
                          currentDependency.checkoutURL?.standardizedFileURL.path == checkoutPath else { return }
                    let children = files.map { self.treeItem(for: $0) }
                    packageItem.children = children
                    for child in children {
                        self.markPackageContent(child)
                    }
                    if let outline = self.outline, outline.row(forItem: packageItem) >= 0 {
                        outline.reloadItem(packageItem, reloadChildren: true)
                        self.restorePackageExpansion()
                    }
                }
            }
        }

        private func buildPackageHeader(reusingExisting: Bool) -> (header: FileTreeItem?, changed: Bool) {
            guard !dependencies.isEmpty else {
                let changed = packageHeader != nil
                packageHeader = nil
                return (nil, changed)
            }
            let existingByID: [String: FileTreeItem] = reusingExisting
                ? Dictionary(uniqueKeysWithValues: (packageHeader?.children ?? []).compactMap { item in
                    item.dependency.map { ($0.id, item) }
                })
                : [:]
            var didChange = packageHeader == nil
                || (packageHeader?.children.count != dependencies.count)
            var pendingLoads: [PackageDependency] = []
            let packageItems = dependencies.map { dependency -> FileTreeItem in
                if let existing = existingByID[dependency.id], existing.dependency == dependency {
                    items[existing.path] = existing
                    for child in existing.children {
                        register(child)
                    }
                    return existing
                }
                didChange = true
                let children: [FileTreeItem]
                if dependency.isLoading {
                    children = []
                } else if let cacheKey = packageCacheKey(for: dependency),
                          let cached = packageFilesCache[cacheKey] {
                    children = cached.map { treeItem(for: $0) }
                } else {
                    children = []
                    pendingLoads.append(dependency)
                }
                let item = FileTreeItem(dependency: dependency, children: children, size: size)
                for child in item.children {
                    markPackageContent(child)
                }
                items[item.path] = item
                return item
            }
            if !didChange, let existingHeader = packageHeader,
               zip(existingHeader.children, packageItems).contains(where: { $0 !== $1 }) {
                didChange = true
            }
            let header: FileTreeItem
            if let existingHeader = packageHeader, reusingExisting {
                existingHeader.children = packageItems
                header = existingHeader
            } else {
                header = FileTreeItem(headerWith: packageItems, size: size)
                packageHeader = header
            }
            items[header.path] = header
            for dependency in pendingLoads {
                loadPackageContentsIfNeeded(for: dependency)
            }
            return (header, didChange)
        }

        private func restorePackageExpansion() {
            guard let outline else { return }
            let packagePaths = packageExpanded.sorted { $0.count < $1.count }
            withoutAnimation {
                for path in packagePaths {
                    guard let item = restoredItem(for: path), item.isExpandable else { continue }
                    outline.expandItem(item)
                }
            }
        }

        func updatePackages() {
            let hadHeader = packageHeader != nil
            let key = dependencies.map {
                "\($0.identity)|\($0.version)|\($0.checkoutURL?.path ?? "")|\($0.isLoading)|\($0.failure ?? "")"
            } + ["h\(size.rowHeight)"]
            guard key != packageKey else { return }
            packageKey = key
            let (header, changed) = buildPackageHeader(reusingExisting: true)
            guard changed else { return }
            roots.removeAll { $0.isHeader }
            if let header {
                roots.append(header)
            }
            guard let outline else { return }
            if let header, hadHeader, outline.row(forItem: header) >= 0 {
                outline.reloadItem(header, reloadChildren: true)
                restorePackageExpansion()
            } else {
                outline.reloadData()
                restoreExpansion()
            }
        }

        private func apply(nodes: [FileNode]) {
            self.nodes = nodes
            items = [:]
            var fileRoots = nodes.filter { !ProjectFileFilter.isHidden($0.name) }.map { treeItem(for: $0) }
            let dotNodes = nodes.filter { ProjectFileFilter.isHidden($0.name) }
            if !dotNodes.isEmpty {
                let dotfilesItem = FileTreeItem(
                    dotfilesWith: dotNodes.map { treeItem(for: $0) },
                    url: root,
                    size: size
                )
                items[dotfilesItem.path] = dotfilesItem
                fileRoots.append(dotfilesItem)
            }
            let rootItem = FileTreeItem(
                rootWith: fileRoots,
                url: root,
                title: parent.projectName,
                size: size,
                icon: projectIcon
            )
            items[rootItem.path] = rootItem
            roots = [rootItem]
            let key = dependencies.map {
                "\($0.identity)|\($0.version)|\($0.checkoutURL?.path ?? "")|\($0.isLoading)|\($0.failure ?? "")"
            } + ["h\(size.rowHeight)"]
            if key != packageKey {
                let reuse = packageKey.last == "h\(size.rowHeight)"
                packageKey = key
                _ = buildPackageHeader(reusingExisting: reuse)
            } else if let header = packageHeader {
                register(header)
            }
            if let packageHeader {
                roots.append(packageHeader)
            }
            notifyEmptyState()
        }

        private func markPackageContent(_ item: FileTreeItem) {
            item.isPackageContent = true
            for child in item.children {
                markPackageContent(child)
            }
        }

        func rebuildItems() {
            guard let outline else { return }
            apply(nodes: nodes)
            outline.reloadData()
            restoreExpansion()
            runPendingRename()
        }

        private func persistExpansion() {
            FileTreeExpansion.save(expanded, for: root)
        }

        func restoreExpansion() {
            guard let outline else { return }
            if let rootItem = roots.first(where: { $0.isRoot }) {
                outline.expandItem(rootItem)
            }
            let paths = expanded.sorted { lhs, rhs in
                let lhsDepth = lhs.split(separator: "/").count
                let rhsDepth = rhs.split(separator: "/").count
                if lhsDepth != rhsDepth { return lhsDepth < rhsDepth }
                if lhs == "__dotfiles__" { return true }
                if rhs == "__dotfiles__" { return false }
                return lhs < rhs
            }
            let packagePaths = packageExpanded.sorted { $0.count < $1.count }
            withoutAnimation {
                for path in paths + packagePaths {
                    guard let item = restoredItem(for: path), item.isExpandable else { continue }
                    outline.expandItem(item)
                }
            }
        }

        func select(path: String) {
            guard let outline, let item = item(at: path) else { return }
            var row = outline.row(forItem: item)
            if row < 0, let first = path.split(separator: "/").first.map(String.init), FileTree.isRootDotEntry(first) {
                expandAncestors(of: root.appendingPathComponent(path))
                row = outline.row(forItem: item)
            }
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
            var ancestors: [FileTreeItem] = roots.first(where: { $0.isRoot }).map { [$0] } ?? []
            if let first = components.first, FileTree.isRootDotEntry(first), let dotfilesItem = item(at: "__dotfiles__") {
                ancestors.append(dotfilesItem)
            }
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
                    context.allowsImplicitAnimation = true
                    for ancestor in ancestors { outline.expandItem(ancestor) }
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
                context.allowsImplicitAnimation = true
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
