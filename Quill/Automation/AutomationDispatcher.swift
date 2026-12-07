#if QUILL_AUTOMATION
import AppKit
import CodeEditSourceEditor
import CodeEditTextView
import Foundation
import LanguageServerProtocol

enum AutomationAction: String, CaseIterable {
    case run = "toolbar.run"
    case stop = "toolbar.stop"
    case toggleNavigator = "navigator.toggle"
    case navigatorFiles = "navigator.files"
    case navigatorIssues = "navigator.issues"
    case navigatorChanges = "navigator.changes"
    case navigatorHistory = "navigator.history"
    case openQuickly = "editor.openQuickly"
}

@_silgen_name("CGWindowListCreateImage")
private func quillWindowImage(
    _ bounds: CGRect,
    _ option: UInt32,
    _ windowID: UInt32,
    _ imageOption: UInt32
) -> Unmanaged<CGImage>?

@MainActor
enum AutomationDispatcher {
    struct Failure: LocalizedError {
        let message: String

        var errorDescription: String? { message }
    }

    static func response(for data: Data) async -> Data {
        do {
            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let command = object["command"] as? String
            else {
                throw Failure(message: "Expected an object with a command name.")
            }
            let arguments = object["arguments"] as? [String: Any] ?? [:]
            let result = try await perform(command, arguments: arguments)
            return try JSONSerialization.data(withJSONObject: ["ok": true, "result": result])
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            let payload: [String: Any] = ["ok": false, "error": message]
            return (try? JSONSerialization.data(withJSONObject: payload)) ?? Data()
        }
    }

    static func perform(_ command: String, arguments: [String: Any]) async throws -> Any {
        switch command {
        case "state":
            return state(try workspace())
        case "open":
            return try await open(requiredString(arguments, "path"))
        case "select-file":
            return try await selectFile(requiredString(arguments, "path"))
        case "goto":
            return try await goTo(
                requiredString(arguments, "path"),
                line: requiredInt(arguments, "line"),
                column: optionalInt(arguments, "column") ?? 1
            )
        case "quick-help":
            return try await quickHelp(
                requiredString(arguments, "path"),
                symbol: requiredString(arguments, "symbol"),
                occurrence: optionalInt(arguments, "occurrence") ?? 1
            )
        case "close-file":
            return try await closeFile(requiredString(arguments, "path"))
        case "definition":
            return try await definition(
                requiredString(arguments, "path"),
                line: requiredInt(arguments, "line"),
                column: optionalInt(arguments, "column") ?? 1
            )
        case "find-references":
            return try await findReferences(
                requiredString(arguments, "path"),
                line: requiredInt(arguments, "line"),
                column: optionalInt(arguments, "column") ?? 1
            )
        case "press":
            return try press(requiredString(arguments, "identifier"))
        case "finder-scope":
            return try finderScope(requiredString(arguments, "scope"), controller: try workspace())
        case "finder-query":
            return try await finderQuery(requiredString(arguments, "query"), controller: try workspace())
        case "toggle-issue":
            return try await toggleIssue(
                requiredString(arguments, "path"),
                line: requiredInt(arguments, "line")
            )
        case "inspect":
            return try await inspect(
                requiredString(arguments, "path"),
                line: optionalInt(arguments, "line"),
                column: optionalInt(arguments, "column") ?? 1,
                offset: optionalInt(arguments, "offset")
            )
        case "screenshot":
            return try screenshot(requiredString(arguments, "out"), controller: try workspace())
        default:
            throw Failure(message: "Unknown command \(command).")
        }
    }

    static func state(_ controller: WorkspaceController) -> [String: Any] {
        let active = controller.activeDocument
        var tabs: [[String: Any]] = []
        for document in controller.documents {
            tabs.append([
                "name": document.name,
                "path": document.url.path,
                "active": document.url == controller.activeDocumentID,
                "dirty": document.isDirty,
                "kind": document.kind == .project ? "project" : "file",
                "readable": document.isReadable,
                "readOnly": document.isReadOnly
            ])
        }

        var cursor: Any = NSNull()
        if let snapshot = controller.editorProbe.snapshot(),
           snapshot.url == active?.url,
           let selection = snapshot.selection,
           selection.location != NSNotFound,
           let active {
            let position = PositionMap.position(
                of: selection.location,
                starts: PositionMap.lineStarts(in: active.text)
            )
            cursor = [
                "line": position.line + 1,
                "column": position.character + 1,
                "offset": selection.location
            ]
        }

        let destination: Any = controller.selectedDestination.map { [
            "id": $0.id,
            "name": $0.name,
            "platform": $0.platform.rawValue
        ] } ?? NSNull()

        var finder: Any = NSNull()
        if controller.isFinderPresented, let model = controller.finder {
            finder = [
                "query": model.query,
                "scope": model.scope.rawValue,
                "scopeEmpty": model.isScopeEmpty,
                "results": model.results.prefix(50).map(\.file.relativePath)
            ]
        }

        return [
            "workspace": controller.rootURL.path,
            "project": controller.container?.url.path ?? controller.projectURL.path,
            "scheme": controller.selectedScheme ?? NSNull(),
            "destination": destination,
            "status": controller.status,
            "building": controller.isBuilding,
            "testing": controller.isTesting,
            "running": controller.isRunning,
            "diagnostics": controller.diagnostics.count,
            "errors": controller.errorCount,
            "warnings": controller.warningCount,
            "tabs": tabs,
            "selectedFile": active?.url.path ?? NSNull(),
            "schemes": controller.schemes,
            "cursor": cursor,
            "finder": finder,
            "navigator": controller.sidebarTab.title.lowercased(),
            "navigatorVisible": controller.isNavigatorVisible,
            "loading": !controller.isLoaded || controller.isLoadingSchemes || controller.isLoadingDestinations
        ]
    }

    static func open(_ path: String) async throws -> [String: Any] {
        let url = fileURL(path)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw Failure(message: "No file or folder at \(url.path).")
        }

        let containerURL: URL
        let fileToSelect: URL?
        if isDirectory.boolValue || ["xcodeproj", "xcworkspace"].contains(url.pathExtension.lowercased()) {
            containerURL = url
            fileToSelect = nil
        } else {
            guard let root = enclosingContainer(for: url) else {
                throw Failure(message: "No Xcode project, workspace or Swift package contains \(url.path).")
            }
            containerURL = root
            fileToSelect = url
        }

        ExternalOpener.shared.open(containerURL)
        guard let controller = await waitForWorkspace(containerURL, timeout: .seconds(20)) else {
            throw Failure(message: "Quill did not open \(containerURL.path).")
        }
        if let fileToSelect {
            controller.openDocument(at: fileToSelect)
            _ = await wait(.seconds(5)) {
                controller.activeDocument?.url.standardizedFileURL == fileToSelect.standardizedFileURL
            }
        }
        _ = await wait(.seconds(20)) {
            controller.selectedScheme != nil || controller.loadError != nil
        }
        return state(controller)
    }

    static func closeFile(_ path: String) async throws -> [String: Any] {
        let url = fileURL(path)
        let controller = try workspace(containing: url)
        guard let document = controller.documents.first(where: { $0.url.standardizedFileURL == url }) else {
            throw Failure(message: "No open tab for \(url.path).")
        }
        controller.requestClose(document)
        return state(controller)
    }

    static func definition(_ path: String, line: Int, column: Int) async throws -> [String: Any] {
        let url = fileURL(path)
        let controller = try workspace(containing: url)
        guard line > 0, column > 0 else {
            throw Failure(message: "line and column must be positive.")
        }
        controller.openDocument(at: url)
        guard await wait(.seconds(10), until: {
            controller.activeDocument?.url.standardizedFileURL == url
                && controller.editorProbe.activeURL == url
        }) else {
            throw Failure(message: "The editor did not show \(url.path).")
        }
        let text = (controller.activeDocument?.text ?? "") as NSString
        guard let offset = EditorDiagnostics.offset(line: line, column: column, in: text) else {
            throw Failure(message: "Line \(line), column \(column) is outside \(url.lastPathComponent).")
        }
        controller.editorProbe.select(NSRange(location: offset, length: 0), in: url)
        _ = await wait(.seconds(2)) {
            controller.editorProbe.snapshot()?.selection?.location == offset
        }
        controller.requestJumpToDefinition()
        var result = state(controller)
        result["line"] = line
        result["column"] = column
        return result
    }

    static func findReferences(_ path: String, line: Int, column: Int) async throws -> [String: Any] {
        let url = fileURL(path)
        let controller = try workspace(containing: url)
        guard line > 0, column > 0 else {
            throw Failure(message: "line and column must be positive.")
        }
        controller.openDocument(at: url)
        guard await wait(.seconds(10), until: {
            controller.activeDocument?.url.standardizedFileURL == url
                && controller.editorProbe.activeURL == url
        }) else {
            throw Failure(message: "The editor did not show \(url.path).")
        }
        let text = (controller.activeDocument?.text ?? "") as NSString
        guard let offset = EditorDiagnostics.offset(line: line, column: column, in: text) else {
            throw Failure(message: "Line \(line), column \(column) is outside \(url.lastPathComponent).")
        }
        controller.editorProbe.select(NSRange(location: offset, length: 0), in: url)
        _ = await wait(.seconds(2)) {
            controller.editorProbe.snapshot()?.selection?.location == offset
        }
        controller.references.clear()
        controller.requestFindReferences()
        _ = await wait(.seconds(10)) {
            controller.references.phase != .idle
        }
        _ = await wait(.seconds(30)) {
            controller.references.phase != .loading
        }
        var result = state(controller)
        result["references"] = referenceSummary(controller.references)
        return result
    }

    static func referenceSummary(_ model: ReferencesModel) -> [String: Any] {
        let phase: String = switch model.phase {
        case .idle: "idle"
        case .loading: "loading"
        case .results: "results"
        case .empty: "empty"
        case .failed: "failed"
        }
        return [
            "phase": phase,
            "symbol": model.symbol,
            "summary": model.summary,
            "groups": model.groups.map { group in
                [
                    "path": group.relativePath,
                    "file": group.url.path,
                    "references": group.references.map { reference in
                        [
                            "line": reference.line,
                            "column": reference.column,
                            "length": reference.length,
                            "source": reference.source,
                            "definition": reference.isDefinition
                        ]
                    }
                ]
            }
        ]
    }

    static func selectFile(_ path: String) async throws -> [String: Any] {
        let url = fileURL(path)
        let controller = try workspace(containing: url)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw Failure(message: "No file at \(url.path).")
        }
        controller.openDocument(at: url)
        _ = await wait(.seconds(10)) {
            controller.activeDocument?.url.standardizedFileURL == url
        }
        return state(controller)
    }

    static func goTo(_ path: String, line: Int, column: Int) async throws -> [String: Any] {
        let url = fileURL(path)
        let controller = try workspace(containing: url)
        guard line > 0, column > 0 else {
            throw Failure(message: "line and column must be positive.")
        }
        controller.openDocument(at: url, line: line, column: column)
        guard await wait(.seconds(10), until: {
            controller.activeDocument?.url.standardizedFileURL == url
                && controller.editorProbe.activeURL == url
        }) else {
            throw Failure(message: "The editor did not show \(url.path).")
        }
        let text = (controller.activeDocument?.text ?? "") as NSString
        if let offset = EditorDiagnostics.offset(line: line, column: column, in: text) {
            controller.editorProbe.select(NSRange(location: offset, length: 0), in: url)
            _ = await wait(.seconds(2)) {
                controller.editorProbe.snapshot()?.selection?.location == offset
            }
        }
        return state(controller)
    }

    static func quickHelp(_ path: String, symbol: String, occurrence: Int) async throws -> [String: Any] {
        let url = fileURL(path)
        let controller = try workspace(containing: url)
        guard occurrence > 0 else {
            throw Failure(message: "occurrence must be positive.")
        }
        controller.openDocument(at: url)
        guard await wait(.seconds(10), until: {
            controller.activeDocument?.url.standardizedFileURL == url
                && controller.editorProbe.activeURL == url
        }) else {
            throw Failure(message: "The editor did not show \(url.path).")
        }
        guard let document = controller.activeDocument else {
            throw Failure(message: "No active document.")
        }

        let pattern = "(?<![A-Za-z0-9_])"
            + NSRegularExpression.escapedPattern(for: symbol)
            + "(?![A-Za-z0-9_])"
        let regex = try NSRegularExpression(pattern: pattern)
        let text = document.text as NSString
        let matches = regex.matches(in: document.text, range: NSRange(location: 0, length: text.length))
        guard occurrence <= matches.count else {
            throw Failure(message: "\(symbol) occurs \(matches.count) time(s) in \(url.lastPathComponent).")
        }
        let range = matches[occurrence - 1].range
        let position = PositionMap.position(
            of: range.location,
            starts: PositionMap.lineStarts(in: document.text)
        )

        QuickHelp.close()
        document.pendingSelection = OpenDocument.PendingSelection(
            token: UUID(),
            line: position.line + 1,
            column: position.character + 1
        )
        _ = controller.editorProbe.select(range, in: url)
        controller.requestQuickHelp()

        let shown = await wait(.seconds(12), until: { QuickHelp.isShown })
        var result = state(controller)
        result["symbol"] = symbol
        result["occurrence"] = occurrence
        result["line"] = position.line + 1
        result["column"] = position.character + 1
        result["quickHelp"] = shown
        return result
    }

    static func inspect(
        _ path: String,
        line: Int?,
        column: Int,
        offset: Int?
    ) async throws -> [String: Any] {
        let url = fileURL(path)
        let controller = try workspace(containing: url)
        controller.openDocument(at: url)
        guard await wait(.seconds(10), until: {
            controller.activeDocument?.url.standardizedFileURL == url
                && controller.editorProbe.activeURL == url
        }) else {
            throw Failure(message: "The editor did not show \(url.path).")
        }
        guard let editor = controller.editorProbe.textViewController,
              let textView = editor.textView,
              let layoutManager = textView.layoutManager,
              let storage = textView.textStorage
        else {
            throw Failure(message: "The editor for \(url.path) is not available.")
        }

        let text = textView.string as NSString
        let resolved: Int
        if let offset {
            guard offset >= 0, offset <= text.length else {
                throw Failure(message: "Offset \(offset) is outside \(url.lastPathComponent).")
            }
            resolved = offset
        } else if let line {
            guard line > 0, column > 0,
                  let computed = EditorDiagnostics.offset(line: line, column: column, in: text)
            else {
                throw Failure(message: "Line \(line), column \(column) is outside \(url.lastPathComponent).")
            }
            resolved = min(computed, text.length)
        } else {
            throw Failure(message: "Pass --line or --offset.")
        }

        let attributeOffset = min(resolved, max(0, text.length - 1))
        let position = PositionMap.position(
            of: resolved,
            starts: PositionMap.lineStarts(in: text as String)
        )
        let storageAttributes = storage.attributes(at: attributeOffset, effectiveRange: nil)
        var drawn: Any = NSNull()
        if text.length > 0,
           let attributes = drawnAttributes(layoutManager, offset: attributeOffset) {
            drawn = attributes
        }

        var banners = bannerFrames(editor, line: position.line + 1)
        if banners.isEmpty, controller.diagnostics.contains(where: { $0.line == position.line + 1 }) {
            _ = await wait(.seconds(2)) {
                !bannerFrames(editor, line: position.line + 1).isEmpty
            }
            banners = bannerFrames(editor, line: position.line + 1)
        }

        return [
            "path": url.path,
            "offset": attributeOffset,
            "line": position.line + 1,
            "column": position.character + 1,
            "editable": textView.isEditable,
            "identities": [
                "controller": identity(editor),
                "textView": identity(textView),
                "layoutManager": identity(layoutManager),
                "textStorage": identity(storage)
            ],
            "storage": describe(storageAttributes as NSDictionary),
            "drawn": drawn,
            "banners": banners
        ]
    }

    static func toggleIssue(_ path: String, line: Int) async throws -> [String: Any] {
        let url = fileURL(path)
        let controller = try workspace(containing: url)
        controller.openDocument(at: url)
        guard await wait(.seconds(10), until: {
            controller.activeDocument?.url.standardizedFileURL == url
                && controller.editorProbe.activeURL == url
        }) else {
            throw Failure(message: "The editor did not show \(url.path).")
        }
        guard let editor = controller.editorProbe.textViewController,
              let overlay = editor.view.subviews.compactMap({ $0 as? DiagnosticOverlayView }).first
        else {
            throw Failure(message: "The issue overlay for \(url.path) is not available.")
        }
        overlay.toggleIssue(line: line)
        return ["line": line, "banners": bannerFrames(editor, line: line)]
    }

    static func bannerFrames(_ editor: TextViewController, line: Int) -> [[String: Any]] {
        var frames: [[String: Any]] = []
        for subview in editor.view.subviews {
            guard let overlay = subview as? DiagnosticOverlayView else { continue }
            overlay.needsLayout = true
            overlay.layoutSubtreeIfNeeded()
            for banner in overlay.frames(forLine: line) {
                frames.append([
                    "label": banner.label,
                    "rows": banner.rows,
                    "expanded": banner.expanded,
                    "frame": [
                        "x": banner.frame.minX,
                        "y": banner.frame.minY,
                        "width": banner.frame.width,
                        "height": banner.frame.height
                    ],
                    "windowFrame": [
                        "x": banner.windowFrame.minX,
                        "y": banner.windowFrame.minY,
                        "width": banner.windowFrame.width,
                        "height": banner.windowFrame.height
                    ]
                ])
            }
        }
        return frames
    }

    static func drawnAttributes(_ layoutManager: TextLayoutManager, offset: Int) -> [String: Any]? {
        guard let linePosition = layoutManager.textLineForOffset(offset) else { return nil }
        let lineRange = linePosition.range
        let local = min(max(offset - lineRange.location, 0), max(0, lineRange.length - 1))
        guard let fragmentPosition = linePosition.data.lineFragments.getLine(atOffset: local) else {
            return nil
        }
        let fragment = fragmentPosition.data
        let fragmentLocal = local - fragmentPosition.range.location
        var contentOffset = 0
        for content in fragment.contents {
            guard fragmentLocal >= contentOffset, fragmentLocal < contentOffset + content.length else {
                contentOffset += content.length
                continue
            }
            guard case .text(let ctLine) = content.data else { return nil }
            let index = CTLineGetStringRange(ctLine).location + fragmentLocal - contentOffset
            for run in CTLineGetGlyphRuns(ctLine) as? [CTRun] ?? [] {
                let range = CTRunGetStringRange(run)
                guard index >= range.location, index < range.location + range.length else { continue }
                return describe(CTRunGetAttributes(run) as NSDictionary)
            }
            return nil
        }
        return nil
    }

    static func describe(_ attributes: NSDictionary) -> [String: Any] {
        var raw: [String: String] = [:]
        var foreground: Any = NSNull()
        var font: Any = NSNull()
        for (key, value) in attributes {
            guard let name = key as? String else { continue }
            raw[name] = String(describing: value)
            if name == "NSColor" || name.localizedCaseInsensitiveContains("foreground") {
                foreground = colorDescription(value)
            }
            if name.localizedCaseInsensitiveContains("font") {
                font = fontDescription(value)
            }
        }
        return [
            "foregroundColor": foreground,
            "font": font,
            "attributes": raw
        ]
    }

    static func colorDescription(_ value: Any) -> String {
        let color: NSColor?
        if let nsColor = value as? NSColor {
            color = nsColor
        } else if CFGetTypeID(value as CFTypeRef) == CGColor.typeID {
            color = NSColor(cgColor: value as! CGColor)
        } else {
            return String(describing: value)
        }
        guard let rgb = color?.usingColorSpace(.sRGB) else {
            return String(describing: value)
        }
        return String(
            format: "#%02X%02X%02X%02X",
            Int((rgb.redComponent * 255).rounded()),
            Int((rgb.greenComponent * 255).rounded()),
            Int((rgb.blueComponent * 255).rounded()),
            Int((rgb.alphaComponent * 255).rounded())
        )
    }

    static func fontDescription(_ value: Any) -> String {
        if let font = value as? NSFont {
            return "\(font.fontName) \(font.pointSize)"
        }
        if CFGetTypeID(value as CFTypeRef) == CTFontGetTypeID() {
            let font = value as! CTFont
            let name = CTFontCopyPostScriptName(font) as String
            return "\(name) \(CTFontGetSize(font))"
        }
        return String(describing: value)
    }

    static func identity(_ object: AnyObject) -> String {
        "\(String(describing: type(of: object))) \(String(describing: ObjectIdentifier(object)))"
    }

    static func windowImage(_ identifier: CGWindowID) -> CGImage? {
        quillWindowImage(
            .null,
            CGWindowListOption.optionIncludingWindow.rawValue,
            identifier,
            CGWindowImageOption.boundsIgnoreFraming.union(.bestResolution).rawValue
        )?.takeRetainedValue()
    }

    static func finderScope(_ value: String, controller: WorkspaceController) throws -> [String: Any] {
        guard let scope = FinderFilterScope(argument: value) else {
            throw Failure(message: "Unknown scope \(value). Use workspace, folder or tabs.")
        }
        guard controller.isFinderPresented, let finder = controller.finder else {
            throw Failure(message: "Open Quickly is not open.")
        }
        finder.scope = scope
        controller.finderFilterScope = scope
        var result = state(controller)
        result["scope"] = scope.rawValue
        return result
    }

    static func finderQuery(_ value: String, controller: WorkspaceController) async throws -> [String: Any] {
        guard controller.isFinderPresented, let finder = controller.finder else {
            throw Failure(message: "Open Quickly is not open.")
        }
        finder.query = value
        await finder.waitForSearch()
        var result = state(controller)
        result["query"] = value
        return result
    }

    static func press(_ identifier: String) throws -> [String: Any] {
        guard let action = AutomationAction(rawValue: identifier) else {
            throw Failure(message: "Unknown action \(identifier).")
        }
        let controller = try workspace()
        switch action {
        case .run:
            controller.startRun()
        case .stop:
            controller.stop()
        case .toggleNavigator:
            controller.toggleNavigator()
        case .navigatorFiles:
            controller.select(sidebar: .files)
        case .navigatorIssues:
            controller.select(sidebar: .issues)
        case .navigatorChanges:
            controller.select(sidebar: .changes)
        case .navigatorHistory:
            controller.select(sidebar: .history)
        case .openQuickly:
            controller.openFinder()
        }
        var result = state(controller)
        result["identifier"] = identifier
        result["pressed"] = true
        return result
    }

    static func screenshot(_ path: String, controller: WorkspaceController) throws -> [String: Any] {
        let output = fileURL(path)
        guard let window = WorkspaceWindows.shared.window(for: controller)
            ?? NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil })
        else {
            throw Failure(message: "The instance has no window to capture.")
        }

        var windows = [window]
        var index = 0
        while index < windows.count {
            if let children = windows[index].childWindows {
                windows.append(contentsOf: children)
            }
            index += 1
        }
        let visible = windows.filter { $0.isVisible && $0.alphaValue > 0 }
        guard let first = visible.first else {
            throw Failure(message: "The instance has no visible window.")
        }
        let union = visible.dropFirst().reduce(first.frame) { $0.union($1.frame) }

        let image = NSImage(size: union.size)
        image.lockFocus()
        NSColor.clear.setFill()
        NSRect(origin: .zero, size: union.size).fill()
        for window in visible {
            let identifier = CGWindowID(window.windowNumber)
            guard let captured = windowImage(identifier) else { continue }
            let frame = window.frame
            let rect = NSRect(
                x: frame.minX - union.minX,
                y: frame.minY - union.minY,
                width: frame.width,
                height: frame.height
            )
            NSImage(cgImage: captured, size: rect.size).draw(in: rect)
        }
        image.unlockFocus()

        guard let tiff = image.tiffRepresentation,
              let representation = NSBitmapImageRep(data: tiff),
              let png = representation.representation(using: .png, properties: [:])
        else {
            throw Failure(message: "Could not encode the screenshot.")
        }
        try FileManager.default.createDirectory(
            at: output.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try png.write(to: output)
        return [
            "path": output.path,
            "width": Int(union.width),
            "height": Int(union.height)
        ]
    }

    static func workspace() throws -> WorkspaceController {
        for window in NSApp.orderedWindows {
            if let controller = WorkspaceWindows.shared.controller(for: window) {
                return controller
            }
        }
        let live = WorkspaceController.liveControllers.allObjects
            .filter { WorkspaceWindows.shared.window(for: $0) != nil }
        guard let controller = live.last else {
            throw Failure(message: "No Quill workspace is open.")
        }
        return controller
    }

    static func workspace(containing url: URL) throws -> WorkspaceController {
        let standardized = url.standardizedFileURL
        let live = WorkspaceController.liveControllers.allObjects
            .filter { WorkspaceWindows.shared.window(for: $0) != nil }
        if let controller = live.first(where: { controller in
            let root = controller.rootURL.standardizedFileURL.path
            return standardized.path == root || standardized.path.hasPrefix(root + "/")
        }) {
            return controller
        }
        guard let controller = live.first else {
            throw Failure(message: "No Quill workspace is open.")
        }
        return controller
    }

    static func waitForWorkspace(_ url: URL, timeout: Duration) async -> WorkspaceController? {
        let target = (try? ProjectLocator.locate(url))?.url.standardizedFileURL ?? url.standardizedFileURL
        let found = await wait(timeout) {
            WorkspaceController.liveControllers.allObjects.contains { controller in
                if let container = controller.container {
                    return container.url.standardizedFileURL == target
                }
                return controller.projectURL.standardizedFileURL == url.standardizedFileURL
            }
        }
        guard found else { return nil }
        return WorkspaceController.liveControllers.allObjects.first { controller in
            if let container = controller.container {
                return container.url.standardizedFileURL == target
            }
            return controller.projectURL.standardizedFileURL == url.standardizedFileURL
        }
    }

    static func wait(_ timeout: Duration, until condition: @MainActor () -> Bool) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while clock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }

    static func enclosingContainer(for url: URL) -> URL? {
        var directory = url.deletingLastPathComponent()
        while directory.path != "/" {
            if (try? ProjectLocator.locate(directory)) != nil {
                return directory
            }
            directory = directory.deletingLastPathComponent()
        }
        return nil
    }

    static func fileURL(_ path: String) -> URL {
        URL(fileURLWithPath: NSString(string: path).expandingTildeInPath).standardizedFileURL
    }

    static func requiredString(_ arguments: [String: Any], _ name: String) throws -> String {
        guard let value = arguments[name] as? String, !value.isEmpty else {
            throw Failure(message: "Missing argument --\(name).")
        }
        return value
    }

    static func requiredInt(_ arguments: [String: Any], _ name: String) throws -> Int {
        guard let value = arguments[name] as? Int else {
            throw Failure(message: "Missing argument --\(name).")
        }
        return value
    }

    static func optionalInt(_ arguments: [String: Any], _ name: String) -> Int? {
        if let value = arguments[name] as? Int { return value }
        if let value = arguments[name] as? Double { return Int(value) }
        if let value = arguments[name] as? String { return Int(value) }
        return nil
    }
}
#endif
