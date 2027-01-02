#if QUILL_AUTOMATION
import AppKit
import CodeEditSourceEditor
import CodeEditTextView
import Foundation
import LanguageServerProtocol
import OpenDeviceHubEngine

enum AutomationAction: CaseIterable {
    case run
    case stop
    case toggleNavigator
    case togglePreview
    case toggleInspector
    case navigatorFiles
    case navigatorIssues
    case navigatorChanges
    case navigatorHistory
    case inspectorSymbols
    case inspectorReferences
    case inspectorFile
    case toolbarInspector
    case openQuickly

    var identifier: String {
        switch self {
        case .run:
            WorkspaceToolbarIdentifier.run.rawValue
        case .stop:
            WorkspaceToolbarIdentifier.stop.rawValue
        case .toggleNavigator:
            WorkspaceToolbarIdentifier.sidebarToggle.rawValue
        case .togglePreview:
            WorkspaceToolbarIdentifier.previewToggle.rawValue
        case .toggleInspector:
            WorkspaceToolbarIdentifier.inspectorToggle.rawValue
        case .navigatorFiles:
            "navigator.files"
        case .navigatorIssues:
            "navigator.issues"
        case .navigatorChanges:
            "navigator.changes"
        case .navigatorHistory:
            "navigator.history"
        case .inspectorSymbols:
            "inspector.symbols"
        case .inspectorReferences:
            "inspector.references"
        case .inspectorFile:
            "inspector.file"
        case .toolbarInspector:
            WorkspaceToolbarIdentifier.inspectorToggle.rawValue
        case .openQuickly:
            "editor.openQuickly"
        }
    }

    init?(identifier: String) {
        guard let action = Self.allCases.first(where: { $0.identifier == identifier }) else { return nil }
        self = action
    }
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
                line: requiredInt(arguments, "line"),
                column: optionalInt(arguments, "column") ?? 1,
                moveAfter: (arguments["move-after"] as? Bool) ?? false
            )
        case "editor-menu-items":
            return try await editorMenu(
                requiredString(arguments, "path"),
                line: requiredInt(arguments, "line"),
                column: optionalInt(arguments, "column") ?? 1,
                title: nil
            )
        case "editor-menu-item":
            guard let menuTitle = arguments["query"] as? String, !menuTitle.isEmpty else {
                throw Failure(message: "editor-menu-item needs --query with the item title.")
            }
            return try await editorMenu(
                requiredString(arguments, "path"),
                line: requiredInt(arguments, "line"),
                column: optionalInt(arguments, "column") ?? 1,
                title: menuTitle
            )
        case "insert-text":
            return try await insertText(
                requiredString(arguments, "path"),
                text: requiredString(arguments, "text")
            )
        case "close-file":
            return try await closeFile(requiredString(arguments, "path"))
        case "hover":
            return try await hover(
                requiredString(arguments, "path"),
                line: requiredInt(arguments, "line"),
                column: optionalInt(arguments, "column") ?? 1,
                command: (arguments["command"] as? Bool) ?? false
            )
        case "command-key":
            return try await commandKey(
                requiredString(arguments, "path"),
                line: requiredInt(arguments, "line"),
                column: optionalInt(arguments, "column") ?? 1,
                action: requiredString(arguments, "action")
            )
        case "hover-state":
            return try await hoverState(
                requiredString(arguments, "path"),
                line: requiredInt(arguments, "line"),
                column: optionalInt(arguments, "column") ?? 1
            )
        case "command-mouse":
            return try await commandMouse(
                requiredString(arguments, "path"),
                line: requiredInt(arguments, "line"),
                column: optionalInt(arguments, "column") ?? 1,
                action: requiredString(arguments, "action")
            )
        case "definition":
            return try await definition(
                requiredString(arguments, "path"),
                line: requiredInt(arguments, "line"),
                column: optionalInt(arguments, "column") ?? 1
            )
        case "command-click":
            return try await commandClick(
                requiredString(arguments, "path"),
                line: requiredInt(arguments, "line"),
                column: optionalInt(arguments, "column") ?? 1
            )
        case "language-server":
            return try await languageServer(action: arguments["action"] as? String ?? "state")
        case "find-references":
            return try await findReferences(
                requiredString(arguments, "path"),
                line: requiredInt(arguments, "line"),
                column: optionalInt(arguments, "column") ?? 1
            )
        case "inspector-state":
            return inspectorState(try workspace())
        case "inspector-select-symbol":
            return try await inspectorSelectSymbol(
                requiredString(arguments, "name"),
                controller: try workspace()
            )
        case "inspector-select-reference":
            return try await inspectorSelectReference(
                index: optionalInt(arguments, "index") ?? 0,
                controller: try workspace()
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
        case "issue-rows":
            return try await issueRows(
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
        case "appearance":
            guard let mode = AppAppearance(rawValue: try requiredString(arguments, "mode")) else {
                throw Failure(message: "Use light, dark or system.")
            }
            mode.apply()
            return ["appearance": mode.rawValue]
        case "window-click":
            let controller = try workspace()
            guard let window = WorkspaceWindows.shared.window(for: controller) else {
                throw Failure(message: "The instance has no window.")
            }
            let contentHeight = window.contentView?.bounds.height ?? window.frame.height
            let point = NSPoint(
                x: CGFloat(try requiredInt(arguments, "x")),
                y: contentHeight - CGFloat(try requiredInt(arguments, "y"))
            )
            let down = NSEvent.mouseEvent(
                with: .leftMouseDown,
                location: point,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: 1
            )
            let up = NSEvent.mouseEvent(
                with: .leftMouseUp,
                location: point,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 1,
                clickCount: 1,
                pressure: 0
            )
            if let down { window.sendEvent(down) }
            if let up {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    window.sendEvent(up)
                }
            }
            return ["x": Int(point.x), "y": Int(point.y)]
        case "window-drag":
            let controller = try workspace()
            guard let window = WorkspaceWindows.shared.window(for: controller) else {
                throw Failure(message: "The instance has no window.")
            }
            let contentHeight = window.contentView?.bounds.height ?? window.frame.height
            let startPoint = NSPoint(
                x: CGFloat(try requiredInt(arguments, "fromX")),
                y: contentHeight - CGFloat(try requiredInt(arguments, "fromY"))
            )
            let endPoint = NSPoint(
                x: CGFloat(try requiredInt(arguments, "toX")),
                y: contentHeight - CGFloat(try requiredInt(arguments, "toY"))
            )
            let steps = max(1, optionalInt(arguments, "steps") ?? 12)
            let initialWidth = Int(controller.previewWidth.rounded())
            if let down = NSEvent.mouseEvent(
                with: .leftMouseDown,
                location: startPoint,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 10,
                clickCount: 1,
                pressure: 1
            ) {
                window.sendEvent(down)
            }
            var samples: [Int] = [initialWidth]
            for index in 1...steps {
                try await Task.sleep(for: .milliseconds(16))
                let fraction = CGFloat(index) / CGFloat(steps)
                let current = NSPoint(
                    x: startPoint.x + (endPoint.x - startPoint.x) * fraction,
                    y: startPoint.y + (endPoint.y - startPoint.y) * fraction
                )
                if let drag = NSEvent.mouseEvent(
                    with: .leftMouseDragged,
                    location: current,
                    modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber,
                    context: nil,
                    eventNumber: 10 + index,
                    clickCount: 1,
                    pressure: 1
                ) {
                    window.sendEvent(drag)
                }
                samples.append(Int(controller.previewWidth.rounded()))
            }
            try await Task.sleep(for: .milliseconds(16))
            if let up = NSEvent.mouseEvent(
                with: .leftMouseUp,
                location: endPoint,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 11 + steps,
                clickCount: 1,
                pressure: 0
            ) {
                window.sendEvent(up)
            }
            return [
                "fromX": Int(startPoint.x),
                "fromY": Int(startPoint.y),
                "toX": Int(endPoint.x),
                "toY": Int(endPoint.y),
                "steps": steps,
                "finalPreviewWidth": Int(controller.previewWidth.rounded()),
                "previewWidthSamples": samples
            ]
        case "window-type":
            let controller = try workspace()
            guard let window = WorkspaceWindows.shared.window(for: controller),
                  let editor = window.firstResponder as? NSTextView
            else {
                throw Failure(message: "No text editor has focus.")
            }
            for character in try requiredString(arguments, "text") {
                guard let event = NSEvent.keyEvent(
                    with: .keyDown,
                    location: .zero,
                    modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber,
                    context: nil,
                    characters: String(character),
                    charactersIgnoringModifiers: String(character),
                    isARepeat: false,
                    keyCode: 0
                ) else { continue }
                NSApp.sendEvent(event)
            }
            editor.delegate?.textDidChange?(Notification(name: NSText.didChangeNotification, object: editor))
            return ["length": editor.string.count]
        case "window-key":
            let controller = try workspace()
            guard let window = WorkspaceWindows.shared.window(for: controller) else {
                throw Failure(message: "The instance has no window.")
            }
            let keyCode = UInt16(try requiredInt(arguments, "keyCode"))
            let command = (arguments["command"] as? Bool) ?? false
            let shift = (arguments["shift"] as? Bool) ?? false
            var modifiers: NSEvent.ModifierFlags = []
            if command { modifiers.insert(.command) }
            if shift { modifiers.insert(.shift) }
            let characters: String
            switch keyCode {
            case 6: characters = shift ? "Z" : "z"
            case 51: characters = "\u{7F}"
            case 117: characters = "\u{F728}"
            case 36: characters = "\r"
            case 53: characters = "\u{1b}"
            default: characters = ""
            }
            let event = NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: modifiers,
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber,
                context: nil,
                characters: characters,
                charactersIgnoringModifiers: characters,
                isARepeat: false,
                keyCode: keyCode
            )
            if let event {
                if command, window.performKeyEquivalent(with: event) {
                    return ["keyCode": Int(keyCode), "command": command, "shift": shift, "handled": true]
                }
                NSApp.sendEvent(event)
            }
            return ["keyCode": Int(keyCode), "command": command, "shift": shift, "handled": false]
        case "navigator-drag":
            let from = try requiredInt(arguments, "from")
            let to = try requiredInt(arguments, "to")
            guard WorkspaceController.SidebarTab.navigatorOrder.indices.contains(from),
                  WorkspaceController.SidebarTab.navigatorOrder.indices.contains(to)
            else {
                throw Failure(message: "Positions must be between 0 and \(WorkspaceController.SidebarTab.navigatorOrder.count - 1).")
            }
            let controller = try workspace()
            controller.dragNavigator(from: from, to: to)
            var result = state(controller)
            result["dragFrom"] = from
            result["dragTo"] = to
            return result
        case "navigator":
            return try navigator(
                action: requiredString(arguments, "action"),
                path: arguments["path"] as? String,
                query: arguments["query"] as? String,
                out: arguments["out"] as? String,
                controller: try workspace()
            )
        case "assets":
            return try await assets(arguments)
        case "assets-ui":
            return try await assetsUI(arguments)
        case "screenshot":
            return try screenshot(requiredString(arguments, "out"), controller: try workspace())
        case "jump-bar":
            return try await jumpBarReport(controller: try workspace())
        case "jump-bar-open-menu":
            return try await jumpBarOpenMenu(
                component: requiredInt(arguments, "component"),
                controller: try workspace()
            )
        case "jump-bar-choose":
            return try await jumpBarChoose(
                component: requiredInt(arguments, "component"),
                title: requiredString(arguments, "title"),
                controller: try workspace()
            )
        case "window-move":
            let controller = try workspace()
            guard let window = WorkspaceWindows.shared.window(for: controller) else {
                throw Failure(message: "The instance has no window.")
            }
            window.setFrameOrigin(NSPoint(x: CGFloat(try requiredInt(arguments, "x")), y: CGFloat(try requiredInt(arguments, "y"))))
            window.orderFront(nil)
            return ["x": Int(window.frame.minX), "y": Int(window.frame.minY), "width": Int(window.frame.width), "height": Int(window.frame.height)]
        case "window-resize":
            let controller = try workspace()
            guard let window = WorkspaceWindows.shared.window(for: controller) else {
                throw Failure(message: "The instance has no window.")
            }
            let width = CGFloat(try requiredInt(arguments, "width"))
            let height = CGFloat(try requiredInt(arguments, "height"))
            var frame = window.frame
            let top = frame.maxY
            frame.size = NSSize(width: width, height: height)
            frame.origin.y = top - height
            window.setFrame(frame, display: true, animate: false)
            _ = await wait(.seconds(2)) {
                abs(controller.windowWidth - width) < 4
            }
            return [
                "width": Int(window.frame.width.rounded()),
                "height": Int(window.frame.height.rounded()),
                "windowWidth": Int(controller.windowWidth.rounded()),
                "statusCompact": controller.isStatusCompact
            ]
        case "slice":
            return try await slice(path: arguments["path"] as? String)
        case "preview-state":
            return previewState(try workspace())
        case "preview-frame":
            let controller = try workspace()
            let enabled = (arguments["enabled"] as? Bool) ?? true
            UserDefaults.standard.set(enabled, forKey: "preview.showDeviceFrame")
            return previewState(controller)
        case "preview-auto-slice":
            let controller = try workspace()
            let enabled = (arguments["enabled"] as? Bool) ?? true
            controller.setAutoSliceEnabled(enabled)
            if enabled {
                _ = await wait(.seconds(30), until: { !controller.isSlicing })
            }
            let recentLogs = controller.logLines.suffix(10).map(\.text).filter { $0.hasPrefix("Slice") }
            return [
                "status": controller.status,
                "summary": controller.slicePreviewSummary ?? NSNull(),
                "previewState": previewState(controller),
                "logs": recentLogs
            ]
        case "preview-pinch":
            return try await previewPinch(arguments, controller: try workspace())
        case "preview-home":
            let controller = try workspace()
            await controller.simulatorStream.goHome()
            try? await Task.sleep(for: .milliseconds(400))
            return previewState(controller)
        case "preview-app-switcher":
            let controller = try workspace()
            await controller.simulatorStream.showAppSwitcher()
            try? await Task.sleep(for: .milliseconds(400))
            return previewState(controller)
        case "preview-button":
            let controller = try workspace()
            let name = try requiredString(arguments, "button").lowercased()
            let hold = optionalInt(arguments, "hold") ?? 80
            let button: HardwareButton
            switch name {
            case "volume-up", "volumeup":
                button = .volumeUp
            case "volume-down", "volumedown":
                button = .volumeDown
            case "power", "lock":
                button = .lock
            case "home":
                button = .home
            default:
                throw Failure(message: "Unknown button \(name). Use volume-up, volume-down, power, lock, or home.")
            }
            await controller.simulatorStream.pressHardwareButton(button, holdMilliseconds: hold)
            try? await Task.sleep(for: .milliseconds(350))
            return previewState(controller)
        case "file-tree-focus-check":
            return try await fileTreeFocusCheck(controller: try workspace())
        case "split-state":
            return splitState(try workspace())
        case "console-state":
            return consoleState(try workspace())
        case "console-append":
            return consoleAppend(
                try requiredString(arguments, "text"),
                source: (arguments["source"] as? String) ?? "app",
                controller: try workspace()
            )
        case "toolbar-state":
            return toolbarState(try workspace())
        case "toolbar-hover-run":
            let controller = try workspace()
            if (arguments["clear"] as? Bool) == true {
                controller.runGroupHoverOverride = nil
            } else {
                controller.runGroupHoverOverride = (arguments["expanded"] as? Bool) ?? true
            }
            return toolbarState(controller)
        case "image-state":
            return try imageState(controller: try workspace())
        case "image-control":
            return try imageControl(arguments, controller: try workspace())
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
                "kind": "file",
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

        var diff: Any = NSNull()
        if case let .workingTree(path) = controller.currentDiffSelection {
            diff = path
        } else if case let .commit(commit) = controller.currentDiffSelection {
            diff = commit.id
        }

        return [
            "diff": diff,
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
            "inspector": controller.inspectorTab.title.lowercased(),
            "inspectorVisible": controller.isInspectorVisible,
            "previewVisible": controller.isPreviewVisible,
            "previewWidth": Int(controller.previewWidth.rounded()),
            "streamState": String(describing: controller.simulatorStream.state),
            "loading": !controller.isLoaded || controller.isLoadingSchemes || controller.isLoadingDestinations,
            "jumpBar": controller.jumpBar.snapshot()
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

    static func insertText(_ path: String, text: String) async throws -> [String: Any] {
        let url = fileURL(path)
        let controller = try workspace(containing: url)
        controller.openDocument(at: url)
        guard await wait(.seconds(10), until: {
            controller.activeDocument?.url.standardizedFileURL == url.standardizedFileURL
                && controller.editorProbe.activeURL?.standardizedFileURL == url.standardizedFileURL
        }) else {
            throw Failure(message: "The editor did not show \(url.path).")
        }
        guard let editor = controller.editorProbe.textViewController,
              let textView = editor.textView else {
            throw Failure(message: "The editor for \(url.path) is not available.")
        }
        let range = textView.selectionManager.textSelections.first?.range
            ?? NSRange(location: 0, length: 0)
        textView.replaceCharacters(in: range, with: text)
        textView.selectionManager.setSelectedRange(
            NSRange(location: range.location + (text as NSString).length, length: 0)
        )
        var result = state(controller)
        result["text"] = textView.string
        return result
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

    static func hover(_ path: String, line: Int, column: Int, command: Bool) async throws -> [String: Any] {
        let started = ContinuousClock.now
        let url = fileURL(path)
        let controller = try workspace(containing: url)
        guard line > 0, column > 0 else {
            throw Failure(message: "line and column must be positive.")
        }
        controller.openDocument(at: url)
        guard await wait(.seconds(10), until: {
            controller.activeDocument?.url.standardizedFileURL == url.standardizedFileURL
                && controller.editorProbe.activeURL?.standardizedFileURL == url.standardizedFileURL
        }) else {
            return hoverResult(controller, source: url, line: line, column: column, started: started, reason: "editor-not-ready")
        }
        let ready = await wait(.seconds(10), until: {
            guard let document = controller.activeDocument, let textView = controller.editorProbe.textViewController?.textView else { return false }
            return textView.string == document.text
        })
        guard ready else {
            return hoverResult(controller, source: url, line: line, column: column, started: started, reason: "editor-text-not-synced")
        }
        let text = (controller.activeDocument?.text ?? "") as NSString
        guard let offset = EditorDiagnostics.offset(line: line, column: column, in: text) else {
            return hoverResult(controller, source: url, line: line, column: column, started: started, reason: "position-outside-file")
        }
        guard let point = editorPoint(controller: controller, url: url, offset: offset) else {
            return hoverResult(controller, source: url, line: line, column: column, started: started, reason: "no-editor-point")
        }
        postMouseMove(point, in: point.window, modifiers: command ? [.command] : [])
        if command {
            _ = await wait(.seconds(30), until: {
                HoverHelp.isCommandHoverVisible || HoverHelp.commandHoverResolvedRange != nil
            })
        }
        return hoverResult(controller, source: url, line: line, column: column, started: started, reason: nil)
    }

    static func hoverResult(
        _ controller: WorkspaceController,
        source: URL,
        line: Int,
        column: Int,
        started: ContinuousClock.Instant,
        reason: String?
    ) -> [String: Any] {
        let elapsed = started.duration(to: .now)
        let components = elapsed.components
        let ms = Int(components.seconds * 1000) + Int(components.attoseconds / 1_000_000_000_000_000)
        var result = state(controller)
        result["sourceFile"] = source.path
        result["requestedLine"] = line
        result["requestedColumn"] = column
        result["elapsedMs"] = ms
        result["commandHover"] = HoverHelp.isCommandHoverVisible
        result["commandHoverResolved"] = HoverHelp.commandHoverResolvedRange != nil
        if let range = HoverHelp.commandHoverRange {
            result["commandHoverRange"] = ["location": range.location, "length": range.length]
        } else {
            result["commandHoverRange"] = NSNull()
        }
        if let rect = HoverHelp.commandHoverRect {
            result["commandHoverRect"] = [
                "x": rect.minX, "y": rect.minY, "width": rect.width, "height": rect.height
            ]
        } else {
            result["commandHoverRect"] = NSNull()
        }
        result["cursor"] = NSCursor.current == NSCursor.pointingHand ? "pointingHand" : "other"
        if let reason {
            result["reason"] = reason
        }
        return result
    }

    static func readyHoverPoint(
        _ path: String, line: Int, column: Int
    ) async throws -> (controller: WorkspaceController, url: URL, point: EditorPoint?, started: ContinuousClock.Instant, reason: String?) {
        let started = ContinuousClock.now
        let url = fileURL(path)
        let controller = try workspace(containing: url)
        guard line > 0, column > 0 else {
            throw Failure(message: "line and column must be positive.")
        }
        controller.openDocument(at: url)
        let active = await wait(.seconds(10), until: {
            controller.activeDocument?.url.standardizedFileURL == url.standardizedFileURL
                && controller.editorProbe.activeURL?.standardizedFileURL == url.standardizedFileURL
        })
        guard active else {
            return (controller, url, nil, started, "editor-not-ready")
        }
        let ready = await wait(.seconds(10), until: {
            guard let document = controller.activeDocument, let textView = controller.editorProbe.textViewController?.textView else { return false }
            return textView.string == document.text
        })
        guard ready else {
            return (controller, url, nil, started, "editor-text-not-synced")
        }
        let text = (controller.activeDocument?.text ?? "") as NSString
        guard let offset = EditorDiagnostics.offset(line: line, column: column, in: text) else {
            return (controller, url, nil, started, "position-outside-file")
        }
        guard let point = editorPoint(controller: controller, url: url, offset: offset) else {
            return (controller, url, nil, started, "no-editor-point")
        }
        return (controller, url, point, started, nil)
    }

    static func commandKey(_ path: String, line: Int, column: Int, action: String) async throws -> [String: Any] {
        guard action == "down" || action == "up" else {
            throw Failure(message: "action must be down or up.")
        }
        let ready = try await readyHoverPoint(path, line: line, column: column)
        guard let point = ready.point else {
            return hoverResult(ready.controller, source: ready.url, line: line, column: column, started: ready.started, reason: ready.reason)
        }
        guard let event = NSEvent.keyEvent(
            with: .flagsChanged,
            location: point.point,
            modifierFlags: action == "down" ? [.command] : [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: point.window.windowNumber,
            context: nil,
            characters: "",
            charactersIgnoringModifiers: "",
            isARepeat: false,
            keyCode: 55
        ) else {
            return hoverResult(ready.controller, source: ready.url, line: line, column: column, started: ready.started, reason: "flags-event-failed")
        }
        NSApp.sendEvent(event)
        if action == "down" {
            _ = await wait(.seconds(30), until: {
                HoverHelp.isCommandHoverVisible || HoverHelp.commandHoverResolvedRange != nil
            })
        }
        return hoverResult(ready.controller, source: ready.url, line: line, column: column, started: ready.started, reason: nil)
    }

    static func hoverState(_ path: String, line: Int, column: Int) async throws -> [String: Any] {
        let ready = try await readyHoverPoint(path, line: line, column: column)
        return hoverResult(ready.controller, source: ready.url, line: line, column: column, started: ready.started, reason: ready.reason)
    }

    static func languageServer(action: String) async throws -> [String: Any] {
        guard action == "refresh" || action == "state" else {
            throw Failure(message: "action must be refresh or state.")
        }
        let controller = try workspace()
        if action == "refresh" {
            controller.languageServer.refreshWorkspace()
        }
        let service = controller.languageServer
        return [
            "action": action,
            "state": String(describing: service.state),
            "serverGeneration": service.serverGeneration,
            "relaunching": service.isRelaunching,
            "serverName": service.serverName ?? NSNull()
        ]
    }

    static func commandMouse(_ path: String, line: Int, column: Int, action: String) async throws -> [String: Any] {
        guard action == "down" || action == "up" else {
            throw Failure(message: "action must be down or up.")
        }
        let ready = try await readyHoverPoint(path, line: line, column: column)
        guard let point = ready.point else {
            return hoverResult(ready.controller, source: ready.url, line: line, column: column, started: ready.started, reason: ready.reason)
        }
        if action == "down" {
            postMouseDown(point, in: point.window, modifiers: [.command])
        } else {
            postMouseUp(point, in: point.window, modifiers: [.command])
        }
        return hoverResult(ready.controller, source: ready.url, line: line, column: column, started: ready.started, reason: nil)
    }

    static func definition(_ path: String, line: Int, column: Int) async throws -> [String: Any] {
        let started = ContinuousClock.now
        let url = fileURL(path)
        let controller = try workspace(containing: url)
        guard line > 0, column > 0 else {
            throw Failure(message: "line and column must be positive.")
        }
        controller.openDocument(at: url)
        guard await wait(.seconds(10), until: {
            controller.activeDocument?.url.standardizedFileURL == url.standardizedFileURL
                && controller.editorProbe.activeURL?.standardizedFileURL == url.standardizedFileURL
        }) else {
            return definitionResult(controller, source: url, line: line, column: column, started: started, reason: "editor-not-ready")
        }
        let ready = await wait(.seconds(10), until: {
            guard let document = controller.activeDocument, let textView = controller.editorProbe.textViewController?.textView else { return false }
            return textView.string == document.text
        })
        guard ready else {
            return definitionResult(controller, source: url, line: line, column: column, started: started, reason: "editor-text-not-synced")
        }
        let text = (controller.activeDocument?.text ?? "") as NSString
        guard let offset = EditorDiagnostics.offset(line: line, column: column, in: text) else {
            return definitionResult(controller, source: url, line: line, column: column, started: started, reason: "position-outside-file")
        }
        guard let point = editorPoint(controller: controller, url: url, offset: offset) else {
            return definitionResult(controller, source: url, line: line, column: column, started: started, reason: "no-editor-point")
        }
        _ = await wait(.seconds(30), until: { controller.languageServer.state == .ready })
        _ = await controller.languageServer.documentSymbols(url: url, timeout: .seconds(20))
        controller.editorProbe.select(NSRange(location: offset, length: 0), in: url)
        let beforeURL = controller.activeDocument?.url.standardizedFileURL
        let beforeOffset = controller.editorProbe.snapshot()?.selection?.location
        let flashBaseline = definitionFlashState(controller)
        postMouseUp(point, in: point.window, modifiers: [.command])
        func didJump() -> Bool {
            let active = controller.activeDocument?.url.standardizedFileURL
            if active != beforeURL { return true }
            guard let selection = controller.editorProbe.snapshot()?.selection?.location else { return false }
            if selection == beforeOffset { return false }
            let lineStart = PositionMap.lineStarts(in: (controller.activeDocument?.text ?? "") as String)
            let selectedLine = PositionMap.position(of: selection, starts: lineStart).line + 1
            return selectedLine != line
        }
        let symbol = !DefinitionController.word(in: text as String, at: offset).isEmpty
        let outcome = await waitForDefinition(
            timeout: symbol ? .seconds(3) : .seconds(1),
            controller: controller,
            didJump: didJump,
            baseline: flashBaseline
        )
        if outcome.jumped {
            await waitForDefinitionSettled(controller)
            let flash = definitionFlashAfterSettle(controller, outcome: outcome, baseline: flashBaseline)
            return definitionResult(
                controller,
                source: url,
                line: line,
                column: column,
                started: started,
                reason: nil,
                flash: flash.occurred ? true : nil,
                flashRange: flash.range,
                staleFlashes: flashBaseline.ranges
            )
        }
        if outcome.flash {
            return definitionResult(
                controller,
                source: url,
                line: line,
                column: column,
                started: started,
                reason: "same-location",
                flash: true,
                flashRange: outcome.flashRange,
                staleFlashes: flashBaseline.ranges
            )
        }
        if symbol, let retry = editorPoint(controller: controller, url: url, offset: offset) {
            postMouseUp(retry, in: retry.window, modifiers: [.command])
            let retryOutcome = await waitForDefinition(
                timeout: .seconds(15),
                controller: controller,
                didJump: didJump,
                baseline: flashBaseline
            )
            if retryOutcome.jumped {
                await waitForDefinitionSettled(controller)
                let flash = definitionFlashAfterSettle(controller, outcome: retryOutcome, baseline: flashBaseline)
                return definitionResult(
                    controller,
                    source: url,
                    line: line,
                    column: column,
                    started: started,
                    reason: nil,
                    flash: flash.occurred ? true : nil,
                    flashRange: flash.range,
                    staleFlashes: flashBaseline.ranges
                )
            }
            if retryOutcome.flash {
                return definitionResult(
                    controller,
                    source: url,
                    line: line,
                    column: column,
                    started: started,
                    reason: "same-location",
                    flash: true,
                    flashRange: retryOutcome.flashRange,
                    staleFlashes: flashBaseline.ranges
                )
            }
        }
        return definitionResult(
            controller,
            source: url,
            line: line,
            column: column,
            started: started,
            reason: "no-navigation",
            staleFlashes: flashBaseline.ranges
        )
    }

    static func commandClick(_ path: String, line: Int, column: Int) async throws -> [String: Any] {
        let url = fileURL(path)
        let controller = try workspace(containing: url)
        guard line > 0, column > 0 else {
            throw Failure(message: "line and column must be positive.")
        }
        controller.openDocument(at: url)
        guard await wait(.seconds(10), until: {
            controller.activeDocument?.url.standardizedFileURL == url.standardizedFileURL
                && controller.editorProbe.activeURL?.standardizedFileURL == url.standardizedFileURL
        }) else {
            return definitionResult(controller, source: url, line: line, column: column, started: .now, reason: "editor-not-ready")
        }
        let ready = await wait(.seconds(10), until: {
            guard let document = controller.activeDocument, let textView = controller.editorProbe.textViewController?.textView else { return false }
            return textView.string == document.text
        })
        guard ready else {
            return definitionResult(controller, source: url, line: line, column: column, started: .now, reason: "editor-text-not-synced")
        }
        let text = (controller.activeDocument?.text ?? "") as NSString
        guard let offset = EditorDiagnostics.offset(line: line, column: column, in: text) else {
            return definitionResult(controller, source: url, line: line, column: column, started: .now, reason: "position-outside-file")
        }
        guard let point = editorPoint(controller: controller, url: url, offset: offset) else {
            return definitionResult(controller, source: url, line: line, column: column, started: .now, reason: "no-editor-point")
        }
        controller.editorProbe.select(NSRange(location: offset, length: 0), in: url)
        let beforeURL = controller.activeDocument?.url.standardizedFileURL
        let beforeOffset = controller.editorProbe.snapshot()?.selection?.location
        let started = ContinuousClock.now
        let flashBaseline = definitionFlashState(controller)
        postMouseClick(point, in: point.window, modifiers: [.command])
        func didJump() -> Bool {
            let active = controller.activeDocument?.url.standardizedFileURL
            if active != beforeURL { return true }
            guard let selection = controller.editorProbe.snapshot()?.selection?.location else { return false }
            if selection == beforeOffset { return false }
            let lineStart = PositionMap.lineStarts(in: (controller.activeDocument?.text ?? "") as String)
            let selectedLine = PositionMap.position(of: selection, starts: lineStart).line + 1
            return selectedLine != line
        }
        let outcome = await waitForDefinition(
            timeout: .seconds(8),
            controller: controller,
            didJump: didJump,
            baseline: flashBaseline
        )
        let reason: String?
        if outcome.jumped {
            await waitForDefinitionSettled(controller)
            reason = nil
        } else if outcome.flash {
            reason = "same-location"
        } else {
            reason = "no-navigation"
        }
        let flash: (occurred: Bool, range: [Int]?)
        if outcome.jumped {
            flash = definitionFlashAfterSettle(controller, outcome: outcome, baseline: flashBaseline)
        } else {
            flash = (outcome.flash, outcome.flashRange)
        }
        let reportedFlash: Bool? = (reason == nil || reason == "same-location") && flash.occurred ? true : nil
        return definitionResult(
            controller,
            source: url,
            line: line,
            column: column,
            started: started,
            reason: reason,
            flash: reportedFlash,
            flashRange: flash.range,
            staleFlashes: flashBaseline.ranges
        )
    }

    struct DefinitionFlashState {
        let generation: Int
        let ranges: Set<[Int]>
    }

    struct DefinitionOutcome {
        let jumped: Bool
        let flash: Bool
        let flashRange: [Int]?
    }

    static func definitionFlashState(_ controller: WorkspaceController) -> DefinitionFlashState {
        DefinitionFlashState(
            generation: controller.editorProbe.definitionFlashGeneration,
            ranges: definitionFlashRanges(controller)
        )
    }

    static func freshDefinitionFlash(
        _ controller: WorkspaceController,
        since baseline: DefinitionFlashState
    ) -> (occurred: Bool, range: [Int]?) {
        let ranges = definitionFlashRanges(controller)
        let freshRanges = ranges.subtracting(baseline.ranges)
        let generation = controller.editorProbe.definitionFlashGeneration
        guard generation != baseline.generation || !freshRanges.isEmpty else {
            return (false, nil)
        }
        return (true, freshRanges.first ?? ranges.first)
    }

    static func definitionFlashAfterSettle(
        _ controller: WorkspaceController,
        outcome: DefinitionOutcome,
        baseline: DefinitionFlashState
    ) -> (occurred: Bool, range: [Int]?) {
        if outcome.flash {
            return (true, outcome.flashRange)
        }
        return freshDefinitionFlash(controller, since: baseline)
    }

    static func waitForDefinition(
        timeout: Duration,
        controller: WorkspaceController,
        didJump: @MainActor () -> Bool,
        baseline: DefinitionFlashState
    ) async -> DefinitionOutcome {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while ContinuousClock.now < deadline {
            let jumped = didJump()
            let flash = freshDefinitionFlash(controller, since: baseline)
            if flash.occurred {
                return DefinitionOutcome(jumped: jumped, flash: true, flashRange: flash.range)
            }
            if jumped {
                return DefinitionOutcome(jumped: true, flash: false, flashRange: nil)
            }
            try? await Task.sleep(for: .milliseconds(25))
        }
        let jumped = didJump()
        let flash = freshDefinitionFlash(controller, since: baseline)
        return DefinitionOutcome(jumped: jumped, flash: flash.occurred, flashRange: flash.range)
    }

    static func waitForDefinitionSettled(_ controller: WorkspaceController) async {
        _ = await wait(.seconds(2), until: {
            guard let document = controller.activeDocument, document.pendingSelection == nil else { return false }
            guard controller.editorProbe.activeURL?.standardizedFileURL == document.url.standardizedFileURL else { return false }
            guard let textView = controller.editorProbe.textViewController?.textView else { return false }
            return textView.string == document.text
        })
    }

    static func definitionFlashRanges(_ controller: WorkspaceController) -> Set<[Int]> {
        let textView = controller.editorProbe.textViewController?.textView
        let flashEmphases = textView?.emphasisManager?.getEmphases(for: DefinitionFlash.emphasisID) ?? []
        return Set(flashEmphases.map { [$0.range.location, $0.range.length] })
    }

    static func definitionResult(
        _ controller: WorkspaceController,
        source: URL,
        line: Int,
        column: Int,
        started: ContinuousClock.Instant,
        reason: String?,
        flash: Bool? = nil,
        flashRange: [Int]? = nil,
        staleFlashes: Set<[Int]> = []
    ) -> [String: Any] {
        let elapsed = started.duration(to: .now)
        let components = elapsed.components
        let ms = Int(components.seconds * 1000) + Int(components.attoseconds / 1_000_000_000_000_000)
        var result = state(controller)
        result["sourceFile"] = source.path
        result["requestedLine"] = line
        result["requestedColumn"] = column
        result["elapsedMs"] = ms
        if let reason {
            result["reason"] = reason
            result["jumped"] = false
        } else {
            result["jumped"] = true
        }
        if let active = controller.activeDocument {
            result["openedDocument"] = active.url.path
            let text = active.text as NSString
            let selection = controller.editorProbe.snapshot()?.selection?.location ?? 0
            let position = PositionMap.position(of: selection, starts: PositionMap.lineStarts(in: active.text))
            result["line"] = position.line + 1
            result["column"] = position.character + 1
        } else {
            result["openedDocument"] = NSNull()
        }
        if reason == nil || reason == "same-location", let textView = controller.editorProbe.textViewController?.textView {
            let flashEmphases = textView.emphasisManager?.getEmphases(for: DefinitionFlash.emphasisID) ?? []
            let freshEmphases = flashEmphases.filter { !staleFlashes.contains([$0.range.location, $0.range.length]) }
            switch flash {
            case .some(true):
                result["flash"] = true
                if let range = flashRange
                    ?? freshEmphases.first.map({ [$0.range.location, $0.range.length] })
                    ?? (staleFlashes.isEmpty ? flashEmphases.first.map({ [$0.range.location, $0.range.length] }) : nil) {
                    result["flashRange"] = range
                }
            case .some(false):
                result["flash"] = false
            case .none:
                result["flash"] = !freshEmphases.isEmpty
                if let first = freshEmphases.first {
                    result["flashRange"] = [first.range.location, first.range.length]
                }
            }
        }
        return result
    }

    struct EditorPoint {
        let point: NSPoint
        let window: NSWindow
        let textView: TextView
    }

    static func editorPoint(controller: WorkspaceController, url: URL, offset: Int) -> EditorPoint? {
        guard let editor = controller.editorProbe.textViewController,
              let textView = editor.textView,
              let window = textView.window else { return nil }
        let text = textView.string as NSString
        let safe = min(max(offset, 0), max(0, text.length - 1))
        textView.scrollToRange(NSRange(location: safe, length: 0), always: true, headroomLines: 3)
        textView.layoutManager.layoutLines()
        guard let rect = textView.layoutManager.rectForOffset(safe) else { return nil }
        let viewPoint = NSPoint(x: max(rect.minX + 2, min(rect.midX, rect.maxX - 2)), y: rect.midY)
        let windowPoint = textView.convert(viewPoint, to: nil)
        return EditorPoint(point: windowPoint, window: window, textView: textView)
    }

    static func postMouseUp(_ point: EditorPoint, in window: NSWindow, modifiers: NSEvent.ModifierFlags) {
        let timestamp = ProcessInfo.processInfo.systemUptime
        guard let up = NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: point.point,
            modifierFlags: modifiers,
            timestamp: timestamp,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 0
        ) else { return }
        NSApp.sendEvent(up)
    }

    static func postMouseDown(_ point: EditorPoint, in window: NSWindow, modifiers: NSEvent.ModifierFlags) {
        let timestamp = ProcessInfo.processInfo.systemUptime
        guard let down = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: point.point,
            modifierFlags: modifiers,
            timestamp: timestamp,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        ) else { return }
        NSApp.sendEvent(down)
    }

    static func postMouseClick(_ point: EditorPoint, in window: NSWindow, modifiers: NSEvent.ModifierFlags) {
        let timestamp = ProcessInfo.processInfo.systemUptime
        guard let down = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: point.point,
            modifierFlags: modifiers,
            timestamp: timestamp,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        ),
        let up = NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: point.point,
            modifierFlags: modifiers,
            timestamp: timestamp + 0.01,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 0
        ) else { return }
        NSApp.sendEvent(down)
        NSApp.sendEvent(up)
    }

    static func postMouseMove(_ point: EditorPoint, in window: NSWindow, modifiers: NSEvent.ModifierFlags) {
        let timestamp = ProcessInfo.processInfo.systemUptime
        guard let move = NSEvent.mouseEvent(
            with: .mouseMoved,
            location: point.point,
            modifierFlags: modifiers,
            timestamp: timestamp,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 0,
            pressure: 0
        ) else { return }
        NSApp.sendEvent(move)
    }

    static func findReferences(_ path: String, line: Int, column: Int) async throws -> [String: Any] {
        let url = fileURL(path)
        let controller = try workspace(containing: url)
        guard line > 0, column > 0 else {
            throw Failure(message: "line and column must be positive.")
        }
        controller.openDocument(at: url)
        guard await wait(.seconds(10), until: {
            controller.activeDocument?.url.standardizedFileURL == url.standardizedFileURL
                && controller.editorProbe.activeURL?.standardizedFileURL == url.standardizedFileURL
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

    static func slice(path: String?) async throws -> [String: Any] {
        let controller: WorkspaceController
        if let path {
            let url = fileURL(path)
            controller = try workspace(containing: url)
            controller.openDocument(at: url)
            _ = await wait(.seconds(5)) {
                controller.activeDocument?.url.standardizedFileURL == url.standardizedFileURL
            }
        } else {
            controller = try workspace()
        }
        controller.sliceActiveFile()
        _ = await wait(.seconds(180)) {
            !controller.isSlicing
        }
        let recentLogs = controller.logLines.suffix(6).map(\.text)
        return [
            "status": controller.status,
            "summary": controller.slicePreviewSummary ?? NSNull(),
            "previewState": previewState(controller),
            "logs": recentLogs
        ]
    }

    static func previewState(_ controller: WorkspaceController) -> [String: Any] {
        let showDeviceFrame = UserDefaults.standard.object(forKey: "preview.showDeviceFrame") as? Bool ?? true
        return [
            "visible": controller.isPreviewVisible,
            "width": Int(controller.previewWidth.rounded()),
            "zoomScale": Double((controller.previewZoomScale * 100).rounded()) / 100,
            "streamState": String(describing: controller.simulatorStream.state),
            "deviceName": controller.simulatorStream.deviceName ?? NSNull(),
            "showDeviceFrame": showDeviceFrame,
            "autoSliceEnabled": controller.isAutoSliceEnabled
        ]
    }

    private static func previewPinch(_ arguments: [String: Any], controller: WorkspaceController) async throws -> [String: Any] {
        guard let window = WorkspaceWindows.shared.window(for: controller),
              let contentView = window.contentView else {
            throw Failure(message: "No workspace window.")
        }
        let reset = (arguments["reset"] as? Bool) ?? false
        if reset {
            controller.previewZoomScale = 1.0
            try? await Task.sleep(for: .milliseconds(60))
        }
        guard let surfaceView = findMetalSurfaceView(in: contentView) else {
            throw Failure(message: "InteractiveMetalSurfaceView not found in preview.")
        }
        let deltaString = arguments["delta"] as? String
        let delta = deltaString.flatMap(Double.init) ?? 0.08
        let steps = (arguments["steps"] as? Int) ?? 6
        let initialZoom = Double((controller.previewZoomScale * 100).rounded()) / 100
        var droppedSteps = 0
        var samples: [Double] = []
        for _ in 0..<max(0, steps) {
            if surfaceView.window == nil {
                droppedSteps += 1
                break
            }
            surfaceView.applyMagnificationDelta(CGFloat(delta))
            try? await Task.sleep(for: .milliseconds(30))
            samples.append(Double((controller.previewZoomScale * 100).rounded()) / 100)
        }
        let currentView = findMetalSurfaceView(in: contentView)
        return [
            "initialZoom": initialZoom,
            "finalZoom": Double((controller.previewZoomScale * 100).rounded()) / 100,
            "sameView": currentView === surfaceView,
            "droppedSteps": droppedSteps,
            "samples": samples,
            "previewState": previewState(controller)
        ]
    }

    private static func findMetalSurfaceView(in view: NSView) -> InteractiveMetalSurfaceView? {
        if let surface = view as? InteractiveMetalSurfaceView {
            return surface
        }
        for subview in view.subviews {
            if let found = findMetalSurfaceView(in: subview) {
                return found
            }
        }
        return nil
    }

    private static func fileTreeFocusCheck(controller: WorkspaceController) async throws -> [String: Any] {
        guard let window = WorkspaceWindows.shared.window(for: controller),
              let contentView = window.contentView else {
            throw Failure(message: "No workspace window.")
        }
        guard let outline = findOutlineView(in: contentView) else {
            throw Failure(message: "File tree outline view not found.")
        }
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
        var minRowAlpha: Double = 1
        var sawPackageLoading = false
        var sawProgressIndicator = false
        for _ in 0..<15 {
            try? await Task.sleep(for: .milliseconds(25))
            if controller.packageDependencies.contains(where: \.isLoading) {
                sawPackageLoading = true
            }
            for row in 0..<outline.numberOfRows {
                if let cell = outline.view(atColumn: 0, row: row, makeIfNecessary: false) {
                    minRowAlpha = min(minRowAlpha, Double(cell.alphaValue))
                }
            }
            if let sidebarRoot = outline.enclosingScrollView?.superview,
               hasVisibleProgressIndicator(in: sidebarRoot) {
                sawProgressIndicator = true
            }
        }
        return [
            "rowCount": outline.numberOfRows,
            "minRowAlpha": (minRowAlpha * 100).rounded() / 100,
            "sawPackageLoading": sawPackageLoading,
            "sawProgressIndicator": sawProgressIndicator
        ]
    }

    private static func findOutlineView(in view: NSView) -> NSOutlineView? {
        if let outline = view as? NSOutlineView {
            return outline
        }
        for subview in view.subviews {
            if let found = findOutlineView(in: subview) {
                return found
            }
        }
        return nil
    }

    private static func hasVisibleProgressIndicator(in view: NSView) -> Bool {
        if let indicator = view as? NSProgressIndicator, !indicator.isHidden, indicator.alphaValue > 0.01 {
            return true
        }
        for subview in view.subviews {
            if hasVisibleProgressIndicator(in: subview) {
                return true
            }
        }
        return false
    }

    static func splitState(_ controller: WorkspaceController) -> [String: Any] {
        guard let window = WorkspaceWindows.shared.window(for: controller),
              let contentView = window.contentView else {
            return ["error": "No window"]
        }
        let windowHeight = contentView.bounds.height
        let windowWidth = contentView.bounds.width
        let toolbarHeight = max(0, window.frame.height - window.contentLayoutRect.maxY)

        var sidebarWidth = 0
        if let outerSplit = findSplitView(in: contentView, vertical: true), outerSplit.arrangedSubviews.count >= 2 {
            let subview = outerSplit.arrangedSubviews[0]
            sidebarWidth = outerSplit.isSubviewCollapsed(subview) ? 0 : Int(subview.frame.width.rounded())
        }

        let previewWidth = controller.isPreviewVisible ? Int(controller.previewWidth.rounded()) : 0
        let inspectorWidth = controller.isInspectorVisible ? Int(controller.inspectorWidth.rounded()) : 0
        let consoleHeight = controller.isConsoleVisible ? Int(controller.consoleHeight.rounded()) : 0
        let editorWidth = max(0, Int(windowWidth.rounded()) - sidebarWidth - previewWidth - inspectorWidth)
        let editorHeight = max(0, Int(windowHeight.rounded()) - consoleHeight - (controller.isConsoleVisible ? 8 : 0))

        let dividerY: Any
        if controller.isConsoleVisible, let handle = findConsoleResizeHandle(in: contentView) {
            let winRect = handle.convert(handle.bounds, to: nil)
            dividerY = Int((window.frame.height - winRect.midY).rounded())
        } else {
            dividerY = NSNull()
        }

        let tabStripTopY: Any
        let tabStripRect: Any
        if let tabStrip = findTabStripView(in: contentView) {
            let winRect = tabStrip.convert(tabStrip.bounds, to: nil)
            let topY = Int((window.frame.height - winRect.maxY).rounded())
            tabStripTopY = topY
            tabStripRect = [
                "x": Int(winRect.minX.rounded()),
                "y": topY,
                "width": Int(winRect.width.rounded()),
                "height": Int(winRect.height.rounded())
            ]
        } else {
            tabStripTopY = NSNull()
            tabStripRect = NSNull()
        }

        let nativeConsole = findConsoleTextView(in: contentView)
        return [
            "windowWidth": Int(windowWidth.rounded()),
            "windowHeight": Int(windowHeight.rounded()),
            "toolbarHeight": Int(toolbarHeight.rounded()),
            "sidebar": [
                "visible": controller.isNavigatorVisible,
                "width": sidebarWidth
            ],
            "editor": [
                "width": editorWidth,
                "height": editorHeight,
                "tabStripTopY": tabStripTopY,
                "tabStripRect": tabStripRect
            ],
            "console": [
                "visible": controller.isConsoleVisible,
                "height": consoleHeight,
                "dividerY": dividerY,
                "nativeTextView": nativeConsole != nil,
                "renderedLength": nativeConsole?.textStorage?.length ?? 0
            ],
            "preview": [
                "visible": controller.isPreviewVisible,
                "width": previewWidth
            ],
            "inspector": [
                "visible": controller.isInspectorVisible,
                "width": inspectorWidth
            ]
        ]
    }

    private static func findConsoleResizeHandle(in view: NSView) -> ConsoleResizeHandleNSView? {
        if let match = view as? ConsoleResizeHandleNSView { return match }
        for subview in view.subviews {
            if let match = findConsoleResizeHandle(in: subview) { return match }
        }
        return nil
    }

    private static func findSplitView(in view: NSView, vertical: Bool) -> NSSplitView? {
        if let split = view as? NSSplitView, split.isVertical == vertical {
            return split
        }
        for subview in view.subviews {
            if let match = findSplitView(in: subview, vertical: vertical) {
                return match
            }
        }
        return nil
    }

    private static func findTabStripView(in view: NSView) -> EditorTabStripNSView? {
        if let match = view as? EditorTabStripNSView { return match }
        for subview in view.subviews {
            if let match = findTabStripView(in: subview) { return match }
        }
        return nil
    }

    static func consoleState(_ controller: WorkspaceController) -> [String: Any] {
        var nativeView: ConsoleNSView?
        if let root = WorkspaceWindows.shared.window(for: controller)?.contentView {
            nativeView = findConsoleTextView(in: root)
        }
        return [
            "visible": controller.isConsoleVisible,
            "bottomTab": controller.bottomTab.title.lowercased(),
            "lineCount": controller.logLines.count,
            "nativeTextView": nativeView != nil,
            "renderedLength": nativeView?.textStorage?.length ?? 0
        ]
    }

    static func consoleAppend(_ text: String, source: String, controller: WorkspaceController) -> [String: Any] {
        let logSource: LogLine.Source = source == "system" ? .system : .app
        controller.logLines.append(LogLine(text: text, source: logSource))
        return consoleState(controller)
    }

    private static func findConsoleTextView(in view: NSView) -> ConsoleNSView? {
        if let match = view as? ConsoleNSView { return match }
        for subview in view.subviews {
            if let match = findConsoleTextView(in: subview) { return match }
        }
        return nil
    }

    static func toolbarState(_ controller: WorkspaceController) -> [String: Any] {
        let isStopPrimary = controller.canStop || !RunningAppsStore.shared.entries.isEmpty
        return [
            "windowWidth": Int(controller.windowWidth.rounded()),
            "statusCompact": controller.isStatusCompact,
            "runGroupHoverOverride": controller.runGroupHoverOverride.map { $0 as Any } ?? NSNull(),
            "runGroupPrimary": isStopPrimary ? "stop" : "play",
            "previewVisible": controller.isPreviewVisible,
            "inspectorVisible": controller.isInspectorVisible
        ]
    }

    static func inspectorState(_ controller: WorkspaceController) -> [String: Any] {
        let symbolState: String = switch controller.symbolOutline.state {
        case .idle: "idle"
        case .loading: "loading"
        case .loaded: "loaded"
        }
        let symbolItems: [[String: Any]] = controller.symbolOutline.items.map { item in
            var entry: [String: Any] = [
                "name": item.name,
                "level": item.level,
                "isMark": item.isMark
            ]
            if let range = item.selectionRange {
                entry["line"] = range.start.line + 1
                entry["column"] = range.start.character + 1
            } else {
                entry["line"] = NSNull()
                entry["column"] = NSNull()
            }
            return entry
        }
        let sections = controller.inspector.sections(controller: controller)
        var identityDict: Any = NSNull()
        var targetsList: [[String: Any]] = []
        var textSettingsDict: Any = NSNull()
        var quickHelpPhase = "idle"
        for section in sections {
            switch section {
            case .identity(let info):
                identityDict = [
                    "path": info.path,
                    "type": info.type,
                    "size": info.size,
                    "modified": info.modified,
                    "gitStatus": info.gitStatus
                ]
            case .targetMembership(let targets):
                targetsList = targets.map {
                    ["name": $0.name, "productType": $0.productType, "displayProductType": $0.displayProductType]
                }
            case .textSettings(let settings):
                textSettingsDict = [
                    "encoding": settings.encoding,
                    "lineEnding": settings.lineEnding,
                    "indentation": settings.indentation,
                    "lineCount": settings.lineCount
                ]
            case .quickHelp(let model):
                quickHelpPhase = switch model.phase {
                case .idle: "idle"
                case .loading: "loading"
                case .content: "content"
                case .failed: "failed"
                }
            }
        }
        return [
            "visible": controller.isInspectorVisible,
            "tab": controller.inspectorTab.title.lowercased(),
            "width": Int(controller.inspectorWidth.rounded()),
            "symbols": [
                "state": symbolState,
                "count": controller.symbolOutline.items.filter { !$0.isMark }.count,
                "items": symbolItems
            ],
            "references": referenceSummary(controller.references),
            "file": [
                "sections": sections.map { $0.kind.rawValue },
                "identity": identityDict,
                "targets": targetsList,
                "textSettings": textSettingsDict,
                "quickHelp": quickHelpPhase
            ]
        ]
    }

    static func inspectorSelectSymbol(_ name: String, controller: WorkspaceController) async throws -> [String: Any] {
        controller.inspectorTab = .symbols
        controller.isInspectorVisible = true
        if let document = controller.activeDocument, document.isReadable, controller.symbolOutline.state == .idle {
            controller.symbolOutline.load(for: document, service: controller.languageServer)
        }
        _ = await wait(.seconds(15)) {
            controller.symbolOutline.state == .loaded
        }
        let candidates = controller.symbolOutline.items.filter { !$0.isMark }
        guard let item = candidates.first(where: { $0.name == name })
            ?? candidates.first(where: { $0.name.hasPrefix(name) })
        else {
            throw Failure(message: "No symbol matching \(name).")
        }
        let targetLine = item.selectionRange.map { $0.start.line + 1 }
        controller.chooseDocumentItem(item)
        if let targetLine {
            _ = await wait(.seconds(3)) {
                guard let snapshot = controller.editorProbe.snapshot(),
                      let selection = snapshot.selection,
                      let active = controller.activeDocument else { return false }
                let pos = PositionMap.position(of: selection.location, starts: PositionMap.lineStarts(in: active.text))
                return pos.line + 1 == targetLine
            }
        }
        var result = state(controller)
        result["selectedSymbol"] = item.name
        result["inspectorState"] = inspectorState(controller)
        return result
    }

    static func inspectorSelectReference(index: Int, controller: WorkspaceController) async throws -> [String: Any] {
        guard controller.references.phase == .results else {
            throw Failure(message: "References are not loaded (phase: \(controller.references.phase)).")
        }
        let flat = controller.references.groups.flatMap(\.references)
        guard flat.indices.contains(index) else {
            throw Failure(message: "Reference index \(index) is out of range (0..<\(flat.count)).")
        }
        let reference = flat[index]
        controller.openDocument(at: reference.url, line: reference.line, column: reference.column, length: reference.length)
        _ = await wait(.seconds(5)) {
            guard controller.activeDocument?.url.standardizedFileURL == reference.url.standardizedFileURL,
                  let snapshot = controller.editorProbe.snapshot(),
                  let selection = snapshot.selection,
                  let active = controller.activeDocument else { return false }
            let pos = PositionMap.position(of: selection.location, starts: PositionMap.lineStarts(in: active.text))
            return pos.line + 1 == reference.line
        }
        var result = state(controller)
        result["selectedReference"] = [
            "path": reference.relativePath,
            "line": reference.line,
            "column": reference.column,
            "symbol": reference.symbol,
            "source": reference.source
        ]
        result["inspectorState"] = inspectorState(controller)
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
            "source": model.source.rawValue,
            "symbol": model.symbol,
            "summary": model.summary,
            "count": model.count,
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
            controller.activeDocument?.url.standardizedFileURL == url.standardizedFileURL
                && controller.editorProbe.activeURL?.standardizedFileURL == url.standardizedFileURL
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

    static func quickHelp(_ path: String, line: Int, column: Int, moveAfter: Bool = false) async throws -> [String: Any] {
        let started = ContinuousClock.now
        let url = fileURL(path)
        let controller = try workspace(containing: url)
        guard line > 0, column > 0 else {
            throw Failure(message: "line and column must be positive.")
        }
        controller.openDocument(at: url)
        guard await wait(.seconds(10), until: {
            controller.activeDocument?.url.standardizedFileURL == url.standardizedFileURL
                && controller.editorProbe.activeURL?.standardizedFileURL == url.standardizedFileURL
        }) else {
            return quickHelpResult(controller, source: url, line: line, column: column, started: started, shown: false, reason: "editor-not-ready")
        }
        let ready = await wait(.seconds(10), until: {
            guard let document = controller.activeDocument, let textView = controller.editorProbe.textViewController?.textView else { return false }
            return textView.string == document.text
        })
        guard ready else {
            return quickHelpResult(controller, source: url, line: line, column: column, started: started, shown: false, reason: "editor-text-not-synced")
        }
        let text = (controller.activeDocument?.text ?? "") as NSString
        guard let offset = EditorDiagnostics.offset(line: line, column: column, in: text) else {
            return quickHelpResult(controller, source: url, line: line, column: column, started: started, shown: false, reason: "position-outside-file")
        }
        guard let point = editorPoint(controller: controller, url: url, offset: offset) else {
            return quickHelpResult(controller, source: url, line: line, column: column, started: started, shown: false, reason: "no-editor-point")
        }
        _ = await wait(.seconds(30), until: { controller.languageServer.state == .ready })
        if !moveAfter {
            _ = await controller.languageServer.hover(
                url: url,
                position: PositionMap.position(of: offset, starts: PositionMap.lineStarts(in: text as String))
            )
        }
        QuickHelp.close()
        QuickHelp.closeHover()
        postMouseMove(point, in: point.window, modifiers: [.option])
        postMouseClick(point, in: point.window, modifiers: [.option])
        if moveAfter {
            let offsetPoint = EditorPoint(
                point: NSPoint(x: point.point.x + 12, y: point.point.y + 4),
                window: point.window,
                textView: point.textView
            )
            try? await Task.sleep(for: .milliseconds(20))
            postMouseMove(offsetPoint, in: point.window, modifiers: [])
            try? await Task.sleep(for: .milliseconds(100))
            postMouseMove(offsetPoint, in: point.window, modifiers: [])
        }
        var shown = await wait(.seconds(moveAfter ? 12 : 3), until: { QuickHelp.isHoverVisible || QuickHelp.isShown })
        if moveAfter, shown {
            let offsetPoint = EditorPoint(
                point: NSPoint(x: point.point.x + 24, y: point.point.y + 8),
                window: point.window,
                textView: point.textView
            )
            postMouseMove(offsetPoint, in: point.window, modifiers: [])
            try? await Task.sleep(for: .milliseconds(50))
            shown = QuickHelp.isHoverVisible || QuickHelp.isShown
        }
        if !shown, !moveAfter, let retry = editorPoint(controller: controller, url: url, offset: offset) {
            QuickHelp.close()
            QuickHelp.closeHover()
            postMouseMove(retry, in: retry.window, modifiers: [.option])
            postMouseClick(retry, in: retry.window, modifiers: [.option])
            shown = await wait(.seconds(20), until: { QuickHelp.isHoverVisible || QuickHelp.isShown })
        }
        let reason = shown ? nil : "no-popover"
        return quickHelpResult(controller, source: url, line: line, column: column, started: started, shown: shown, reason: reason)
    }

    static func quickHelpResult(
        _ controller: WorkspaceController,
        source: URL,
        line: Int,
        column: Int,
        started: ContinuousClock.Instant,
        shown: Bool,
        reason: String?
    ) -> [String: Any] {
        let elapsed = started.duration(to: .now)
        let components = elapsed.components
        let ms = Int(components.seconds * 1000) + Int(components.attoseconds / 1_000_000_000_000_000)
        var result = state(controller)
        result["sourceFile"] = source.path
        result["requestedLine"] = line
        result["requestedColumn"] = column
        result["elapsedMs"] = ms
        result["quickHelp"] = shown
        result["hoverVisible"] = QuickHelp.isHoverVisible
        if let reason {
            result["reason"] = reason
        }
        if let frame = QuickHelp.hoverFrame {
            result["hoverFrame"] = [
                "x": frame.origin.x,
                "y": frame.origin.y,
                "width": frame.size.width,
                "height": frame.size.height
            ]
        } else {
            result["hoverFrame"] = NSNull()
        }
        return result
    }

    static func editorMenu(
        _ path: String,
        line: Int,
        column: Int,
        title: String?
    ) async throws -> [String: Any] {
        let started = ContinuousClock.now
        let url = fileURL(path)
        let controller = try workspace(containing: url)
        guard line > 0, column > 0 else {
            throw Failure(message: "line and column must be positive.")
        }
        controller.openDocument(at: url)
        guard await wait(.seconds(10), until: {
            controller.activeDocument?.url.standardizedFileURL == url.standardizedFileURL
                && controller.editorProbe.activeURL?.standardizedFileURL == url.standardizedFileURL
        }) else {
            throw Failure(message: "The editor did not show \(url.path).")
        }
        let ready = await wait(.seconds(10), until: {
            guard let document = controller.activeDocument, let textView = controller.editorProbe.textViewController?.textView else { return false }
            return textView.string == document.text
        })
        guard ready else {
            throw Failure(message: "The editor text for \(url.lastPathComponent) is not synced.")
        }
        let text = (controller.activeDocument?.text ?? "") as NSString
        guard let offset = EditorDiagnostics.offset(line: line, column: column, in: text) else {
            throw Failure(message: "Line \(line), column \(column) is outside \(url.lastPathComponent).")
        }
        guard let point = editorPoint(controller: controller, url: url, offset: offset) else {
            throw Failure(message: "No editor point at line \(line), column \(column).")
        }
        controller.editorProbe.select(NSRange(location: offset, length: 0), in: url)
        _ = await wait(.seconds(2)) {
            controller.editorProbe.snapshot()?.selection?.location == offset
        }
        if title == "Show Quick Help" {
            _ = await wait(.seconds(30), until: { controller.languageServer.state == .ready })
            _ = await controller.languageServer.hover(
                url: url,
                position: PositionMap.position(of: offset, starts: PositionMap.lineStarts(in: text as String))
            )
        }
        guard let event = NSEvent.mouseEvent(
            with: .rightMouseDown,
            location: point.point,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: point.window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        ), let menu = point.textView.menu(for: event) else {
            throw Failure(message: "The editor has no context menu at line \(line), column \(column).")
        }
        menu.update()
        let items: [[String: Any]] = menu.items.filter { !$0.isSeparatorItem }.map { item in
            [
                "title": item.title,
                "enabled": item.isEnabled,
                "submenu": item.submenu?.items.filter { !$0.isSeparatorItem }.map { $0.title } ?? []
            ]
        }
        let titles = items.compactMap { $0["title"] as? String }
        guard let title else {
            var result = state(controller)
            result["menuItems"] = items
            return result
        }
        guard let item = menu.items.first(where: { $0.title == title }) else {
            throw Failure(message: "No menu item titled \(title). Available: \(titles.joined(separator: ", ")).")
        }
        guard item.isEnabled else {
            throw Failure(message: "Menu item \(title) is disabled. Available: \(titles.joined(separator: ", ")).")
        }
        guard let action = item.action else {
            throw Failure(message: "Menu item \(title) has no action. Available: \(titles.joined(separator: ", ")).")
        }
        if title == "Find References" {
            controller.references.clear()
        }
        NSApp.sendAction(action, to: item.target, from: item)
        switch title {
        case "Show Quick Help":
            let shown = await wait(.seconds(20), until: { QuickHelp.isHoverVisible || QuickHelp.isShown })
            var result = quickHelpResult(controller, source: url, line: line, column: column, started: started, shown: shown, reason: shown ? nil : "no-popover")
            result["menuItems"] = items
            result["invoked"] = title
            return result
        case "Jump to Definition":
            let jumped = await wait(.seconds(15), until: {
                controller.editorProbe.activeURL?.standardizedFileURL != url.standardizedFileURL
                    || controller.editorProbe.snapshot()?.selection?.location != offset
            })
            var result = state(controller)
            result["menuItems"] = items
            result["invoked"] = title
            result["jumped"] = jumped
            return result
        case "Find References":
            _ = await wait(.seconds(10)) {
                controller.references.phase != .idle
            }
            _ = await wait(.seconds(30)) {
                controller.references.phase != .loading
            }
            var result = state(controller)
            result["menuItems"] = items
            result["invoked"] = title
            result["references"] = referenceSummary(controller.references)
            return result
        default:
            try? await Task.sleep(for: .milliseconds(300))
            var result = state(controller)
            result["menuItems"] = items
            result["invoked"] = title
            return result
        }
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
            controller.activeDocument?.url.standardizedFileURL == url.standardizedFileURL
                && controller.editorProbe.activeURL?.standardizedFileURL == url.standardizedFileURL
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
            controller.activeDocument?.url.standardizedFileURL == url.standardizedFileURL
                && controller.editorProbe.activeURL?.standardizedFileURL == url.standardizedFileURL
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

    static func issueRows(_ path: String, line: Int) async throws -> [String: Any] {
        let url = fileURL(path)
        let controller = try workspace(containing: url)
        controller.openDocument(at: url)
        guard await wait(.seconds(10), until: {
            controller.activeDocument?.url.standardizedFileURL == url.standardizedFileURL
                && controller.editorProbe.activeURL?.standardizedFileURL == url.standardizedFileURL
        }) else {
            throw Failure(message: "The editor did not show \(url.path).")
        }
        guard let editor = controller.editorProbe.textViewController,
              let overlay = editor.view.subviews.compactMap({ $0 as? DiagnosticOverlayView }).first
        else {
            throw Failure(message: "The issue overlay for \(url.path) is not available.")
        }
        overlay.needsLayout = true
        overlay.layoutSubtreeIfNeeded()
        let diagnostics = controller.diagnostics
            .filter { $0.fileURL?.standardizedFileURL == url.standardizedFileURL && $0.line == line }
            .map { diagnostic -> [String: Any] in
                [
                    "id": diagnostic.id.uuidString,
                    "severity": severityName(diagnostic.severity),
                    "message": diagnostic.message,
                    "parentID": diagnostic.parentID?.uuidString ?? NSNull(),
                    "excerptCount": diagnostic.excerpt.count,
                    "isFixIt": diagnostic.isFixIt,
                ]
            }
        return [
            "line": line,
            "diagnostics": diagnostics,
            "banners": overlay.issueRows(forLine: line),
        ]
    }

    static func severityName(_ severity: Diagnostic.Severity) -> String {
        switch severity {
        case .error: "error"
        case .warning: "warning"
        case .note: "note"
        }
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
        guard let action = AutomationAction(identifier: identifier) else {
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
        case .togglePreview:
            controller.togglePreview()
        case .toggleInspector:
            controller.toggleInspector()
        case .navigatorFiles:
            controller.select(sidebar: .files)
        case .navigatorIssues:
            controller.select(sidebar: .issues)
        case .navigatorChanges:
            controller.select(sidebar: .changes)
        case .navigatorHistory:
            controller.select(sidebar: .history)
        case .inspectorSymbols:
            controller.inspectorTab = .symbols
            controller.isInspectorVisible = true
        case .inspectorReferences:
            controller.inspectorTab = .references
            controller.isInspectorVisible = true
        case .inspectorFile:
            controller.inspectorTab = .file
            controller.isInspectorVisible = true
        case .toolbarInspector:
            controller.toggleInspector()
        case .openQuickly:
            controller.openFinder()
        }
        var result = state(controller)
        result["identifier"] = identifier
        result["pressed"] = true
        return result
    }

    static var presentedMenu: NSMenu?

    static func navigator(action: String, path: String?, query: String?, out: String?, controller: WorkspaceController) throws -> [String: Any] {
        let navigator = controller.navigator
        var menuItems: [[String: Any]] = []
        let isEmptyTarget = path == "__empty__"
        let url = isEmptyTarget ? nil : path.map(fileURL)
        if let url {
            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            navigator.selectedURL = url
            navigator.selectedIsDirectory = isDirectory
            if let outline = findOutline(in: controller), let window = WorkspaceWindows.shared.window(for: controller) {
                let row = outline.rowIndex(forURL: url)
                if row >= 0 {
                    window.makeFirstResponder(outline)
                    outline.selectRowContext(row)
                }
            }
        }

        switch action {
        case "open": navigator.open()
        case "open-in-new-tab": navigator.openInNewTab()
        case "new-file": navigator.newFile()
        case "new-folder": navigator.newFolder()
        case "rename": navigator.rename()
        case "rename-to":
            guard let target = navigator.renameRequest?.url ?? url, let query else {
                throw Failure(message: "rename-to needs a row and --query.")
            }
            guard navigator.rename(url: target, to: query) != nil else {
                throw Failure(message: "Could not rename \(target.lastPathComponent) to \(query).")
            }
        case "duplicate": navigator.duplicate()
        case "move-to-trash": navigator.moveToTrash()
        case "reveal": navigator.revealInFinder()
        case "show-in-finder": navigator.showInFinder()
        case "copy-path": navigator.copyPath()
        case "copy-name": navigator.copyName()
        case "select": break
        case "filter": navigator.filterText = query ?? ""
        case "expand-all":
            guard let outline = findOutline(in: controller) else {
                throw Failure(message: "The navigator has no file tree.")
            }
            outline.expandItem(nil, expandChildren: true)
        case "context-menu", "context-menu-shot":
            guard let outline = findOutline(in: controller) else {
                throw Failure(message: "The navigator has no file tree.")
            }
            let row = url.map { outline.rowIndex(forURL: $0) } ?? outline.selectedRow
            let menu: NSMenu?
            if isEmptyTarget {
                menu = outline.emptyContextMenu()
            } else if row >= 0 {
                menu = outline.contextMenu(forRow: row)
            } else {
                menu = nil
            }
            guard let menu else {
                throw Failure(message: "No context menu for that row.")
            }
            presentedMenu = menu
            let rect = row >= 0 ? outline.rect(ofRow: row) : outline.bounds
            if action == "context-menu-shot", let out {
                let timer = Timer(timeInterval: 0.7, repeats: false) { _ in
                    MainActor.assumeIsolated {
                        if let live = try? AutomationDispatcher.workspace() {
                            _ = try? AutomationDispatcher.captureScreenshot(out, controller: live)
                        }
                        AutomationDispatcher.presentedMenu?.cancelTracking()
                        AutomationDispatcher.presentedMenu = nil
                    }
                }
                RunLoop.current.add(timer, forMode: .common)
                menu.popUp(positioning: nil, at: NSPoint(x: 40, y: rect.midY), in: outline)
                presentedMenu = nil
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    menu.popUp(positioning: nil, at: NSPoint(x: 40, y: rect.midY), in: outline)
                }
            }
        case "menu-items", "menu-item":
            guard let outline = findOutline(in: controller) else {
                throw Failure(message: "The navigator has no file tree.")
            }
            let menu: NSMenu?
            if isEmptyTarget {
                menu = outline.emptyContextMenu()
            } else {
                let row = url.map { outline.rowIndex(forURL: $0) } ?? outline.selectedRow
                guard row >= 0 else {
                    throw Failure(message: "No context menu for that row.")
                }
                menu = outline.contextMenu(forRow: row)
            }
            guard let menu else {
                throw Failure(message: "No context menu for that row.")
            }
            menuItems = menu.items.filter { !$0.isSeparatorItem }.map { item in
                ["title": item.title, "enabled": item.isEnabled]
            }
            if action == "menu-item" {
                guard let query else {
                    throw Failure(message: "menu-item needs --query with the item title.")
                }
                guard let item = menu.items.first(where: { $0.title == query }) else {
                    throw Failure(message: "No menu item titled \(query).")
                }
                guard item.isEnabled else {
                    throw Failure(message: "Menu item \(query) is disabled.")
                }
                guard let menuAction = item.action else {
                    throw Failure(message: "Menu item \(query) has no action.")
                }
                NSApp.sendAction(menuAction, to: item.target, from: item)
                menuItems.append(["invoked": query, "enabled": item.isEnabled])
            }
        case "dismiss-menu":
            presentedMenu?.cancelTracking()
            presentedMenu = nil
        default:
            throw Failure(message: "Unknown navigator action \(action).")
        }

        var result = state(controller)
        result["navigatorAction"] = action
        result["navigatorSelection"] = navigator.selectedURL?.path ?? NSNull()
        result["navigatorRow"] = findOutline(in: controller)?.selectedRow ?? -1
        result["renameTarget"] = navigator.renameRequest?.url.path ?? NSNull()
        result["renameApplied"] = navigator.renameAppliedToken?.uuidString ?? NSNull()
        result["renameRow"] = navigator.renameRow
        result["clipboard"] = NSPasteboard.general.string(forType: .string) ?? NSNull()
        if action == "menu-items" || action == "menu-item" {
            result["menuItems"] = menuItems
        }
        if let url {
            result["exists"] = FileManager.default.fileExists(atPath: url.path)
        }
        return result
    }


    private static var assetEditors: [String: AssetCatalogEditor] = [:]

    static func assets(_ arguments: [String: Any]) async throws -> [String: Any] {
        let action = try requiredString(arguments, "action")
        let catalogURL = fileURL(try requiredString(arguments, "catalog"))
        let key = catalogURL.path
        let editor: AssetCatalogEditor
        if let cached = assetEditors[key] {
            editor = cached
        } else {
            let opened = try await AssetCatalogEditor.open(url: catalogURL)
            assetEditors[key] = opened
            editor = opened
        }

        func childURL(_ name: String) throws -> URL? {
            guard let raw = arguments[name] as? String, !raw.isEmpty else { return nil }
            if raw.hasPrefix("/") {
                return fileURL(raw)
            }
            return catalogURL.appendingPathComponent(raw).standardizedFileURL
        }
        func requiredChildURL(_ name: String) throws -> URL {
            guard let url = try childURL(name) else {
                throw Failure(message: "Missing argument --\(name).")
            }
            return url
        }
        func optBool(_ name: String) -> Bool {
            (arguments[name] as? Bool) ?? false
        }
        func appearanceMode(_ raw: String) throws -> AssetCatalogEditor.AppearanceMode {
            switch raw {
            case "none": return .none
            case "dark": return .dark
            default: throw Failure(message: "Use none or dark for --appearances.")
            }
        }
        func result(path: URL?, extra: [String: Any] = [:]) -> [String: Any] {
            var value: [String: Any] = [
                "action": action,
                "catalog": key,
                "path": path?.path ?? NSNull(),
                "canUndo": editor.canUndo,
                "canRedo": editor.canRedo,
                "selectedPath": editor.selectedPath ?? NSNull(),
                "tree": editor.treeJSON(),
            ]
            for (extraKey, extraValue) in extra {
                value[extraKey] = extraValue
            }
            return value
        }
        func changeResult(_ change: AssetCatalogEditor.AttributeChange) -> [String: Any] {
            switch change {
            case .applied:
                return ["change": "applied"]
            case let .needsConfirmation(files):
                return ["change": "needsConfirmation", "removedFiles": files.map(\.path)]
            }
        }

        switch action {
        case "tree":
            try await editor.reload()
            return result(path: catalogURL)
        case "create-image":
            let url = try await editor.createImageSet(in: try childURL("parent") ?? catalogURL, name: arguments["name"] as? String)
            return result(path: url)
        case "create-color":
            let url = try await editor.createColorSet(in: try childURL("parent") ?? catalogURL, name: arguments["name"] as? String)
            return result(path: url)
        case "create-folder":
            let url = try await editor.createFolder(in: try childURL("parent") ?? catalogURL, name: arguments["name"] as? String)
            return result(path: url)
        case "rename":
            let url = try await editor.rename(try requiredChildURL("item"), to: try requiredString(arguments, "name"))
            return result(path: url)
        case "delete":
            let item = try requiredChildURL("item")
            try await editor.delete(item)
            return result(path: item)
        case "move":
            let url = try await editor.move(try requiredChildURL("item"), into: try requiredChildURL("destination"))
            return result(path: url)
        case "set-image":
            let file = fileURL(try requiredString(arguments, "file"))
            let rawScale = arguments["scale"] as? String
            let scale = (rawScale == nil || rawScale == "none" || rawScale == "single") ? nil : rawScale
            let slot = AssetImageSlot(idiom: arguments["idiom"] as? String ?? "universal", scale: scale, dark: optBool("dark"))
            let url = try await editor.setImageFile(file, for: slot, in: try requiredChildURL("item"))
            return result(path: url)
        case "clear-image":
            let item = try requiredChildURL("item")
            let rawScale = arguments["scale"] as? String
            let scale = (rawScale == nil || rawScale == "none" || rawScale == "single") ? nil : rawScale
            let slot = AssetImageSlot(idiom: arguments["idiom"] as? String ?? "universal", scale: scale, dark: optBool("dark"))
            try await editor.clearImageSlot(slot, in: item)
            return result(path: item)
        case "set-image-attributes":
            let item = try requiredChildURL("item")
            var extra: [String: Any] = [:]
            if let scales = arguments["scales"] as? String {
                let mode: AssetCatalogEditor.ScalesMode
                switch scales {
                case "individual": mode = .individual
                case "single": mode = .single
                default: throw Failure(message: "Use individual or single for --scales.")
                }
                let change = try await editor.setImageScales(mode, in: item, confirmFileRemoval: optBool("confirm"))
                extra["scales"] = changeResult(change)
            }
            if let appearances = arguments["appearances"] as? String {
                let change = try await editor.setImageAppearances(appearanceMode(appearances), in: item, confirmFileRemoval: optBool("confirm"))
                extra["appearances"] = changeResult(change)
            }
            if let renderAs = arguments["render-as"] as? String {
                let intent: AssetCatalogEditor.RenderIntent
                switch renderAs {
                case "default": intent = .default
                case "original": intent = .original
                case "template": intent = .template
                default: throw Failure(message: "Use default, original or template for --render-as.")
                }
                try await editor.setRenderAs(intent, in: item)
                extra["renderAs"] = "applied"
            }
            if let preserve = arguments["preserve-vector"] as? Bool {
                try await editor.setPreservesVector(preserve, in: item)
                extra["preserveVector"] = "applied"
            }
            return result(path: item, extra: extra)
        case "set-color":
            let item = try requiredChildURL("item")
            let rawHex = try requiredString(arguments, "hex")
            let hex = rawHex.hasPrefix("#") ? String(rawHex.dropFirst()) : rawHex
            guard hex.count == 6, let packed = UInt32(hex, radix: 16) else {
                throw Failure(message: "--hex needs RRGGBB.")
            }
            let alpha = (arguments["alpha"] as? String).flatMap(Double.init) ?? 1
            let value = AssetColorValue(
                red: Double((packed >> 16) & 0xFF) / 255,
                green: Double((packed >> 8) & 0xFF) / 255,
                blue: Double(packed & 0xFF) / 255,
                alpha: alpha,
                colorSpace: arguments["color-space"] as? String ?? "srgb"
            )
            let slot = AssetColorSlot(idiom: arguments["idiom"] as? String ?? "universal", dark: optBool("dark"))
            try await editor.setColor(value, for: slot, in: item)
            return result(path: item)
        case "set-color-appearances":
            let item = try requiredChildURL("item")
            let mode = try appearanceMode(requiredString(arguments, "appearances"))
            try await editor.setColorAppearances(mode, in: item)
            return result(path: item)
        case "set-folder-namespace":
            guard arguments["provides-namespace"] != nil else {
                throw Failure(message: "Missing argument --provides-namespace.")
            }
            let item = try requiredChildURL("item")
            try await editor.setProvidesNamespace(optBool("provides-namespace"), in: item)
            return result(path: item)
        case "undo":
            let name = try await editor.undoLast()
            return result(path: catalogURL, extra: ["undo": name ?? NSNull()])
        case "redo":
            let name = try await editor.redoLast()
            return result(path: catalogURL, extra: ["redo": name ?? NSNull()])
        default:
            throw Failure(message: "Unknown assets action \(action).")
        }
    }
    static func assetsUI(_ arguments: [String: Any]) async throws -> [String: Any] {
        let action = try requiredString(arguments, "action")
        let catalogURL = fileURL(try requiredString(arguments, "catalog"))
        guard let session = AssetCatalogUIRegistry.shared.session(for: catalogURL) else {
            throw Failure(message: "No asset catalog view is open for \(catalogURL.path). Open the catalog in Quill first.")
        }
        guard session.editor != nil else {
            throw Failure(message: "The asset catalog view for \(catalogURL.path) is still opening.")
        }
        func childURL(_ name: String) throws -> URL? {
            guard let raw = arguments[name] as? String, !raw.isEmpty else { return nil }
            if raw.hasPrefix("/") {
                return fileURL(raw)
            }
            return catalogURL.appendingPathComponent(raw).standardizedFileURL
        }
        func requiredChildURL(_ name: String) throws -> URL {
            guard let url = try childURL(name) else {
                throw Failure(message: "Missing argument --\(name).")
            }
            return url
        }
        func optBool(_ name: String) -> Bool {
            (arguments[name] as? Bool) ?? false
        }
        func imageSlot() -> AssetImageSlot {
            let rawScale = arguments["scale"] as? String
            let scale = (rawScale == nil || rawScale == "none" || rawScale == "single") ? nil : rawScale
            return AssetImageSlot(idiom: arguments["idiom"] as? String ?? "universal", scale: scale, dark: optBool("dark"))
        }
        func createKind() throws -> AssetCatalogCreateKind {
            switch try requiredString(arguments, "kind") {
            case "image": return .image
            case "color": return .color
            case "folder": return .folder
            default: throw Failure(message: "Use image, color or folder for --kind.")
            }
        }
        func appearanceMode(_ raw: String) throws -> AssetCatalogEditor.AppearanceMode {
            switch raw {
            case "none": return .none
            case "dark": return .dark
            default: throw Failure(message: "Use none or dark for --appearances.")
            }
        }
        func changeResult(_ change: AssetCatalogEditor.AttributeChange?) -> [String: Any] {
            switch change {
            case .applied:
                return ["change": "applied"]
            case let .needsConfirmation(files):
                return ["change": "needsConfirmation", "removedFiles": files.map(\.path)]
            case nil:
                return ["change": "error"]
            }
        }
        func state(extra: [String: Any] = [:]) -> [String: Any] {
            var value = session.stateJSON()
            value["action"] = action
            for (key, extraValue) in extra {
                value[key] = extraValue
            }
            return value
        }

        switch action {
        case "state":
            return state()
        case "select":
            session.select(path: try requiredChildURL("item").path)
            return state()
        case "filter":
            session.filter = arguments["query"] as? String ?? ""
            return state()
        case "plus":
            await session.createViaPlus(kind: try createKind())
            return state()
        case "create-in":
            await session.createInFolder(try requiredChildURL("item"), kind: try createKind())
            return state()
        case "rename-begin":
            session.beginRename(try requiredChildURL("item"))
            return state()
        case "rename-commit":
            if let name = arguments["name"] as? String {
                session.renameText = name
            }
            await session.commitListRename()
            return state()
        case "rename-cancel":
            session.cancelRename()
            return state()
        case "name-commit":
            if let name = arguments["name"] as? String {
                session.nameDraft = name
            }
            await session.commitNameDraft()
            return state()
        case "delete":
            await session.deleteItem(try requiredChildURL("item"))
            return state()
        case "move":
            let moved = await session.moveItem(try requiredChildURL("item"), into: try requiredChildURL("destination"))
            return state(extra: ["moved": moved])
        case "show-in-finder":
            session.showInFinder(try requiredChildURL("item"))
            return state()
        case "select-well":
            let wellItem = try requiredChildURL("item")
            session.select(path: wellItem.path)
            session.selectWell(imageSlot())
            return state()
        case "drop-image":
            let file = fileURL(try requiredString(arguments, "file"))
            await session.dropImage(file, slot: imageSlot(), in: try requiredChildURL("item"))
            return state()
        case "clear-well":
            await session.clearWell(slot: imageSlot(), in: try requiredChildURL("item"))
            return state()
        case "open-color-well":
            let colorItem = try requiredChildURL("item")
            session.select(path: colorItem.path)
            let slot = AssetColorSlot(idiom: arguments["idiom"] as? String ?? "universal", dark: optBool("dark"))
            session.openColorWell(slot: slot, in: colorItem)
            return state()
        case "close-color-well":
            session.closeColorPanel()
            return state()
        case "set-color-well":
            let colorItem = try requiredChildURL("item")
            let rawHex = try requiredString(arguments, "hex")
            let hex = rawHex.hasPrefix("#") ? String(rawHex.dropFirst()) : rawHex
            guard hex.count == 6, let packed = UInt32(hex, radix: 16) else {
                throw Failure(message: "--hex needs RRGGBB.")
            }
            let alpha = (arguments["alpha"] as? String).flatMap(Double.init) ?? 1
            let value = AssetColorValue(
                red: Double((packed >> 16) & 0xFF) / 255,
                green: Double((packed >> 8) & 0xFF) / 255,
                blue: Double(packed & 0xFF) / 255,
                alpha: alpha,
                colorSpace: arguments["color-space"] as? String ?? "srgb"
            )
            let slot = AssetColorSlot(idiom: arguments["idiom"] as? String ?? "universal", dark: optBool("dark"))
            await session.applyColor(value, slot: slot, in: colorItem)
            return state()
        case "set-color-space":
            await session.applyColorSpace(try requiredString(arguments, "color-space"), in: try requiredChildURL("item"))
            return state()
        case "set-scales":
            let item = try requiredChildURL("item")
            let mode: AssetCatalogEditor.ScalesMode
            switch try requiredString(arguments, "scales") {
            case "individual": mode = .individual
            case "single": mode = .single
            default: throw Failure(message: "Use individual or single for --scales.")
            }
            let change = await session.applyScales(mode, in: item, confirm: optBool("confirm"))
            return state(extra: ["scales": changeResult(change)])
        case "set-appearances":
            let item = try requiredChildURL("item")
            let mode = try appearanceMode(requiredString(arguments, "appearances"))
            let change = await session.applyImageAppearances(mode, in: item, confirm: optBool("confirm"))
            return state(extra: ["appearances": changeResult(change)])
        case "set-render-as":
            let intent: AssetCatalogEditor.RenderIntent
            switch try requiredString(arguments, "render-as") {
            case "default": intent = .default
            case "original": intent = .original
            case "template": intent = .template
            default: throw Failure(message: "Use default, original or template for --render-as.")
            }
            await session.applyRenderAs(intent, in: try requiredChildURL("item"))
            return state()
        case "set-preserve-vector":
            guard arguments["preserve-vector"] != nil else {
                throw Failure(message: "Missing argument --preserve-vector.")
            }
            await session.applyPreservesVector(optBool("preserve-vector"), in: try requiredChildURL("item"))
            return state()
        case "set-color-appearances":
            let mode = try appearanceMode(requiredString(arguments, "appearances"))
            await session.applyColorAppearances(mode, in: try requiredChildURL("item"))
            return state()
        case "set-folder-namespace":
            guard arguments["provides-namespace"] != nil else {
                throw Failure(message: "Missing argument --provides-namespace.")
            }
            await session.applyProvidesNamespace(optBool("provides-namespace"), in: try requiredChildURL("item"))
            return state()
        case "confirm-removal":
            await session.confirmRemoval()
            return state()
        case "cancel-removal":
            session.cancelRemoval()
            return state()
        case "undo":
            await session.undo()
            return state()
        case "redo":
            await session.redo()
            return state()
        default:
            throw Failure(message: "Unknown assets-ui action \(action).")
        }
    }
    static func findOutline(in controller: WorkspaceController) -> FileTreeOutline? {
        guard let window = WorkspaceWindows.shared.window(for: controller),
              let content = window.contentView
        else { return nil }
        return findOutline(in: content)
    }

    private static func findOutline(in view: NSView) -> FileTreeOutline? {
        if let outline = view as? FileTreeOutline { return outline }
        for subview in view.subviews {
            if let found = findOutline(in: subview) { return found }
        }
        return nil
    }

    static func syncJumpBar(_ controller: WorkspaceController) {
        guard let document = controller.activeDocument, document.isTextDocument else { return }
        controller.jumpBar.configureWorkspace(
            rootURL: controller.rootURL,
            projectName: controller.container?.name ?? controller.projectURL.deletingPathExtension().lastPathComponent,
            containerURL: controller.container?.url,
            isPackage: controller.container?.kind == .swiftPackage
        )
        controller.jumpBar.activate(document: document, service: controller.languageServer)
        if let snapshot = controller.editorProbe.snapshot(),
           snapshot.url == document.url,
           let selection = snapshot.selection,
           selection.location != NSNotFound {
            controller.jumpBar.caretMoved(offset: selection.location)
        }
    }

    static func jumpBarReport(controller: WorkspaceController) async throws -> [String: Any] {
        syncJumpBar(controller)
        await controller.jumpBar.loadNow()
        _ = await wait(.seconds(2)) {
            controller.jumpBar.frameViewsReady()
        }
        syncJumpBar(controller)
        var result = state(controller)
        result["jumpBar"] = controller.jumpBar.snapshot()
        return result
    }

    static func jumpBarOpenMenu(component: Int, controller: WorkspaceController) async throws -> [String: Any] {
        syncJumpBar(controller)
        await controller.jumpBar.loadNow()
        let components = controller.jumpBar.components
        guard components.indices.contains(component) else {
            throw Failure(message: "Jump bar component \(component) does not exist.")
        }
        let target = components[component]
        guard let window = controller.jumpBar.componentWindow(at: component)
              ?? WorkspaceWindows.shared.window(for: controller) else {
            throw Failure(message: "Jump bar component \(component) is not on screen.")
        }
        guard controller.jumpBar.globalFrame(at: component) != nil else {
            throw Failure(message: "Jump bar component \(component) is not on screen.")
        }
        let entries = controller.jumpBar.entries(for: target)
        let frame = controller.jumpBar.frameInfo(at: component) ?? [:] as [String: Any]
        Thread.detachNewThread {
            Thread.sleep(forTimeInterval: 12)
            guard let escape = NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: 0,
                context: nil,
                characters: "\u{1b}",
                charactersIgnoringModifiers: "\u{1b}",
                isARepeat: false,
                keyCode: 53
            ) else { return }
            NSApp.postEvent(escape, atStart: false)
        }
        controller.jumpBar.presentMenu(for: target, in: window) { url in
            controller.openDocument(at: url)
        } chooseSymbol: { item in
            controller.chooseDocumentItem(item)
        }
        let entrySummaries: [[String: Any]] = entries.map { entry in
            [
                "title": entry.title,
                "isDirectory": entry.isDirectory,
                "path": entry.url?.path ?? NSNull(),
                "symbol": entry.symbolItem?.name ?? NSNull()
            ]
        }
        let frameX = (frame["x"] as? Int) ?? 0
        let frameY = (frame["y"] as? Int) ?? 0
        let frameWidth = (frame["width"] as? Int) ?? 0
        let frameHeight = (frame["height"] as? Int) ?? 0
        let screenFrameHeight = window.screen?.frame.height ?? 0
        let screenX = Int(window.frame.minX) + frameX - frameWidth / 2
        let screenY = Int(screenFrameHeight - window.frame.maxY) + frameY - frameHeight / 2
        return [
            "component": component,
            "kind": target.kind.rawValue,
            "name": target.name,
            "entries": entrySummaries,
            "menuPresented": true,
            "windowNumber": window.windowNumber,
            "screenX": screenX,
            "screenY": screenY,
            "screenWidth": frameWidth,
            "screenHeight": frameHeight,
            "frame": frame
        ]
    }

    static func jumpBarChoose(component: Int, title: String, controller: WorkspaceController) async throws -> [String: Any] {
        syncJumpBar(controller)
        await controller.jumpBar.loadNow()
        let components = controller.jumpBar.components
        guard components.indices.contains(component) else {
            throw Failure(message: "Jump bar component \(component) does not exist.")
        }
        let target = components[component]
        let entries = controller.jumpBar.entries(for: target)
        guard let entry = entries.first(where: { $0.title == title }) else {
            let available = entries.map(\.title).joined(separator: ", ")
            throw Failure(message: "No jump bar menu item titled \(title). Available: \(available)")
        }
        guard !entry.isDirectory else {
            throw Failure(message: "\(title) is a folder with a submenu.")
        }
        if let item = entry.symbolItem {
            controller.chooseDocumentItem(item)
            _ = await wait(.seconds(5)) {
                controller.jumpBar.currentSymbol?.selectionRange == item.selectionRange
                    && controller.jumpBar.caret == item.selectionRange?.start
            }
        } else if let url = entry.url {
            controller.openDocument(at: url)
            _ = await wait(.seconds(10)) {
                controller.activeDocument?.url.standardizedFileURL == url.standardizedFileURL
            }
        }
        syncJumpBar(controller)
        await controller.jumpBar.loadNow()
        syncJumpBar(controller)
        var result = state(controller)
        result["jumpBar"] = controller.jumpBar.snapshot()
        result["chosen"] = title
        result["component"] = target.name
        return result
    }
    static func imageState(controller: WorkspaceController) throws -> [String: Any] {
        guard let view = imageCanvasView(controller: controller) else {
            throw Failure(message: "No image viewer is showing.")
        }
        var result = view.automationState
        result["url"] = view.url?.path ?? NSNull()
        return result
    }

    static func imageControl(_ arguments: [String: Any], controller: WorkspaceController) throws -> [String: Any] {
        guard let view = imageCanvasView(controller: controller) else {
            throw Failure(message: "No image viewer is showing.")
        }
        let action = try requiredString(arguments, "action")
        let percent = optionalInt(arguments, "percent")
        let dx = Double(optionalInt(arguments, "x") ?? 0)
        let dy = Double(optionalInt(arguments, "y") ?? 0)
        let frame = optionalInt(arguments, "frame") ?? percent
        guard view.automationControl(action: action, percent: percent, dx: dx, dy: dy, frame: frame) else {
            throw Failure(message: "Unknown image action \(action).")
        }
        var result = view.automationState
        result["action"] = action
        result["url"] = view.url?.path ?? NSNull()
        return result
    }

    private static func imageCanvasView(controller: WorkspaceController) -> ImageCanvasView? {
        guard let window = WorkspaceWindows.shared.window(for: controller),
              let content = window.contentView
        else { return nil }
        return findImageCanvas(in: content)
    }

    private static func findImageCanvas(in view: NSView) -> ImageCanvasView? {
        if let canvas = view as? ImageCanvasView { return canvas }
        for subview in view.subviews {
            if let found = findImageCanvas(in: subview) { return found }
        }
        return nil
    }

    static func screenshot(_ path: String, controller: WorkspaceController) throws -> [String: Any] {
        try captureScreenshot(path, controller: controller)
    }

    static func captureScreenshot(_ path: String, controller: WorkspaceController) throws -> [String: Any] {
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
        windows.append(contentsOf: NSApp.windows.filter { $0.isVisible && $0.level == .popUpMenu })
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
