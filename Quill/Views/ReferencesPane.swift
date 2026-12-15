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
        if controller.quickHelp.isActive || controller.quickHelp.phase == .failed {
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
    @AppStorage(NavigatorSize.storageKey) private var sidebarFontSize: Double = NavigatorSize.defaultSize

    private var navigatorSize: NavigatorSize {
        NavigatorSize(fontSize: NavigatorSize.clamp(sidebarFontSize))
    }

    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    let section: InspectorSection
    let expanded: Bool
    let toggle: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(chrome.font(navigatorSize.headerFontSize, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .frame(width: chrome.scaled(12))
                    Text(section.kind.title)
                        .font(chrome.font(navigatorSize.fontSize, weight: .semibold))
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
                .frame(minHeight: chrome.height(26))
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
    @AppStorage(NavigatorSize.storageKey) private var sidebarFontSize: Double = NavigatorSize.defaultSize

    private var navigatorSize: NavigatorSize {
        NavigatorSize(fontSize: NavigatorSize.clamp(sidebarFontSize))
    }

    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    let label: String
    let value: String
    var monospacedDigits = false
    var lines = 1
    var truncation: Text.TruncationMode = .tail

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .foregroundStyle(.secondary)
                .frame(width: chrome.scaled(64), alignment: .leading)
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
            .textSelection(.enabled)
            .help(value)
        }
        .font(chrome.font(navigatorSize.fontSize))
        .frame(minHeight: chrome.height(26))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }
}

private struct InspectorGridLabel: View {
    let text: String
    @AppStorage(NavigatorSize.storageKey) private var sidebarFontSize: Double = NavigatorSize.defaultSize

    private var navigatorSize: NavigatorSize {
        NavigatorSize(fontSize: NavigatorSize.clamp(sidebarFontSize))
    }

    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    var body: some View {
        Text(text)
            .font(chrome.font(navigatorSize.fontSize))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .gridColumnAlignment(.trailing)
    }
}

private struct InspectorGridValue: View {
    let text: String
    var monospacedDigits = false
    @AppStorage(NavigatorSize.storageKey) private var sidebarFontSize: Double = NavigatorSize.defaultSize

    private var navigatorSize: NavigatorSize {
        NavigatorSize(fontSize: NavigatorSize.clamp(sidebarFontSize))
    }

    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    var body: some View {
        Group {
            if monospacedDigits {
                Text(text).monospacedDigit()
            } else {
                Text(text)
            }
        }
        .font(chrome.font(navigatorSize.fontSize))
        .foregroundStyle(.primary)
        .lineLimit(1)
        .truncationMode(.tail)
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(text)
    }
}

struct IdentitySection: View {
    let info: IdentityInfo

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 2) {
            if !info.path.isEmpty {
                GridRow {
                    InspectorGridLabel(text: "Path")
                    pathValue
                }
            }
            if !info.type.isEmpty {
                GridRow {
                    InspectorGridLabel(text: "Type")
                    InspectorGridValue(text: info.type)
                }
            }
            if !info.size.isEmpty {
                GridRow {
                    InspectorGridLabel(text: "Size")
                    InspectorGridValue(text: info.size, monospacedDigits: true)
                }
            }
            if !info.modified.isEmpty {
                GridRow {
                    InspectorGridLabel(text: "Modified")
                    InspectorGridValue(text: info.modified, monospacedDigits: true)
                }
            }
            if !info.gitStatus.isEmpty {
                GridRow {
                    InspectorGridLabel(text: "Git Status")
                    InspectorGridValue(text: info.gitStatus)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    private var pathValue: some View {
        HStack(spacing: 6) {
            Text(info.path)
                .font(chrome.font(navigatorSize.fontSize))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .help(info.path)
                .layoutPriority(1)
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: info.path)])
            } label: {
                Image(systemName: "arrow.up.forward.square")
                    .font(chrome.font(navigatorSize.headerFontSize + 1))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Reveal in Finder")
            .accessibilityLabel("Reveal in Finder")
            .accessibilityIdentifier("inspector.path.reveal")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @AppStorage(NavigatorSize.storageKey) private var sidebarFontSize: Double = NavigatorSize.defaultSize

    private var navigatorSize: NavigatorSize {
        NavigatorSize(fontSize: NavigatorSize.clamp(sidebarFontSize))
    }

    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }
}

struct TargetMembershipSection: View {
    @AppStorage(NavigatorSize.storageKey) private var sidebarFontSize: Double = NavigatorSize.defaultSize

    private var navigatorSize: NavigatorSize {
        NavigatorSize(fontSize: NavigatorSize.clamp(sidebarFontSize))
    }

    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    let targets: [TargetMembership]
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(targets) { target in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(target.name)
                        .font(chrome.font(navigatorSize.fontSize))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(target.name)
                    Spacer(minLength: 0)
                    Text(target.productType)
                        .font(chrome.font(navigatorSize.fontSize))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(target.productType)
                }
                .frame(height: chrome.height(navigatorSize.rowHeight))
                .textSelection(.enabled)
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
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 2) {
            GridRow {
                InspectorGridLabel(text: "Encoding")
                InspectorGridValue(text: settings.encoding)
            }
            GridRow {
                InspectorGridLabel(text: "Line Endings")
                InspectorGridValue(text: settings.lineEnding)
            }
            GridRow {
                InspectorGridLabel(text: "Indentation")
                InspectorGridValue(text: settings.indentation, monospacedDigits: true)
            }
            GridRow {
                InspectorGridLabel(text: "Lines")
                InspectorGridValue(text: settings.lineCount, monospacedDigits: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct QuickHelpSection: View {
    @AppStorage(NavigatorSize.storageKey) private var sidebarFontSize: Double = NavigatorSize.defaultSize

    private var navigatorSize: NavigatorSize {
        NavigatorSize(fontSize: NavigatorSize.clamp(sidebarFontSize))
    }

    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    let model: QuickHelpModel
    var body: some View {
        switch model.phase {
        case .idle:
            Text("No quick help available.")
                .font(chrome.font(navigatorSize.fontSize))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: chrome.height(24), alignment: .leading)
        case .failed:
            HStack {
                Text("Couldn\u{2019}t load quick help.")
                    .font(chrome.font(navigatorSize.fontSize))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button("Try Again") { model.retry() }
                    .buttonStyle(.plain)
                    .font(chrome.font(navigatorSize.fontSize))
                    .accessibilityLabel("Try Again")
            }
            .frame(minHeight: chrome.height(24))
        case .loading:
            Text("Loading…")
                .font(chrome.font(navigatorSize.fontSize))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: chrome.height(24), alignment: .leading)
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

    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch model.phase {
            case .idle, .empty:
                message(model.phase == .idle ? "No references." : "No references found.")
            case .loading:
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    message("Finding references…")
                }
            case .failed:
                HStack {
                    message("Couldn’t load references.")
                    Spacer(minLength: 0)
                    Button("Try Again") { model.refresh(texts: controller.openDocumentTexts()) }
                        .buttonStyle(.plain)
                        .font(chrome.font(size.fontSize))
                        .accessibilityLabel("Try Again")
                }
                .frame(minHeight: chrome.height(24))
            case .results:
                HStack(spacing: 6) {
                    Text(model.summary)
                        .font(chrome.font(size.fontSize))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button {
                        model.refresh(texts: controller.openDocumentTexts())
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(chrome.font(size.headerFontSize, weight: .medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .frame(width: chrome.scaled(22), height: chrome.scaled(22))
                    .contentShape(Rectangle())
                    .help("Refresh references")
                    .accessibilityLabel("Refresh references")
                    .accessibilityIdentifier("references.refresh")
                }
                .frame(minHeight: chrome.height(24))
                ForEach(model.groups) { group in
                    ReferenceGroupView(group: group, size: size, selection: selection) { reference in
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
        Text(text).font(chrome.font(size.fontSize)).foregroundStyle(.secondary).frame(minHeight: chrome.height(24))
    }
}

private struct ReferenceGroupView: View {
    let group: ReferencesModel.Group
    let size: NavigatorSize
    let selection: String?
    let open: (ReferencesModel.Reference) -> Void
    @State private var expanded = true

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            ForEach(group.references) { reference in
                ReferenceRow(reference: reference, size: size, isSelected: selection == reference.id) { open(reference) }
            }
        } label: {
            GroupRow(group: group, size: size)
        }
    }
}

private struct GroupRow: View {
    let group: ReferencesModel.Group
    let size: NavigatorSize

    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }
    var body: some View {
        HStack(spacing: 6) {
            FileIconView(spec: FileIcon.spec(for: group.url, isDirectory: false), size: size.fontSize * chrome.scale)
                .frame(width: chrome.scaled(size.iconSize), height: chrome.scaled(size.iconSize))
            Text((group.relativePath as NSString).lastPathComponent)
                .font(chrome.font(size.fontSize, weight: .medium))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            Text("\(group.references.count)")
                .font(chrome.font(size.headerFontSize))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .frame(height: chrome.height(size.rowHeight))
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

    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }
    let isSelected: Bool
    let open: () -> Void
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("\(reference.line):\(reference.column)")
                .font(chrome.font(size.headerFontSize))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(minWidth: chrome.scaled(44), alignment: .trailing)
            preview
                .font(chrome.font(size.fontSize))
                .lineLimit(1)
                .truncationMode(.tail)
            if reference.isDefinition {
                Text("Definition")
                    .font(chrome.font(size.headerFontSize, weight: .medium))
                    .foregroundStyle(.secondary)
                    .layoutPriority(1)
            }
        }
        .padding(.leading, 10)
        .frame(minHeight: chrome.height(size.rowHeight))
        .padding(.vertical, 2)
        .sidebarRowSelection(isSelected: isSelected)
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
            NavigatorTabStrip(
                selection: $controller.inspectorTab,
                tabs: WorkspaceController.InspectorTab.order,
                title: { $0.title },
                help: { $0.help },
                symbol: { $0.systemImage },
                identifier: "inspector.tabs",
                itemIdentifier: { "inspector.tab.\($0.title.lowercased())" }
            )
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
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

private struct SymbolsPane: View {
    let controller: WorkspaceController
    @AppStorage(NavigatorSize.storageKey) private var sidebarFontSize: Double = NavigatorSize.defaultSize
    @State private var selectedSymbolID: String?

    private var navigatorSize: NavigatorSize {
        NavigatorSize(fontSize: NavigatorSize.clamp(sidebarFontSize))
    }

    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    var body: some View {
        Group {
            if controller.activeDocument?.isReadable != true {
                PaneEmptyState(title: "Open a file to see its symbols", systemImage: "list.bullet.indent")
                    .accessibilityIdentifier("symbols.empty")
            } else {
                switch controller.symbolOutline.state {
                case .idle, .loading:
                    VStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Loading Symbols\u{2026}")
                            .font(chrome.font(navigatorSize.fontSize))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier("symbols.loading")
                case .loaded where controller.symbolOutline.items.isEmpty:
                    PaneEmptyState(title: "No symbols in this file", systemImage: "circle.slash", message: controller.activeDocument?.url.lastPathComponent ?? "")
                        .accessibilityIdentifier("symbols.none")
                case .loaded:
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(controller.symbolOutline.items) { item in
                                if item.isMark {
                                    Text(item.name)
                                        .font(chrome.font(navigatorSize.headerFontSize, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .padding(.leading, 10 + CGFloat(item.level) * 14)
                                        .frame(maxWidth: .infinity, minHeight: chrome.height(navigatorSize.rowHeight), alignment: .leading)
                                        .accessibilityLabel(item.name)
                                } else {
                                    Button {
                                        selectedSymbolID = item.id
                                        controller.chooseDocumentItem(item)
                                    } label: {
                                        HStack(spacing: 6) {
                                            DocumentItemIcon(item: item)
                                                .frame(width: chrome.scaled(navigatorSize.iconSize), height: chrome.scaled(navigatorSize.iconSize))
                                            Text(item.name)
                                                .font(chrome.font(navigatorSize.fontSize))
                                                .lineLimit(1)
                                            Spacer(minLength: 0)
                                        }
                                        .padding(.leading, 10 + CGFloat(item.level) * 14)
                                        .frame(maxWidth: .infinity, minHeight: chrome.height(navigatorSize.rowHeight))
                                        .sidebarRowSelection(isSelected: selectedSymbolID == item.id)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(item.name)
                                    .accessibilityAddTraits(selectedSymbolID == item.id ? [.isButton, .isSelected] : .isButton)
                                }
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                    }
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
    @AppStorage(NavigatorSize.storageKey) private var sidebarFontSize: Double = NavigatorSize.defaultSize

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
                                Rectangle().fill(Color(nsColor: .separatorColor)).frame(height: 1).padding(.horizontal, 8)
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
        case .references(let model): ReferencesSection(model: model, controller: controller, selection: .constant(nil), fontSize: sidebarFontSize)
        case .quickHelp(let model): QuickHelpSection(model: model)
        }
    }
}
