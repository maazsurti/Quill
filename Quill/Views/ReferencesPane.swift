import AppKit
import PathKit
import SwiftUI
import XcodeProj

struct IdentityInfo: Hashable {
    let path: String
    let type: String
    let size: String
    let modified: String
    let gitStatus: String
}

struct TargetMembership: Hashable, Identifiable {
    let name: String
    let productType: String
    var id: String { name }
}

struct TextSettings: Hashable {
    let encoding: String
    let lineEnding: String
    let indentation: String
    let lineCount: String
}

enum InspectorSection: Identifiable {
    case identity(IdentityInfo)
    case targetMembership([TargetMembership])
    case textSettings(TextSettings)
    case references(ReferencesModel)
    case quickHelp(QuickHelpModel)

    enum Kind: String, Hashable, CaseIterable {
        case references, quickHelp, targetMembership, identity, textSettings
        var title: String {
            switch self {
            case .identity: "Identity"
            case .targetMembership: "Target Membership"
            case .textSettings: "Text Settings"
            case .references: "References"
            case .quickHelp: "Quick Help"
            }
        }
    }

    var id: Kind { kind }

    var kind: Kind {
        switch self {
        case .identity: .identity
        case .targetMembership: .targetMembership
        case .textSettings: .textSettings
        case .references: .references
        case .quickHelp: .quickHelp
        }
    }
}

@MainActor
@Observable
final class InspectorState {
    var collapsed: Set<InspectorSection.Kind> = []
    var gitStatus: String = "Unknown"
    var targets: [TargetMembership] = []
    private var targetsURL: URL?
    private var targetsContainer: XcodeContainer?

    func isExpanded(_ kind: InspectorSection.Kind) -> Bool { !collapsed.contains(kind) }

    func toggle(_ kind: InspectorSection.Kind) {
        if collapsed.contains(kind) { collapsed.remove(kind) } else { collapsed.insert(kind) }
    }

    func sections(controller: WorkspaceController) -> [InspectorSection] {
        let document = controller.activeDocument
        let url = document?.url
        var result: [InspectorSection] = []
        if controller.references.phase != .idle {
            result.append(.references(controller.references))
        }
        if controller.quickHelp.isActive {
            result.append(.quickHelp(controller.quickHelp))
        }
        if let url, isSource(url), !targets.isEmpty {
            result.append(.targetMembership(targets))
        }
        if let url, let info = identity(for: url) {
            result.append(.identity(info))
        }
        if let document, document.isReadable {
            result.append(.textSettings(textSettings(for: document.text)))
        }
        return Array(result.prefix(3))
    }

    func load(for document: OpenDocument?, container: XcodeContainer?, repoRoot: URL?) async {
        guard let document, let url = fileURL(document.url) else {
            gitStatus = "Unknown"
            targets = []
            targetsURL = nil
            return
        }
        if targetsURL != url || targetsContainer?.url != container?.url {
            targetsURL = url
            targetsContainer = container
            targets = Self.targetMembership(for: url, container: container)
        }
        if let repoRoot {
            gitStatus = await Self.gitStatus(for: url, repoRoot: repoRoot)
        } else {
            gitStatus = "No repository"
        }
    }

    private func isSource(_ url: URL) -> Bool {
        ["swift", "m", "mm", "c", "cc", "cpp", "h", "hpp"].contains(url.pathExtension.lowercased())
    }

    private func fileURL(_ url: URL) -> URL? {
        url.isFileURL ? url : nil
    }

    private func identity(for url: URL) -> IdentityInfo? {
        guard url.isFileURL else { return nil }
        let values = try? url.resourceValues(forKeys: [.localizedTypeDescriptionKey, .fileSizeKey, .contentModificationDateKey])
        let type = values?.localizedTypeDescription ?? url.pathExtension.uppercased()
        let size = values?.fileSize.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? "—"
        let modified: String
        if let date = values?.contentModificationDate {
            modified = Self.formattedModified(date)
        } else {
            modified = "—"
        }
        return IdentityInfo(path: url.path, type: type, size: size, modified: modified, gitStatus: gitStatus)
    }

    private func textSettings(for text: String) -> TextSettings {
        let lines = text.isEmpty ? 0 : text.components(separatedBy: "\n").count
        let ending: String
        if text.contains("\r\n") { ending = "CRLF" }
        else if text.contains("\r") { ending = "CR" }
        else { ending = "LF" }
        let indentation = Self.indentation(in: text)
        return TextSettings(encoding: "UTF-8", lineEnding: ending, indentation: indentation, lineCount: String(lines))
    }

    private static func formattedModified(_ date: Date) -> String {
        let cal = Calendar.current
        let sameYear = cal.component(.year, from: date) == cal.component(.year, from: Date())
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = sameYear ? "d MMM, HH:mm" : "d MMM yyyy, HH:mm"
        return df.string(from: date)
    }

    private static func indentation(in text: String) -> String {
        for line in text.components(separatedBy: .newlines) {
            guard !line.isEmpty else { continue }
            let leading = line.prefix { $0 == " " || $0 == "\t" }
            if leading.first == "\t" {
                let count = leading.prefix { $0 == "\t" }.count
                return "Tabs, \(count)"
            }
            if leading.first == " " {
                let count = leading.prefix { $0 == " " }.count
                return "Spaces, \(count)"
            }
        }
        return "Spaces, 4"
    }

    private static func gitStatus(for url: URL, repoRoot: URL) async -> String {
        let changes = (try? await GitService().status(repo: repoRoot)) ?? []
        let relative = url.standardizedFileURL.path.replacingOccurrences(of: repoRoot.standardizedFileURL.path + "/", with: "")
        guard let change = changes.first(where: { $0.path == relative }) else { return "No changes" }
        switch change.status {
        case .modified: return "Modified"
        case .added: return "Added"
        case .deleted: return "Deleted"
        case .renamed: return "Renamed"
        case .untracked: return "Untracked"
        case .conflicted: return "Conflicted"
        }
    }

    private static func targetMembership(for url: URL, container: XcodeContainer?) -> [TargetMembership] {
        guard let container else { return [] }
        let file = url.standardizedFileURL.path
        var result: [TargetMembership] = []
        for projectURL in ProjectSigningInfo.projects(in: container) {
            guard let project = try? XcodeProj(path: PathKit.Path(projectURL.path)) else { continue }
            let sourceRoot = PathKit.Path(projectURL.deletingLastPathComponent().path)
            for target in project.pbxproj.nativeTargets {
                if targetContains(file: file, target: target, sourceRoot: sourceRoot) {
                    result.append(TargetMembership(name: target.name, productType: target.productType?.rawValue ?? ""))
                }
            }
        }
        return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func targetContains(file: String, target: PBXNativeTarget, sourceRoot: PathKit.Path) -> Bool {
        for phase in target.buildPhases {
            for buildFile in phase.files ?? [] {
                guard let element = buildFile.file, let path = try? element.fullPath(sourceRoot: sourceRoot) else { continue }
                if URL(fileURLWithPath: path.string).standardizedFileURL.path == file { return true }
            }
        }
        for group in target.fileSystemSynchronizedGroups ?? [] {
            guard let path = try? group.fullPath(sourceRoot: sourceRoot) else { continue }
            let folder = URL(fileURLWithPath: path.string).standardizedFileURL.path + "/"
            guard file.hasPrefix(folder) else { continue }
            let excluded = (group.exceptions ?? []).compactMap { $0 as? PBXFileSystemSynchronizedBuildFileExceptionSet }
                .flatMap { $0.membershipExceptions ?? [] }
                .map { URL(fileURLWithPath: path.string).appendingPathComponent($0).standardizedFileURL.path }
            if excluded.contains(file) { continue }
            return true
        }
        return false
    }
}

struct InspectorSectionDisclosure<Content: View>: View {
    let section: InspectorSection
    let expanded: Bool
    let toggle: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .frame(width: 10)
                    Text(section.kind.title.uppercased())
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .tracking(0.3)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
                .frame(minHeight: 26)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(section.kind.title)
            .accessibilityIdentifier("inspector.section.(section.kind.rawValue)")
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            if expanded {
                content
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
            }
        }
    }
}

struct InspectorRow: View {
    let label: String
    let value: String
    var monospacedDigits = false
    var lines = 1
    var truncation: Text.TruncationMode = .tail

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .foregroundStyle(.secondary)
                .frame(width: 64, alignment: .leading)
            Spacer(minLength: 0)
            Group {
                if monospacedDigits {
                    Text(value).monospacedDigit()
                } else {
                    Text(value)
                }
            }
            .foregroundStyle(.primary)
            .multilineTextAlignment(.trailing)
            .lineLimit(lines)
            .truncationMode(truncation)
            .help(value)
        }
        .font(.system(size: 12))
        .frame(minHeight: 26)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }
}

struct IdentitySection: View {
    let info: IdentityInfo
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            InspectorRow(label: "Path", value: info.path, lines: 2, truncation: .middle)
            InspectorRow(label: "Type", value: info.type)
            InspectorRow(label: "Size", value: info.size, monospacedDigits: true)
            InspectorRow(label: "Modified", value: info.modified, monospacedDigits: true)
            InspectorRow(label: "Git Status", value: info.gitStatus)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct TargetMembershipSection: View {
    let targets: [TargetMembership]
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(targets) { target in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(target.name)
                        .font(.system(size: 12))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(target.name)
                    Spacer(minLength: 0)
                    Text(target.productType)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(target.productType)
                }
                .frame(height: 26)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(target.name)
                .accessibilityValue(target.productType)
                .accessibilityIdentifier("inspector.target.(target.name)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct TextSettingsSection: View {
    let settings: TextSettings
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            InspectorRow(label: "Encoding", value: settings.encoding)
            InspectorRow(label: "Line Endings", value: settings.lineEnding)
            InspectorRow(label: "Indentation", value: settings.indentation, monospacedDigits: true)
            InspectorRow(label: "Lines", value: settings.lineCount, monospacedDigits: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct QuickHelpSection: View {
    let model: QuickHelpModel
    var body: some View {
        switch model.phase {
        case .idle, .failed:
            Text("No quick help available.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
        case .loading:
            Text("Loading…")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
        case .content(let markdown):
            QuickHelpBlockView(markdown: markdown)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("inspector.quickHelp.content")
        }
    }
}

private struct QuickHelpBlockView: NSViewRepresentable {
    let markdown: String
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        let text = NSTextView()
        text.isEditable = false
        text.isSelectable = true
        text.drawsBackground = false
        text.textContainerInset = .zero
        text.textContainer?.lineFragmentPadding = 0
        text.textContainer?.widthTracksTextView = true
        text.textContainer?.heightTracksTextView = false
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.isAutomaticLinkDetectionEnabled = true
        scroll.documentView = text
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let text = scroll.documentView as? NSTextView else { return }
        let width = max(scroll.contentSize.width, 100)
        text.textContainer?.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        let attributed = QuickHelpRenderer.presentation(for: markdown, theme: nil)?.attributed ?? NSAttributedString(string: markdown)
        text.textStorage?.setAttributedString(attributed)
        text.frame.size.width = width
        text.layoutManager?.ensureLayout(for: text.textContainer!)
        let height = text.layoutManager?.usedRect(for: text.textContainer!).height ?? 0
        text.frame.size.height = max(20, ceil(height) + 4)
    }
}

struct ReferencesSection: View {
    let model: ReferencesModel
    let controller: WorkspaceController
    @Binding var selection: String?
    let fontSize: Double
    private var size: NavigatorSize { NavigatorSize(fontSize: NavigatorSize.clamp(fontSize)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch model.phase {
            case .idle, .empty:
                message(model.phase == .idle ? "No references." : "No references found.")
            case .loading:
                message("Finding references…")
            case .failed:
                HStack {
                    message("Couldn’t load references.")
                    Spacer(minLength: 0)
                    Button("Try Again") { model.refresh(texts: controller.openDocumentTexts()) }
                        .buttonStyle(.plain)
                        .font(.system(size: 12))
                        .accessibilityLabel("Try Again")
                }
                .frame(minHeight: 24)
            case .results:
                HStack(spacing: 6) {
                    Text(model.summary)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button {
                        model.refresh(texts: controller.openDocumentTexts())
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10, weight: .medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
                    .help("Refresh references")
                    .accessibilityLabel("Refresh references")
                    .accessibilityIdentifier("references.refresh")
                }
                .frame(minHeight: 24)
                ForEach(model.groups) { group in
                    ReferenceGroupView(group: group, size: size) { reference in
                        selection = reference.id
                        controller.openDocument(at: reference.url, line: reference.line, column: reference.column, length: reference.length)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("references.section")
    }

    private func message(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(.secondary).frame(minHeight: 24)
    }
}

private struct ReferenceGroupView: View {
    let group: ReferencesModel.Group
    let size: NavigatorSize
    let open: (ReferencesModel.Reference) -> Void
    @State private var expanded = true

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            ForEach(group.references) { reference in
                ReferenceRow(reference: reference, size: size) { open(reference) }
            }
        } label: {
            GroupRow(group: group, size: size)
        }
    }
}

private struct GroupRow: View {
    let group: ReferencesModel.Group
    let size: NavigatorSize
    var body: some View {
        HStack(spacing: 6) {
            FileIconView(spec: FileIcon.spec(for: group.url, isDirectory: false), size: size.fontSize)
                .frame(width: size.iconSize, height: size.iconSize)
            Text((group.relativePath as NSString).lastPathComponent)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            Text("\(group.references.count)")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .help(group.url.path)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((group.relativePath as NSString).lastPathComponent)
        .accessibilityValue("\(group.references.count) \(group.references.count == 1 ? "reference" : "references")")
        .accessibilityIdentifier("references.file.\(group.relativePath)")
    }
}

private struct ReferenceRow: View {
    let reference: ReferencesModel.Reference
    let size: NavigatorSize
    let open: () -> Void
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("\(reference.line):\(reference.column)")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(minWidth: 44, alignment: .trailing)
            preview
                .font(.system(size: 12))
                .lineLimit(1)
                .truncationMode(.tail)
            if reference.isDefinition {
                Text("Definition")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .layoutPriority(1)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .help(reference.source)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Line \(reference.line), \(reference.source)")
        .accessibilityIdentifier("references.row.\(reference.relativePath).\(reference.line).\(reference.column)")
    }
    private var preview: Text {
        let prefix = reference.prefix.count > 28 ? "…" + String(reference.prefix.suffix(28)) : reference.prefix
        let suffix = reference.suffix.count > 60 ? String(reference.suffix.prefix(60)) + "…" : reference.suffix
        return Text(prefix) + Text(reference.symbol).foregroundColor(.accentColor).bold() + Text(suffix)
    }
}
struct InspectorPane: View {
    @Bindable var controller: WorkspaceController

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                InspectorTabControl(selection: $controller.inspectorTab)
                Spacer(minLength: 0)
                InspectorToggleButton(controller: controller)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 8)
            .padding(.top, 4)
            .padding(.bottom, 6)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(.regularMaterial)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .accessibilityIdentifier("inspector.pane")
    }

    @ViewBuilder
    private var content: some View {
        switch controller.inspectorTab {
        case .symbols:
            SymbolsPane(controller: controller)
        case .references:
            ReferencesSidebarPane(controller: controller)
        case .file:
            FileInspectorPane(controller: controller)
        }
    }
}

private struct InspectorTabControl: View {
    @Binding var selection: WorkspaceController.InspectorTab
    private static let tabWidth: CGFloat = 26
    private static let tabSpacing: CGFloat = 4
    @Namespace private var highlight

    var body: some View {
        GlassEffectContainer(spacing: 4) {
            HStack(spacing: Self.tabSpacing) {
                ForEach(WorkspaceController.InspectorTab.order, id: \.self) { tab in
                    item(for: tab)
                }
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in select(at: value.location.x) }
            )
            .padding(.horizontal, 6)
            .frame(height: 26)
            .containerShape(Capsule())
            .glassEffect(.regular.interactive(), in: .capsule)
        }
        .accessibilityIdentifier("inspector.tabs")
    }

    private func item(for tab: WorkspaceController.InspectorTab) -> some View {
        let isSelected = selection == tab
        return Image(systemName: tab.systemImage)
            .font(.system(size: 16, weight: .regular))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(isSelected ? Color.primary : Color.secondary)
            .frame(width: Self.tabWidth, height: 26)
            .background {
                if isSelected {
                    Circle()
                        .fill(Color.primary.opacity(0.10))
                        .overlay { Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1) }
                        .frame(width: 24, height: 24)
                        .matchedGeometryEffect(id: "inspector-selection", in: highlight)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { selection = tab }
            .help(tab.help)
            .accessibilityElement()
            .accessibilityLabel(tab.title)
            .accessibilityIdentifier("inspector.tab.\(tab.title.lowercased())")
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private func select(at x: CGFloat) {
        let pitch = Self.tabWidth + Self.tabSpacing
        let index = Int(((x + Self.tabSpacing / 2) / pitch).rounded(.down))
        let order = WorkspaceController.InspectorTab.order
        guard order.indices.contains(index) else { return }
        selection = order[index]
    }
}
private struct SymbolsPane: View {
    let controller: WorkspaceController

    var body: some View {
        Group {
            if controller.activeDocument?.isReadable != true {
                PaneEmptyState(title: "Open a file to see its symbols", systemImage: "list.bullet.indent")
                    .accessibilityIdentifier("symbols.empty")
            } else {
                switch controller.symbolOutline.state {
                case .idle, .loading:
                    PaneEmptyState(title: "Loading Symbols…", systemImage: "clock")
                        .accessibilityIdentifier("symbols.loading")
                case .loaded where controller.symbolOutline.items.isEmpty:
                    PaneEmptyState(title: "No symbols in this file", systemImage: "circle.slash", message: controller.activeDocument?.url.lastPathComponent ?? "")
                        .accessibilityIdentifier("symbols.none")
                case .loaded:
                    List(controller.symbolOutline.items) { item in
                        if item.isMark {
                            Text(item.name)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                        } else {
                            Button { controller.chooseDocumentItem(item) } label: {
                                HStack(spacing: 6) {
                                    DocumentItemIcon(item: item).frame(width: 16, height: 16)
                                    Text(item.name).font(.system(size: 12)).lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .frame(height: 24)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .padding(.leading, CGFloat(item.level) * 14)
                        }
                    }
                    .listStyle(.sidebar)
                    .accessibilityIdentifier("symbols.list")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: controller.activeDocumentID) {
            guard let document = controller.activeDocument, document.isReadable else { return }
            controller.symbolOutline.load(for: document, service: controller.languageServer)
        }
    }
}

private struct ReferencesSidebarPane: View {
    let controller: WorkspaceController
    @AppStorage(NavigatorSize.storageKey) private var sidebarFontSize: Double = NavigatorSize.defaultSize
    @State private var selection: String?

    var body: some View {
        Group {
            if controller.references.phase == .idle {
                PaneEmptyState(title: controller.activeDocument == nil ? "Open a file to find references" : "Find references on a symbol", systemImage: "text.magnifyingglass", message: controller.activeDocument?.url.lastPathComponent ?? "")
                    .accessibilityIdentifier("references.empty")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ReferencesSection(model: controller.references, controller: controller, selection: $selection, fontSize: sidebarFontSize)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 8)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct FileInspectorPane: View {
    let controller: WorkspaceController

    private var sections: [InspectorSection] { controller.inspector.sections(controller: controller) }

    var body: some View {
        Group {
            if sections.isEmpty {
                PaneEmptyState(title: "Select a file to inspect", systemImage: "doc.text.magnifyingglass", message: "Open a file to see its details.")
                    .accessibilityIdentifier("fileInspector.empty")
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(sections) { section in
                            if section.kind != sections.first?.kind {
                                Rectangle().fill(Color(nsColor: .separatorColor).opacity(0.2)).frame(height: 1).padding(.horizontal, 8)
                            }
                            InspectorSectionDisclosure(section: section, expanded: controller.inspector.isExpanded(section.kind), toggle: { controller.inspector.toggle(section.kind) }) {
                                sectionBody(section)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .task(id: controller.activeDocument?.url) {
            await controller.inspector.load(for: controller.activeDocument, container: controller.container, repoRoot: controller.repoRoot)
        }
        .onChange(of: controller.activeDocument?.text) {
            Task { await controller.inspector.load(for: controller.activeDocument, container: controller.container, repoRoot: controller.repoRoot) }
        }
    }

    @ViewBuilder
    private func sectionBody(_ section: InspectorSection) -> some View {
        switch section {
        case .identity(let info): IdentitySection(info: info)
        case .targetMembership(let targets): TargetMembershipSection(targets: targets)
        case .textSettings(let settings): TextSettingsSection(settings: settings)
        case .references(let model): ReferencesSection(model: model, controller: controller, selection: .constant(nil), fontSize: NavigatorSize.defaultSize)
        case .quickHelp(let model): QuickHelpSection(model: model)
        }
    }
}
