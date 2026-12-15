import AppKit
import LanguageServerProtocol
import Observation
import SwiftUI

enum JumpBarComponentKind: String, Equatable {
    case root
    case folder
    case file
    case symbol
}

struct JumpBarComponent: Identifiable, Equatable {
    let id: String
    let kind: JumpBarComponentKind
    let name: String
    let url: URL?
    let symbol: DocumentSymbol?

    var accessibilityName: String {
        switch kind {
        case .root:
            return "Project \(name)"
        case .folder:
            return "Folder \(name)"
        case .file:
            return "File \(name)"
        case .symbol:
            return "\(JumpBarSymbolStyle.kindNoun(kind: symbol?.kind, name: name)) \(name)"
        }
    }
}

struct JumpBarMenuEntry {
    let title: String
    let url: URL?
    let isDirectory: Bool
    let symbolItem: SymbolOutline.Item?
}

enum JumpBarSymbolStyle {
    static func badge(kind: SymbolKind?, name: String) -> (letter: String, color: NSColor) {
        if name.hasPrefix("extension ") {
            return ("Ex", .systemOrange)
        }
        switch kind {
        case .class:
            return ("C", .systemPurple)
        case .struct:
            return ("S", .systemPurple)
        case .enum, .enumMember:
            return ("E", .systemPink)
        case .interface:
            return ("P", .systemIndigo)
        case .method, .function, .constructor:
            return ("M", .systemBlue)
        case .property, .field, .variable, .constant:
            return ("V", .systemTeal)
        default:
            return ("#", .systemGray)
        }
    }

    static func kindNoun(kind: SymbolKind?, name: String) -> String {
        if name.hasPrefix("extension ") {
            return "Extension"
        }
        switch kind {
        case .class: return "Class"
        case .struct: return "Struct"
        case .enum: return "Enum"
        case .enumMember: return "Enum Case"
        case .interface: return "Protocol"
        case .method, .constructor: return "Method"
        case .function: return "Function"
        case .property, .field: return "Property"
        case .variable: return "Variable"
        case .constant: return "Constant"
        case .namespace: return "Namespace"
        case .module: return "Module"
        case .package: return "Package"
        case .typeParameter: return "Type Parameter"
        case .key: return "Key"
        case .file: return "File"
        default: return "Symbol"
        }
    }

    static func badgeImage(letter: String, color: NSColor) -> NSImage? {
        let symbolName: String
        switch letter {
        case "C": symbolName = "c.square.fill"
        case "S": symbolName = "s.square.fill"
        case "E": symbolName = "e.square.fill"
        case "P": symbolName = "p.square.fill"
        case "M": symbolName = "m.square.fill"
        case "F": symbolName = "f.square.fill"
        case "V": symbolName = "v.square.fill"
        case "Ex": symbolName = "x.square.fill"
        case "N": symbolName = "n.square.fill"
        case "T": symbolName = "t.square.fill"
        case "K": symbolName = "k.square.fill"
        default: symbolName = "questionmark.square.fill"
        }
        guard let base = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) else { return nil }
        return base.withSymbolConfiguration(
            NSImage.SymbolConfiguration(paletteColors: [color])
        ) ?? base
    }
}

struct JumpBarSymbolBadge: View {
    let letter: String
    let color: SwiftUI.Color

    init(kind: SymbolKind?, name: String) {
        let resolved = JumpBarSymbolStyle.badge(kind: kind, name: name)
        letter = resolved.letter
        color = SwiftUI.Color(nsColor: resolved.color)
    }

    var body: some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(color)
            .frame(width: 16, height: 16)
            .overlay {
                Text(letter)
                    .font(.system(size: letter.count > 1 ? 8.5 : 10, weight: .bold))
                    .foregroundStyle(.white)
            }
            .accessibilityHidden(true)
    }
}

enum JumpBarLayout {
    static let iconWidth: CGFloat = 16
    static let gapWidth: CGFloat = 4
    static let paddingWidth: CGFloat = 12
    static let separatorWidth: CGFloat = 17
    static let minimumWidth: CGFloat = paddingWidth + iconWidth

    static func widths(textWidths: [CGFloat], kinds: [JumpBarComponentKind], containerWidth: CGFloat) -> [CGFloat] {
        guard !textWidths.isEmpty else { return [] }
        var widths = textWidths.map { paddingWidth + iconWidth + gapWidth + $0 }
        let separators = CGFloat(max(0, textWidths.count - 1)) * separatorWidth
        let budget = max(0, containerWidth - 20 - separators)
        var excess = widths.reduce(0, +) - budget
        guard excess > 0 else { return widths }
        func shrink(_ indices: [Int]) {
            guard excess > 0 else { return }
            let reducible = indices.map { max(0, widths[$0] - minimumWidth) }.reduce(0, +)
            guard reducible > 0 else { return }
            let cut = min(excess, reducible)
            for index in indices {
                widths[index] -= max(0, widths[index] - minimumWidth) * cut / reducible
            }
            excess -= cut
        }
        shrink(kinds.indices.filter { kinds[$0] == .root || kinds[$0] == .folder })
        shrink(kinds.indices.filter { kinds[$0] == .file })
        shrink(kinds.indices.filter { kinds[$0] == .symbol })
        return widths
    }
}

private final class JumpBarWeakView {
    weak var view: NSView?
    init(_ view: NSView) {
        self.view = view
    }
}

@MainActor
@Observable
final class JumpBarModel {
    private(set) var pathComponents: [JumpBarComponent] = []
    private(set) var symbols: [DocumentSymbol] = []
    private(set) var flatItems: [SymbolOutline.Item] = []
    private(set) var caret: Position?
    private(set) var currentSymbol: DocumentSymbol?
    private(set) var loaded = false

    @ObservationIgnored private var documentURL: URL?
    @ObservationIgnored private(set) var currentText = ""
    @ObservationIgnored private var fetchedText: String?
    @ObservationIgnored private var fetchTask: Task<Void, Never>?
    @ObservationIgnored private var debounceTask: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var service: LanguageServerService?
    @ObservationIgnored private var startsCache: [Int] = []
    @ObservationIgnored private var startsText: String?
    @ObservationIgnored private var rootURL: URL?
    @ObservationIgnored private(set) var containerURL: URL?
    @ObservationIgnored private(set) var isPackage = false
    @ObservationIgnored private var barViewBox: JumpBarWeakView?
    @ObservationIgnored private var localFrames: [String: CGRect] = [:]

    var barView: NSView? { barViewBox?.view }

    var components: [JumpBarComponent] {
        var result = pathComponents
        if let currentSymbol {
            result.append(
                JumpBarComponent(
                    id: "symbol",
                    kind: .symbol,
                    name: currentSymbol.name,
                    url: nil,
                    symbol: currentSymbol
                )
            )
        }
        return result
    }

    var currentFlatItem: SymbolOutline.Item? {
        guard let currentSymbol else { return nil }
        return flatItems.first {
            $0.name == currentSymbol.name && $0.selectionRange == currentSymbol.selectionRange
        }
    }

    func configureWorkspace(rootURL: URL, projectName: String, containerURL: URL?, isPackage: Bool) {
        let root = rootURL.standardizedFileURL
        let changed = self.rootURL != root || self.containerURL != containerURL
        self.rootURL = root
        self.containerURL = containerURL
        self.isPackage = isPackage
        if changed, let documentURL {
            pathComponents = Self.makePathComponents(
                documentURL: documentURL,
                rootURL: root,
                projectName: projectName
            )
        }
    }

    func activate(document: OpenDocument, service: LanguageServerService) {
        self.service = service
        let url = document.url.standardizedFileURL
        let changedDocument = documentURL != url
        documentURL = url
        currentText = document.text
        startsCache = []
        startsText = nil
        if changedDocument {
            generation += 1
            fetchTask?.cancel()
            debounceTask?.cancel()
            symbols = []
            flatItems = []
            currentSymbol = nil
            caret = nil
            fetchedText = nil
            loaded = false
            if let rootURL {
                pathComponents = Self.makePathComponents(
                    documentURL: url,
                    rootURL: rootURL,
                    projectName: rootURL.lastPathComponent
                )
            }
        }
        if fetchedText != currentText {
            fetchNow()
        }
    }

    func reset() {
        generation += 1
        fetchTask?.cancel()
        debounceTask?.cancel()
        documentURL = nil
        currentText = ""
        fetchedText = nil
        symbols = []
        flatItems = []
        currentSymbol = nil
        caret = nil
        loaded = false
        pathComponents = []
        startsCache = []
        startsText = nil
    }

    func textDidChange(_ text: String) {
        guard documentURL != nil else { return }
        currentText = text
        startsCache = []
        startsText = nil
        recomputeCurrent()
        scheduleRefresh()
    }

    func caretMoved(offset: Int) {
        let position = PositionMap.position(of: max(0, offset), starts: lineStarts())
        guard position != caret else { return }
        caret = position
        recomputeCurrent()
    }

    func loadNow() async {
        guard loaded, fetchedText == currentText else {
            fetchNow()
            await fetchTask?.value
            return
        }
    }

    func registerBarView(_ view: NSView) {
        barViewBox = JumpBarWeakView(view)
    }

    func setLocalFrames(_ frames: [String: CGRect]) {
        localFrames = frames
    }

    func frameViewsReady() -> Bool {
        guard barView?.window != nil else { return false }
        return !components.isEmpty && components.allSatisfy { localFrames[$0.id] != nil }
    }

    func componentWindow(at index: Int) -> NSWindow? {
        guard components.indices.contains(index) else { return nil }
        return barView?.window
    }

    func globalFrame(at index: Int) -> CGRect? {
        guard components.indices.contains(index) else { return nil }
        return localFrames[components[index].id]
    }

    func barGlobalFrame() -> CGRect? {
        localFrames["__bar__"]
    }

    func localFrame(for id: String) -> CGRect? {
        localFrames[id]
    }

    func frameInfo(at index: Int) -> [String: Any]? {
        guard components.indices.contains(index) else { return nil }
        return frameInfo(for: components[index])
    }

    func snapshot() -> [String: Any] {
        var items: [[String: Any]] = []
        for (index, component) in components.enumerated() {
            var entry: [String: Any] = [
                "index": index,
                "id": component.id,
                "kind": component.kind.rawValue,
                "name": component.name,
                "accessibilityLabel": component.accessibilityName
            ]
            entry["path"] = component.url?.path ?? NSNull()
            if let symbol = component.symbol {
                entry["symbolKind"] = JumpBarSymbolStyle.kindNoun(kind: symbol.kind, name: symbol.name)
                entry["symbolLine"] = symbol.selectionRange.start.line + 1
                entry["symbolColumn"] = symbol.selectionRange.start.character + 1
            }
            entry["frame"] = frameInfo(for: component) ?? NSNull()
            items.append(entry)
        }
        let caretValue: Any
        if let caret {
            caretValue = [
                "line": caret.line + 1,
                "column": caret.character + 1,
                "offset": PositionMap.offset(of: caret, starts: lineStarts(), length: (currentText as NSString).length)
            ] as [String: Any]
        } else {
            caretValue = NSNull()
        }
        return [
            "document": documentURL?.path ?? NSNull(),
            "components": items,
            "caret": caretValue,
            "symbol": currentSymbol?.name ?? NSNull(),
            "symbols": flatItems.count,
            "loaded": loaded
        ]
    }

    func entries(for component: JumpBarComponent) -> [JumpBarMenuEntry] {
        switch component.kind {
        case .root, .folder:
            guard let url = component.url else { return [] }
            return Self.directoryEntries(of: url)
        case .file:
            guard let url = component.url else { return [] }
            return Self.directoryEntries(of: url.deletingLastPathComponent()).filter { !$0.isDirectory }
        case .symbol:
            return flatItems.map {
                JumpBarMenuEntry(title: $0.name, url: nil, isDirectory: false, symbolItem: $0)
            }
        }
    }

    func perform(_ entry: JumpBarMenuEntry, openFile: (URL) -> Void, chooseSymbol: (SymbolOutline.Item) -> Void) {
        if entry.isDirectory {
            return
        }
        if let url = entry.url {
            openFile(url)
        } else if let item = entry.symbolItem {
            chooseSymbol(item)
        }
    }

    func presentMenu(
        for component: JumpBarComponent,
        in window: NSWindow,
        openFile: @escaping (URL) -> Void,
        chooseSymbol: @escaping (SymbolOutline.Item) -> Void
    ) {
        guard let global = localFrames[component.id], let contentView = window.contentView else { return }
        let target = JumpBarMenuTarget()
        target.openFile = openFile
        target.chooseSymbol = chooseSymbol
        let menu = JumpBarMenuBuilder.makeMenu(
            entries: entries(for: component),
            model: self,
            target: target,
            current: currentFlatItem
        )
        let windowPoint = NSPoint(x: global.minX, y: window.frame.height - global.maxY)
        let contentPoint = contentView.convert(windowPoint, from: nil)
        menu.popUp(positioning: nil, at: contentPoint, in: contentView)
    }

    private func probeWindow() -> NSWindow? {
        let visible = NSApp.windows.filter { $0.isVisible }
        if let title = rootURL?.lastPathComponent {
            if let match = visible.first(where: { $0.title == title }) { return match }
        }
        return visible.max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
    }

    private func frameInfo(for component: JumpBarComponent) -> [String: Any]? {
        guard let global = localFrames[component.id] else { return nil }
        var result: [String: Any] = [
            "x": Int(global.midX.rounded()),
            "y": Int(global.midY.rounded()),
            "width": Int(global.width.rounded()),
            "height": Int(global.height.rounded())
        ]
        result["barViewClass"] = barView.map { String(describing: type(of: $0)) } ?? NSNull()
        result["barViewInWindow"] = barView?.window != nil
        if let window = barView?.window {
            let screenHeight = window.screen?.frame.height ?? 0
            result["screenX"] = Int((window.frame.minX + global.minX).rounded())
            result["screenY"] = Int((screenHeight - window.frame.minY - window.frame.height + global.minY).rounded())
            result["screenWidth"] = Int(global.width.rounded())
            result["screenHeight"] = Int(global.height.rounded())
            result["windowNumber"] = window.windowNumber
            result["screenFrameHeight"] = Int(screenHeight.rounded())
        }
        if let window = probeWindow(), let contentView = window.contentView {
            result["probeWindowNumber"] = window.windowNumber
            let windowPoint = NSPoint(x: global.midX, y: window.frame.height - global.midY)
            let superviewPoint = contentView.superview?.convert(windowPoint, from: nil) ?? windowPoint
            if let hitView = contentView.hitTest(superviewPoint) {
                result["hitView"] = String(describing: type(of: hitView))
                result["hitIsBarView"] = hitView === barView
                result["hitViewFrame"] = [
                    "x": Int(hitView.frame.minX.rounded()),
                    "y": Int(hitView.frame.minY.rounded()),
                    "width": Int(hitView.frame.width.rounded()),
                    "height": Int(hitView.frame.height.rounded())
                ]
            } else {
                result["hitView"] = NSNull()
            }
        }
        return result
    }

    private func lineStarts() -> [Int] {
        if startsText == currentText, !startsCache.isEmpty {
            return startsCache
        }
        startsCache = PositionMap.lineStarts(in: currentText)
        startsText = currentText
        return startsCache
    }

    private func recomputeCurrent() {
        guard let caret else {
            currentSymbol = nil
            return
        }
        currentSymbol = Self.innermost(symbols, caret)
    }

    private func scheduleRefresh() {
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            self?.fetchNow()
        }
    }

    private func fetchNow() {
        guard let service, let documentURL, documentURL.isFileURL else { return }
        fetchTask?.cancel()
        let textAtStart = currentText
        let gen = generation
        let url = documentURL
        fetchTask = Task { [weak self] in
            let result = await service.documentSymbols(url: url)
            guard !Task.isCancelled, let self, self.generation == gen, self.currentText == textAtStart else { return }
            self.symbols = result ?? []
            self.flatItems = SymbolOutline.items(from: self.symbols)
            self.fetchedText = textAtStart
            self.loaded = true
            self.recomputeCurrent()
        }
    }

    static func makePathComponents(documentURL: URL, rootURL: URL, projectName: String) -> [JumpBarComponent] {
        let doc = documentURL.standardizedFileURL.resolvingSymlinksInPath()
        let root = rootURL.standardizedFileURL.resolvingSymlinksInPath()
        let file = JumpBarComponent(
            id: "file:" + doc.path,
            kind: .file,
            name: doc.lastPathComponent,
            url: documentURL.standardizedFileURL,
            symbol: nil
        )
        guard doc.path.hasPrefix(root.path + "/") else {
            var folders: [URL] = []
            var current = doc.deletingLastPathComponent()
            while current.path != "/" {
                folders.append(current)
                current = current.deletingLastPathComponent()
            }
            var result = folders.reversed().map {
                JumpBarComponent(id: "folder:" + $0.path, kind: .folder, name: $0.lastPathComponent, url: $0, symbol: nil)
            }
            result.append(file)
            return result
        }
        var result = [
            JumpBarComponent(
                id: "root",
                kind: .root,
                name: projectName.isEmpty ? root.lastPathComponent : projectName,
                url: rootURL.standardizedFileURL,
                symbol: nil
            )
        ]
        let relative = String(doc.path.dropFirst(root.path.count + 1))
        let parts = relative.split(separator: "/").map(String.init)
        var current = root
        for part in parts.dropLast() {
            current = current.appendingPathComponent(part)
            result.append(
                JumpBarComponent(id: "folder:" + current.path, kind: .folder, name: part, url: current, symbol: nil)
            )
        }
        result.append(file)
        return result
    }

    nonisolated static func directoryEntries(of directory: URL) -> [JumpBarMenuEntry] {
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
            options: []
        )) ?? []
        var result: [JumpBarMenuEntry] = []
        for entry in entries {
            let name = entry.lastPathComponent
            if ProjectFileFilter.isHidden(name) || ProjectFileFilter.isExcludedDirectory(name) {
                continue
            }
            let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            let isDirectory = values?.isDirectory == true
                && values?.isPackage != true
                && !ProjectFileFilter.isBundle(name)
            result.append(JumpBarMenuEntry(title: name, url: entry, isDirectory: isDirectory, symbolItem: nil))
        }
        return result.sorted {
            if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
            return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
    }

    static func innermost(_ symbols: [DocumentSymbol], _ caret: Position) -> DocumentSymbol? {
        var best: DocumentSymbol?
        for symbol in symbols where contains(symbol.range, caret) {
            if let child = innermost(symbol.children ?? [], caret) {
                return child
            }
            if let best, rangeLength(symbol.range) >= rangeLength(best.range) {
                continue
            }
            best = symbol
        }
        return best
    }

    static func contains(_ range: LSPRange, _ position: Position) -> Bool {
        if compare(position, range.start) < 0 { return false }
        if compare(position, range.end) < 0 { return true }
        return compare(range.start, range.end) == 0 && compare(position, range.end) == 0
    }

    static func rangeLength(_ range: LSPRange) -> Int {
        max(0, (range.end.line - range.start.line) * 1_000_000 + (range.end.character - range.start.character))
    }

    static func compare(_ lhs: Position, _ rhs: Position) -> Int {
        if lhs.line != rhs.line { return lhs.line < rhs.line ? -1 : 1 }
        if lhs.character != rhs.character { return lhs.character < rhs.character ? -1 : 1 }
        return 0
    }
}

final class JumpBarMenuTarget: NSObject {
    var openFile: ((URL) -> Void)?
    var chooseSymbol: ((SymbolOutline.Item) -> Void)?

    @objc func open(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        openFile?(url)
    }

    @objc func choose(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? SymbolOutline.Item else { return }
        chooseSymbol?(item)
    }
}

final class JumpBarMenu: NSMenu, NSMenuDelegate {
    var builders: [ObjectIdentifier: () -> NSMenu] = [:]

    override init(title: String) {
        super.init(title: title)
        delegate = self
        autoenablesItems = false
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        guard let item, let builder = builders[ObjectIdentifier(item)], item.submenu?.items.isEmpty == true else { return }
        item.submenu = builder()
    }
}

enum JumpBarMenuBuilder {
    static func makeMenu(
        entries: [JumpBarMenuEntry],
        model: JumpBarModel,
        target: JumpBarMenuTarget,
        current: SymbolOutline.Item?
    ) -> NSMenu {
        let menu = JumpBarMenu(title: "")
        for entry in entries {
            menu.addItem(makeItem(entry: entry, menu: menu, model: model, target: target, current: current))
        }
        return menu
    }

    static func makeItem(
        entry: JumpBarMenuEntry,
        menu: JumpBarMenu,
        model: JumpBarModel,
        target: JumpBarMenuTarget,
        current: SymbolOutline.Item?
    ) -> NSMenuItem {
        if let item = entry.symbolItem {
            let badge = JumpBarSymbolStyle.badge(kind: item.kind, name: item.name)
            let menuItem = NSMenuItem(title: entry.title, action: nil, keyEquivalent: "")
            menuItem.image = JumpBarSymbolStyle.badgeImage(letter: badge.letter, color: badge.color)
            menuItem.indentationLevel = item.level
            menuItem.representedObject = item
            if !item.isMark, item.selectionRange != nil {
                menuItem.action = #selector(JumpBarMenuTarget.choose(_:))
                menuItem.target = target
                menuItem.isEnabled = true
                menuItem.state = current == item ? .on : .off
            } else {
                menuItem.isEnabled = false
            }
            return menuItem
        }
        guard let url = entry.url else {
            return NSMenuItem(title: entry.title, action: nil, keyEquivalent: "")
        }
        if entry.isDirectory {
            let menuItem = NSMenuItem(title: entry.title, action: nil, keyEquivalent: "")
            menuItem.image = iconImage(for: url, isDirectory: true)
            menuItem.submenu = NSMenu(title: "")
            menuItem.isEnabled = true
            let key = ObjectIdentifier(menuItem)
            menu.builders[key] = { [weak model] in
                guard let model else { return NSMenu(title: "") }
                return makeMenu(
                    entries: JumpBarModel.directoryEntries(of: url),
                    model: model,
                    target: target,
                    current: current
                )
            }
            return menuItem
        }
        let menuItem = NSMenuItem(title: entry.title, action: #selector(JumpBarMenuTarget.open(_:)), keyEquivalent: "")
        menuItem.target = target
        menuItem.representedObject = url
        menuItem.image = iconImage(for: url, isDirectory: false)
        menuItem.isEnabled = true
        return menuItem
    }

    static func iconImage(for url: URL, isDirectory: Bool) -> NSImage? {
        let spec = FileIcon.spec(for: url, isDirectory: isDirectory)
        guard let base = NSImage(systemSymbolName: spec.symbol, accessibilityDescription: nil) else { return nil }
        return base.withSymbolConfiguration(
            NSImage.SymbolConfiguration(paletteColors: [NSColor(spec.tone.color)])
        ) ?? base
    }
}

private final class JumpBarAnchorNSView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

private struct JumpBarAnchorView: NSViewRepresentable {
    let id: String
    let register: (String, NSView) -> Void

    func makeNSView(context: Context) -> JumpBarAnchorNSView {
        let view = JumpBarAnchorNSView()
        register(id, view)
        return view
    }

    func updateNSView(_ nsView: JumpBarAnchorNSView, context: Context) {
        register(id, nsView)
    }
}

private struct JumpBarFrameKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

struct EditorJumpBarView: View {
    @Bindable var controller: WorkspaceController
    let model: JumpBarModel
    let document: OpenDocument
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    @State private var hoveredID: String?

    var body: some View {
        GeometryReader { geometry in
            let comps = model.components
            let widths = JumpBarLayout.widths(
                textWidths: comps.map { measuredWidth($0.name) },
                kinds: comps.map(\.kind),
                containerWidth: geometry.size.width
            )
            HStack(spacing: 0) {
                ForEach(Array(comps.enumerated()), id: \.element.id) { index, component in
                    if index > 0 {
                        separator
                    }
                    componentView(component, width: widths[index])
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .onPreferenceChange(JumpBarFrameKey.self) { frames in
            model.setLocalFrames(frames)
        }
        .background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: JumpBarFrameKey.self,
                    value: ["__bar__": proxy.frame(in: .global)]
                )
            }
        }
        .overlay {
            JumpBarAnchorView(id: "bar") { _, view in
                model.registerBarView(view)
            }
            .id("jumpBarBar")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(height: chrome.height(28))
        .frame(maxWidth: .infinity)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color(nsColor: .separatorColor))
                .frame(height: 1)
                .accessibilityHidden(true)
        }
        .background(Color.clear)
        .accessibilityIdentifier("editor.jumpBar")
        .onAppear { configure() }
        .onChange(of: document.url) { _, _ in configure() }
        .onChange(of: controller.rootURL) { _, _ in configure() }
    }

    private var separator: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(Color(nsColor: .tertiaryLabelColor))
            .padding(.horizontal, 5)
            .accessibilityHidden(true)
    }

    private func componentView(_ component: JumpBarComponent, width: CGFloat) -> some View {
        let textWidth = max(0, width - JumpBarLayout.minimumWidth - JumpBarLayout.gapWidth)
        return Button {
            presentMenu(component)
        } label: {
            HStack(spacing: JumpBarLayout.gapWidth) {
                iconView(component)
                if textWidth >= 12 {
                    Text(component.name)
                        .font(chrome.font(12))
                        .foregroundStyle(Color(nsColor: .labelColor))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(width: textWidth, alignment: .leading)
                }
            }
            .padding(.horizontal, 6)
            .frame(width: width, height: chrome.height(22), alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(hoveredID == component.id ? Color(nsColor: .quaternaryLabelColor) : Color.clear)
            }
            .contentShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .background {
                GeometryReader { proxy in
                    Color.clear.preference(
                        key: JumpBarFrameKey.self,
                        value: [component.id: proxy.frame(in: .global)]
                    )
                }
            }
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering {
                hoveredID = component.id
            } else if hoveredID == component.id {
                hoveredID = nil
            }
        }
        .help(tooltip(for: component))
        .accessibilityLabel(component.accessibilityName)
        .accessibilityIdentifier("editor.jumpBar.\(component.id)")
    }

    @ViewBuilder
    private func iconView(_ component: JumpBarComponent) -> some View {
        switch component.kind {
        case .root:
            if model.isPackage, let image = XcodeIconProvider.packageImage() {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 16, height: 16)
            } else {
                fileIconView(url: model.containerURL ?? component.url ?? document.url, isDirectory: true)
            }
        case .folder:
            fileIconView(url: component.url ?? document.url, isDirectory: true)
        case .file:
            fileIconView(url: component.url ?? document.url, isDirectory: false)
        case .symbol:
            JumpBarSymbolBadge(kind: component.symbol?.kind, name: component.name)
        }
    }

    private func fileIconView(url: URL, isDirectory: Bool) -> some View {
        let spec = FileIcon.spec(for: url, isDirectory: isDirectory)
        return Image(systemName: spec.symbol)
            .font(.system(size: 14))
            .foregroundStyle(spec.tone.color)
            .frame(width: 16, height: 16)
    }

    private func tooltip(for component: JumpBarComponent) -> String {
        if component.kind == .file, let url = component.url {
            let relative = FileTree.relativePath(from: controller.rootURL, to: url)
            return relative.isEmpty ? component.name : relative
        }
        return component.name
    }

    private func measuredWidth(_ name: String) -> CGFloat {
        let font = NSFont.systemFont(ofSize: 12 * chrome.scale)
        return ceil((name as NSString).size(withAttributes: [.font: font]).width)
    }

    private func configure() {
        model.configureWorkspace(
            rootURL: controller.rootURL,
            projectName: controller.container?.name ?? controller.projectURL.deletingPathExtension().lastPathComponent,
            containerURL: controller.container?.url,
            isPackage: controller.container?.kind == .swiftPackage
        )
        model.activate(document: document, service: controller.languageServer)
    }

    private func presentMenu(_ component: JumpBarComponent) {
        guard let global = model.localFrame(for: component.id),
              let window = presentationWindow(globalCenter: NSPoint(x: global.midX, y: global.midY)) else { NSSound.beep(); return }
        model.presentMenu(for: component, in: window) { [weak controller] url in
            controller?.openDocument(at: url)
        } chooseSymbol: { [weak controller] item in
            controller?.chooseDocumentItem(item)
        }
    }

    private func presentationWindow(globalCenter: NSPoint) -> NSWindow? {
        let mouse = NSEvent.mouseLocation
        let visible = NSApp.windows.filter { $0.isVisible }
        let title = controller.container?.name
        let titled = visible.filter { $0.title == title }
        if let match = titled.first(where: { $0.frame.contains(mouse) }) { return match }
        if let match = titled.first { return match }
        if let match = visible.first(where: { $0.frame.contains(mouse) }) { return match }
        return visible.first
    }
}