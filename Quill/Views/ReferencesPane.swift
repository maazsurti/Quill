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

    var displayProductType: String {
        switch productType {
        case "com.apple.product-type.application": "App"
        case "com.apple.product-type.application.on-demand-install-capable": "App Clip"
        case "com.apple.product-type.application.watchapp2": "Watch App"
        case "com.apple.product-type.framework": "Framework"
        case "com.apple.product-type.framework.static": "Static Framework"
        case "com.apple.product-type.library.static": "Static Library"
        case "com.apple.product-type.library.dynamic": "Dynamic Library"
        case "com.apple.product-type.bundle.unit-test": "Unit Tests"
        case "com.apple.product-type.bundle.ui-testing": "UI Tests"
        case "com.apple.product-type.tool": "CLI Tool"
        case "com.apple.product-type.app-extension": "App Extension"
        case "com.apple.product-type.extensionkit-extension": "Extension"
        case "com.apple.product-type.bundle": "Bundle"
        case "com.apple.product-type.xpc-service": "XPC Service"
        default:
            productType.split(separator: ".").last.map { String($0).capitalized } ?? ""
        }
    }

    var systemImage: String {
        switch productType {
        case "com.apple.product-type.application", "com.apple.product-type.application.on-demand-install-capable", "com.apple.product-type.application.watchapp2":
            "app.dashed"
        case "com.apple.product-type.framework", "com.apple.product-type.framework.static", "com.apple.product-type.library.static", "com.apple.product-type.library.dynamic":
            "shippingbox"
        case "com.apple.product-type.bundle.unit-test", "com.apple.product-type.bundle.ui-testing":
            "checkmark.shield"
        case "com.apple.product-type.tool":
            "terminal"
        case "com.apple.product-type.app-extension", "com.apple.product-type.extensionkit-extension":
            "puzzlepiece.extension"
        default:
            "cube"
        }
    }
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
    case quickHelp(QuickHelpModel)

    enum Kind: String, Hashable, CaseIterable {
        case quickHelp, identity, targetMembership, textSettings
        var title: String {
            switch self {
            case .identity: "Identity"
            case .targetMembership: "Target Membership"
            case .textSettings: "Text Settings"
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
        if controller.quickHelp.isActive || controller.quickHelp.phase == .failed {
            result.append(.quickHelp(controller.quickHelp))
        }
        if let url, let info = identity(for: url) {
            result.append(.identity(info))
        }
        if let url, isSource(url), !targets.isEmpty {
            result.append(.targetMembership(targets))
        }
        if let document, document.isReadable {
            result.append(.textSettings(textSettings(for: document.text)))
        }
        return result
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
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    @State private var isHovered = false

    private var navigatorSize: NavigatorSize {
        NavigatorSize(fontSize: NavigatorSize.clamp(sidebarFontSize))
    }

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
                        .font(chrome.font(max(9, navigatorSize.headerFontSize - 1), weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .animation(.easeOut(duration: 0.14), value: expanded)
                        .frame(width: chrome.scaled(12))
                    Text(section.kind.title)
                        .font(chrome.font(navigatorSize.fontSize, weight: .semibold))
                        .foregroundStyle(.primary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .frame(minHeight: chrome.height(28))
                .background(isHovered ? Color.primary.opacity(0.04) : Color.clear)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { isHovered = $0 }
            .accessibilityLabel(section.kind.title)
            .accessibilityIdentifier("inspector.section.\(section.kind.rawValue)")
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            if expanded {
                content
                    .padding(.horizontal, 12)
                    .padding(.top, 2)
                    .padding(.bottom, 10)
            }
        }
    }
}

private struct InspectorGridLabel: View {
    let text: String
    @AppStorage(NavigatorSize.storageKey) private var sidebarFontSize: Double = NavigatorSize.defaultSize
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var navigatorSize: NavigatorSize {
        NavigatorSize(fontSize: NavigatorSize.clamp(sidebarFontSize))
    }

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
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var navigatorSize: NavigatorSize {
        NavigatorSize(fontSize: NavigatorSize.clamp(sidebarFontSize))
    }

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
    @AppStorage(NavigatorSize.storageKey) private var sidebarFontSize: Double = NavigatorSize.defaultSize
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    @State private var copiedPath = false

    private var navigatorSize: NavigatorSize {
        NavigatorSize(fontSize: NavigatorSize.clamp(sidebarFontSize))
    }

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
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
                    gitStatusValue
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    private var pathValue: some View {
        HStack(spacing: 4) {
            Text(info.path)
                .font(chrome.font(navigatorSize.fontSize))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .help(info.path)
                .layoutPriority(1)
            Spacer(minLength: 2)
            Button {
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.setString(info.path, forType: .string)
                copiedPath = true
                Task {
                    try? await Task.sleep(for: .seconds(1.2))
                    copiedPath = false
                }
            } label: {
                Image(systemName: copiedPath ? "checkmark" : "doc.on.doc")
                    .font(chrome.font(max(10, navigatorSize.headerFontSize)))
                    .foregroundStyle(copiedPath ? Color.green : Color.secondary)
            }
            .buttonStyle(.plain)
            .help("Copy Path")
            .accessibilityLabel("Copy Path")
            .accessibilityIdentifier("inspector.path.copy")
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: info.path)])
            } label: {
                Image(systemName: "arrow.up.forward.square")
                    .font(chrome.font(navigatorSize.headerFontSize + 1))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Reveal in Finder")
            .accessibilityLabel("Reveal in Finder")
            .accessibilityIdentifier("inspector.path.reveal")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var gitStatusValue: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(gitStatusColor)
                .frame(width: 7, height: 7)
            Text(info.gitStatus)
                .font(chrome.font(navigatorSize.fontSize))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .textSelection(.enabled)
                .help(info.gitStatus)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var gitStatusColor: Color {
        switch info.gitStatus {
        case "Modified", "Renamed": .orange
        case "Added", "Untracked": .green
        case "Deleted", "Conflicted": .red
        default: Color.secondary.opacity(0.45)
        }
    }
}

struct TargetMembershipSection: View {
    @AppStorage(NavigatorSize.storageKey) private var sidebarFontSize: Double = NavigatorSize.defaultSize
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var navigatorSize: NavigatorSize {
        NavigatorSize(fontSize: NavigatorSize.clamp(sidebarFontSize))
    }

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    let targets: [TargetMembership]

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(targets) { target in
                HStack(spacing: 8) {
                    Image(systemName: target.systemImage)
                        .font(chrome.font(navigatorSize.headerFontSize))
                        .foregroundStyle(.secondary)
                        .frame(width: chrome.scaled(16))
                    Text(target.name)
                        .font(chrome.font(navigatorSize.fontSize))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(target.name)
                    Spacer(minLength: 4)
                    if !target.displayProductType.isEmpty {
                        Text(target.displayProductType)
                            .font(chrome.font(max(10, navigatorSize.headerFontSize), weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.primary.opacity(0.06)))
                            .lineLimit(1)
                            .help(target.productType)
                    }
                }
                .frame(minHeight: chrome.height(navigatorSize.rowHeight))
                .textSelection(.enabled)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(target.name)
                .accessibilityValue(target.displayProductType)
                .accessibilityIdentifier("inspector.target.\(target.name)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct TextSettingsSection: View {
    let settings: TextSettings

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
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
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var navigatorSize: NavigatorSize {
        NavigatorSize(fontSize: NavigatorSize.clamp(sidebarFontSize))
    }

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    let model: QuickHelpModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch model.phase {
            case .idle:
                Text("No quick help available.")
                    .font(chrome.font(navigatorSize.fontSize))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: chrome.height(24), alignment: .leading)
            case .failed:
                HStack {
                    Text("Couldn’t load quick help.")
                        .font(chrome.font(navigatorSize.fontSize))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button("Try Again") { model.retry() }
                        .controlSize(.small)
                        .accessibilityLabel("Try Again")
                }
                .frame(minHeight: chrome.height(24))
            case .loading:
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Loading…")
                        .font(chrome.font(navigatorSize.fontSize))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: chrome.height(24), alignment: .leading)
            case .content(let markdown):
                ZStack(alignment: .topTrailing) {
                    QuickHelpBlockView(markdown: markdown)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .padding(.trailing, 18)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.04)))
                        .accessibilityIdentifier("inspector.quickHelp.content")
                    Button {
                        model.clear()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 18, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(6)
                    .help("Dismiss Quick Help")
                    .accessibilityLabel("Dismiss Quick Help")
                }
            }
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
        VStack(alignment: .leading, spacing: 2) {
            ForEach(model.groups) { group in
                ReferenceGroupView(group: group, size: size, selection: selection) { reference in
                    selection = reference.id
                    controller.openDocument(at: reference.url, line: reference.line, column: reference.column, length: reference.length)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("references.section")
    }
}

private struct ReferenceGroupView: View {
    let group: ReferencesModel.Group
    let size: NavigatorSize
    let selection: String?
    let open: (ReferencesModel.Reference) -> Void
    @State private var expanded = true
    @State private var isHovered = false
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    private var fileName: String {
        (group.relativePath as NSString).lastPathComponent
    }

    private var folderPath: String? {
        let dir = (group.relativePath as NSString).deletingLastPathComponent
        return dir.isEmpty || dir == "." ? nil : dir
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                expanded.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(chrome.font(max(9, size.headerFontSize - 1), weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .animation(.easeOut(duration: 0.14), value: expanded)
                        .frame(width: chrome.scaled(12))
                    FileIconView(spec: FileIcon.spec(for: group.url, isDirectory: false), size: size.fontSize * chrome.scale)
                        .frame(width: chrome.scaled(size.iconSize), height: chrome.scaled(size.iconSize))
                    VStack(alignment: .leading, spacing: 0) {
                        Text(fileName)
                            .font(chrome.font(size.fontSize, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if let folderPath {
                            Text(folderPath)
                                .font(chrome.font(max(9, size.headerFontSize - 1)))
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                                .truncationMode(.head)
                        }
                    }
                    Spacer(minLength: 4)
                    Text("\(group.references.count)")
                        .font(chrome.font(max(10, size.headerFontSize), weight: .medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, folderPath == nil ? 0 : 2)
                .frame(minHeight: chrome.height(size.rowHeight + 2))
                .background(isHovered ? Color.primary.opacity(0.04) : Color.clear)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { isHovered = $0 }
            .help(group.url.path)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(fileName)
            .accessibilityValue("\(group.references.count) \(group.references.count == 1 ? "reference" : "references")")
            .accessibilityIdentifier("references.file.\(group.relativePath)")

            if expanded {
                ForEach(group.references) { reference in
                    ReferenceRow(reference: reference, size: size, isSelected: selection == reference.id) {
                        open(reference)
                    }
                }
            }
        }
    }
}

private struct ReferenceRow: View {
    let reference: ReferencesModel.Reference
    let size: NavigatorSize
    let isSelected: Bool
    let open: () -> Void
    @State private var isHovered = false
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("\(reference.line)")
                .font(.system(size: max(10, size.headerFontSize) * chrome.scale, design: .monospaced))
                .foregroundStyle(isSelected ? Color.white.opacity(0.8) : Color.secondary)
                .monospacedDigit()
                .frame(minWidth: chrome.scaled(28), alignment: .trailing)
            preview
                .font(.system(size: max(10, size.fontSize - 1) * chrome.scale, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 2)
            if reference.isDefinition {
                Text("Def")
                    .font(chrome.font(max(9, size.headerFontSize - 1), weight: .semibold))
                    .foregroundStyle(isSelected ? Color.white : Color.accentColor)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(
                        Capsule()
                            .fill(isSelected ? Color.white.opacity(0.22) : Color.accentColor.opacity(0.14))
                    )
                    .layoutPriority(1)
            }
        }
        .padding(.leading, 18)
        .padding(.trailing, 14)
        .frame(minHeight: chrome.height(size.rowHeight))
        .padding(.vertical, 2)
        .sidebarRowSelection(isSelected: isSelected, isHovered: isHovered)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture(perform: open)
        .help(reference.source)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Line \(reference.line), \(reference.source)")
        .accessibilityIdentifier("references.row.\(reference.relativePath).\(reference.line).\(reference.column)")
    }

    private var preview: Text {
        let prefix = reference.prefix.count > 22 ? "…" + String(reference.prefix.suffix(22)) : reference.prefix
        let suffix = reference.suffix.count > 52 ? String(reference.suffix.prefix(52)) + "…" : reference.suffix
        let symbolColor: Color = isSelected ? .white : .accentColor
        let textColor: Color = isSelected ? .white.opacity(0.92) : .primary
        return Text(prefix).foregroundStyle(textColor)
            + Text(reference.symbol).foregroundStyle(symbolColor).fontWeight(.semibold)
            + Text(suffix).foregroundStyle(textColor)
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
            Rectangle()
                .fill(Color(nsColor: .separatorColor).opacity(0.6))
                .frame(height: 1)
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
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    @State private var selectedSymbolID: String?
    @State private var hoveredSymbolID: String?
    @State private var filterText = ""

    private var navigatorSize: NavigatorSize {
        NavigatorSize(fontSize: NavigatorSize.clamp(sidebarFontSize))
    }

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    private var isFiltering: Bool {
        !filterText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private var totalSymbolCount: Int {
        controller.symbolOutline.items.filter { !$0.isMark }.count
    }

    private var filteredItems: [SymbolOutline.Item] {
        let query = filterText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return controller.symbolOutline.items }
        return controller.symbolOutline.items.filter { item in
            !item.isMark && item.name.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        Group {
            if let document = controller.activeDocument, document.isReadable {
                VStack(spacing: 0) {
                    header(document: document)
                    Rectangle()
                        .fill(Color(nsColor: .separatorColor).opacity(0.5))
                        .frame(height: 1)
                    symbolBody(document: document)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if controller.symbolOutline.state == .loaded, !controller.symbolOutline.items.isEmpty {
                        Rectangle()
                            .fill(Color(nsColor: .separatorColor).opacity(0.5))
                            .frame(height: 1)
                        filterBar
                    }
                }
            } else {
                PaneEmptyState(
                    title: "No File Open",
                    systemImage: "list.bullet.indent",
                    message: "Open a file to see its symbols."
                )
                .accessibilityIdentifier("symbols.empty")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: controller.activeDocumentID) {
            guard let document = controller.activeDocument, document.isReadable else { return }
            controller.symbolOutline.load(for: document, service: controller.languageServer)
        }
    }

    private func header(document: OpenDocument) -> some View {
        HStack(spacing: 6) {
            FileIconView(spec: FileIcon.spec(for: document.url, isDirectory: false), size: 14 * chrome.scale)
                .frame(width: chrome.scaled(16), height: chrome.scaled(16))
            Text(document.name)
                .font(chrome.font(navigatorSize.fontSize, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 4)
            if controller.symbolOutline.state == .loaded {
                let matching = filteredItems.filter { !$0.isMark }.count
                let badge = isFiltering
                    ? "\(matching) of \(totalSymbolCount)"
                    : (totalSymbolCount == 1 ? "1 symbol" : "\(totalSymbolCount) symbols")
                Text(badge)
                    .font(chrome.font(max(10, navigatorSize.headerFontSize)))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: chrome.height(30))
    }

    @ViewBuilder
    private func symbolBody(document: OpenDocument) -> some View {
        switch controller.symbolOutline.state {
        case .idle, .loading:
            VStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("Loading Symbols…")
                    .font(chrome.font(navigatorSize.fontSize))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("symbols.loading")
        case .loaded where controller.symbolOutline.items.isEmpty:
            PaneEmptyState(
                title: "No Symbols",
                systemImage: "circle.slash",
                message: document.url.lastPathComponent
            )
            .accessibilityIdentifier("symbols.none")
        case .loaded where filteredItems.isEmpty:
            PaneEmptyState(
                title: "No Matching Symbols",
                systemImage: "line.3.horizontal.decrease",
                message: "Try a different filter."
            )
            .accessibilityIdentifier("symbols.filter.empty")
        case .loaded:
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(filteredItems.enumerated()), id: \.element.id) { index, item in
                        if item.isMark {
                            VStack(alignment: .leading, spacing: 0) {
                                if index > 0 {
                                    Rectangle()
                                        .fill(Color(nsColor: .separatorColor).opacity(0.45))
                                        .frame(height: 1)
                                        .padding(.horizontal, 12)
                                        .padding(.top, 6)
                                        .padding(.bottom, 4)
                                }
                                Text(item.name.uppercased())
                                    .font(chrome.font(max(9, navigatorSize.headerFontSize - 1), weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .padding(.leading, 14 + CGFloat(item.level) * 14)
                                    .padding(.trailing, 14)
                                    .frame(maxWidth: .infinity, minHeight: chrome.height(navigatorSize.rowHeight - 2), alignment: .leading)
                                    .accessibilityLabel(item.name)
                            }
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
                                        .foregroundStyle(selectedSymbolID == item.id ? Color.white : Color.primary)
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                    Spacer(minLength: 4)
                                    if let detail = item.detail, !detail.isEmpty {
                                        Text(detail)
                                            .font(chrome.font(max(10, navigatorSize.headerFontSize)))
                                            .foregroundStyle(selectedSymbolID == item.id ? Color.white.opacity(0.75) : Color.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                    }
                                }
                                .padding(.leading, 14 + CGFloat(item.level) * 14)
                                .padding(.trailing, 14)
                                .frame(maxWidth: .infinity, minHeight: chrome.height(navigatorSize.rowHeight))
                                .sidebarRowSelection(isSelected: selectedSymbolID == item.id, isHovered: hoveredSymbolID == item.id)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .onHover { isHovering in
                                if isHovering {
                                    hoveredSymbolID = item.id
                                } else if hoveredSymbolID == item.id {
                                    hoveredSymbolID = nil
                                }
                            }
                            .accessibilityLabel(item.name)
                            .accessibilityIdentifier("symbols.row.\(item.name)")
                            .accessibilityAddTraits(selectedSymbolID == item.id ? [.isButton, .isSelected] : .isButton)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            .accessibilityIdentifier("symbols.list")
        }
    }

    private var filterBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(chrome.font(navigatorSize.headerFontSize))
                .foregroundStyle(.secondary)
            TextField("Filter symbols", text: $filterText)
                .textFieldStyle(.plain)
                .font(chrome.font(navigatorSize.fontSize))
                .accessibilityIdentifier("symbols.filter")
            if !filterText.isEmpty {
                Button {
                    filterText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(chrome.font(navigatorSize.headerFontSize))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear filter")
            }
        }
        .padding(.horizontal, 10)
        .frame(minHeight: chrome.height(30))
    }
}

private struct ReferencesSidebarPane: View {
    let controller: WorkspaceController
    @AppStorage(NavigatorSize.storageKey) private var sidebarFontSize: Double = NavigatorSize.defaultSize
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize
    @State private var selection: String?

    private var size: NavigatorSize {
        NavigatorSize(fontSize: NavigatorSize.clamp(sidebarFontSize))
    }

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    var body: some View {
        Group {
            if controller.references.phase == .idle {
                if controller.activeDocument?.isReadable == true {
                    PaneEmptyState(
                        title: "Find References",
                        systemImage: "text.magnifyingglass",
                        message: "Place the cursor on a symbol, or press ⌃⇧⌘F."
                    ) {
                        Button("Find at Cursor") {
                            controller.requestFindReferences()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .accessibilityIdentifier("references.findAtCursor")
                    }
                    .accessibilityIdentifier("references.empty")
                } else {
                    PaneEmptyState(
                        title: "No File Open",
                        systemImage: "text.magnifyingglass",
                        message: "Open a file to find symbol references."
                    )
                    .accessibilityIdentifier("references.empty")
                }
            } else {
                VStack(spacing: 0) {
                    headerBar
                    Rectangle()
                        .fill(Color(nsColor: .separatorColor).opacity(0.5))
                        .frame(height: 1)
                    referencesBody
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Image(systemName: controller.references.kindSymbol)
                .font(chrome.font(size.fontSize, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: chrome.scaled(16))
            VStack(alignment: .leading, spacing: 1) {
                Text(controller.references.symbol.isEmpty ? "References" : controller.references.symbol)
                    .font(.system(size: size.fontSize * chrome.scale, weight: .semibold, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(controller.references.phase == .loading ? "Searching…" : controller.references.summary)
                    .font(chrome.font(max(10, size.headerFontSize)))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button {
                controller.requestFindReferences()
            } label: {
                Image(systemName: "scope")
                    .font(chrome.font(size.headerFontSize + 1, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: chrome.scaled(22), height: chrome.scaled(22))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Find references at cursor")
            .accessibilityLabel("Find references at cursor")
            .accessibilityIdentifier("references.findAtCursor")
            Button {
                controller.references.refresh(texts: controller.openDocumentTexts())
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(chrome.font(size.headerFontSize + 1, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: chrome.scaled(22), height: chrome.scaled(22))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Refresh references")
            .accessibilityLabel("Refresh references")
            .accessibilityIdentifier("references.refresh")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private var referencesBody: some View {
        switch controller.references.phase {
        case .idle:
            EmptyView()
        case .loading:
            VStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("Finding references for \"\(controller.references.symbol)\"…")
                    .font(chrome.font(size.fontSize))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .empty:
            PaneEmptyState(
                title: "No References Found",
                systemImage: "text.magnifyingglass",
                message: "No references to \"\(controller.references.symbol)\" were found."
            ) {
                Button("Find at Cursor") {
                    controller.requestFindReferences()
                }
                .controlSize(.small)
                .accessibilityIdentifier("references.findAtCursor")
            }
        case .failed:
            PaneEmptyState(
                title: "Couldn’t Load References",
                systemImage: "exclamationmark.triangle",
                message: "The language server did not return references."
            ) {
                Button("Try Again") {
                    controller.references.refresh(texts: controller.openDocumentTexts())
                }
                .controlSize(.small)
                .accessibilityLabel("Try Again")
            }
        case .results:
            ScrollView {
                ReferencesSection(
                    model: controller.references,
                    controller: controller,
                    selection: $selection,
                    fontSize: sidebarFontSize
                )
                .padding(.vertical, 4)
            }
        }
    }
}

private struct FileInspectorPane: View {
    let controller: WorkspaceController
    @AppStorage(NavigatorSize.storageKey) private var sidebarFontSize: Double = NavigatorSize.defaultSize
    @AppStorage(ChromeText.storageKey) private var chromeFontSize: Double = ChromeText.defaultSize

    private var navigatorSize: NavigatorSize {
        NavigatorSize(fontSize: NavigatorSize.clamp(sidebarFontSize))
    }

    private var chrome: ChromeText {
        ChromeText(fontSize: ChromeText.clamp(chromeFontSize))
    }

    private var sections: [InspectorSection] { controller.inspector.sections(controller: controller) }

    var body: some View {
        Group {
            if let document = controller.activeDocument, !sections.isEmpty {
                VStack(spacing: 0) {
                    fileHeader(document: document)
                    Rectangle()
                        .fill(Color(nsColor: .separatorColor).opacity(0.5))
                        .frame(height: 1)
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(sections) { section in
                                if section.kind != sections.first?.kind {
                                    Rectangle()
                                        .fill(Color(nsColor: .separatorColor).opacity(0.5))
                                        .frame(height: 1)
                                        .padding(.horizontal, 12)
                                }
                                InspectorSectionDisclosure(
                                    section: section,
                                    expanded: controller.inspector.isExpanded(section.kind),
                                    toggle: { controller.inspector.toggle(section.kind) }
                                ) {
                                    sectionBody(section)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            } else {
                PaneEmptyState(
                    title: "Select a File to Inspect",
                    systemImage: "doc.text.magnifyingglass",
                    message: "Open a file to see its details."
                )
                .accessibilityIdentifier("fileInspector.empty")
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

    private func fileHeader(document: OpenDocument) -> some View {
        HStack(spacing: 8) {
            FileIconView(spec: FileIcon.spec(for: document.url, isDirectory: false), size: 20 * chrome.scale)
                .frame(width: chrome.scaled(22), height: chrome.scaled(22))
            VStack(alignment: .leading, spacing: 1) {
                Text(document.name)
                    .font(chrome.font(navigatorSize.fontSize, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                let relative = FileTree.relativePath(from: controller.rootURL, to: document.url)
                Text(relative)
                    .font(chrome.font(max(10, navigatorSize.headerFontSize)))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private func sectionBody(_ section: InspectorSection) -> some View {
        switch section {
        case .identity(let info): IdentitySection(info: info)
        case .targetMembership(let targets): TargetMembershipSection(targets: targets)
        case .textSettings(let settings): TextSettingsSection(settings: settings)
        case .quickHelp(let model): QuickHelpSection(model: model)
        }
    }
}
