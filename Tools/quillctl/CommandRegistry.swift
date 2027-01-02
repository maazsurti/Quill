import Foundation

enum ArgumentType: String {
    case string
    case integer
    case boolean
    case path
}

struct ArgumentSpec: Sendable {
    let name: String
    let type: ArgumentType
    let required: Bool
    let positional: Bool
    let description: String
}

struct PressActionSpec: Sendable {
    let identifier: String
    let description: String
}

enum CommandRoute {
    case remote(String, [String: Any])
    case local(Any)
}

struct CommandSpec: @unchecked Sendable {
    let name: String
    let description: String
    let arguments: [ArgumentSpec]
    let route: ([String: Any]) throws -> CommandRoute
}

enum Registry {
    static let pressActions = [
        PressActionSpec(identifier: "toolbar.run", description: "Start a run of the selected scheme."),
        PressActionSpec(identifier: "toolbar.stop", description: "Stop the current build, test or run."),
        PressActionSpec(identifier: "workspace.sidebarToggle", description: "Show or hide the navigator."),
        PressActionSpec(identifier: "workspace.previewToggle", description: "Show or hide the Simulator Preview pane."),
        PressActionSpec(identifier: "workspace.inspectorToggle", description: "Show or hide the right Inspector sidebar."),
        PressActionSpec(identifier: "navigator.files", description: "Select the Files navigator tab."),
        PressActionSpec(identifier: "navigator.issues", description: "Select the Issues navigator tab."),
        PressActionSpec(identifier: "navigator.changes", description: "Select the Changes navigator tab."),
        PressActionSpec(identifier: "navigator.history", description: "Select the History navigator tab."),
        PressActionSpec(identifier: "inspector.symbols", description: "Select the Symbols inspector tab."),
        PressActionSpec(identifier: "inspector.references", description: "Select the References inspector tab."),
        PressActionSpec(identifier: "inspector.file", description: "Select the File inspector tab."),
        PressActionSpec(identifier: "editor.openQuickly", description: "Open the Open Quickly finder.")
    ]

    static let commands: [CommandSpec] = [
        CommandSpec(
            name: "insert-text",
            description: "Insert text at the caret in a file.",
            arguments: [
                ArgumentSpec(
                    name: "path",
                    type: .path,
                    required: true,
                    positional: true,
                    description: "File in the open workspace."
                ),
                ArgumentSpec(
                    name: "text",
                    type: .string,
                    required: true,
                    positional: false,
                    description: "Text to insert."
                )
            ]
        ) { values in
            .remote("insert-text", values)
        },
        CommandSpec(
            name: "close-file",
            description: "Close the tab for a file.",
            arguments: [
                ArgumentSpec(
                    name: "path",
                    type: .path,
                    required: true,
                    positional: true,
                    description: "File with an open tab."
                )
            ]
        ) { values in
            .remote("close-file", values)
        },
        CommandSpec(
            name: "state",
            description: "Print the open workspace, tabs, selection, scheme, destination, build status and diagnostics.",
            arguments: []
        ) { _ in
            .remote("state", [:])
        },
        CommandSpec(
            name: "open",
            description: "Open a project folder, workspace or file.",
            arguments: [
                ArgumentSpec(
                    name: "path",
                    type: .path,
                    required: true,
                    positional: true,
                    description: "Folder, Xcode project, workspace or file to open."
                )
            ]
        ) { values in
            .remote("open", values)
        },
        CommandSpec(
            name: "select-file",
            description: "Select a file in the open workspace, opening a tab if needed.",
            arguments: [
                ArgumentSpec(
                    name: "path",
                    type: .path,
                    required: true,
                    positional: true,
                    description: "File in the open workspace."
                )
            ]
        ) { values in
            .remote("select-file", values)
        },
        CommandSpec(
            name: "goto",
            description: "Place the caret at a line and column in a file.",
            arguments: [
                ArgumentSpec(
                    name: "path",
                    type: .path,
                    required: true,
                    positional: true,
                    description: "File in the open workspace."
                ),
                ArgumentSpec(
                    name: "line",
                    type: .integer,
                    required: true,
                    positional: false,
                    description: "One-based line number."
                ),
                ArgumentSpec(
                    name: "column",
                    type: .integer,
                    required: false,
                    positional: false,
                    description: "One-based column number. Defaults to 1."
                )
            ]
        ) { values in
            .remote("goto", values)
        },
        CommandSpec(
            name: "quick-help",
            description: "Option-click a position and report the Quick Help popover.",
            arguments: [
                ArgumentSpec(
                    name: "path",
                    type: .path,
                    required: true,
                    positional: true,
                    description: "File in the open workspace."
                ),
                ArgumentSpec(
                    name: "line",
                    type: .integer,
                    required: true,
                    positional: false,
                    description: "One-based line number."
                ),
                ArgumentSpec(
                    name: "column",
                    type: .integer,
                    required: false,
                    positional: false,
                    description: "One-based column number. Defaults to 1."
                ),
                ArgumentSpec(
                    name: "move-after",
                    type: .boolean,
                    required: false,
                    positional: false,
                    description: "Simulate mouse movement immediately after Option-click to verify the request is not cancelled."
                )
            ]
        ) { values in
            .remote("quick-help", values)
        },
        CommandSpec(
            name: "editor-menu-items",
            description: "List the editor context menu items at a position without showing the menu.",
            arguments: [
                ArgumentSpec(
                    name: "path",
                    type: .path,
                    required: true,
                    positional: true,
                    description: "File in the open workspace."
                ),
                ArgumentSpec(
                    name: "line",
                    type: .integer,
                    required: true,
                    positional: false,
                    description: "One-based line number."
                ),
                ArgumentSpec(
                    name: "column",
                    type: .integer,
                    required: false,
                    positional: false,
                    description: "One-based column number. Defaults to 1."
                )
            ]
        ) { values in
            .remote("editor-menu-items", values)
        },
        CommandSpec(
            name: "editor-menu-item",
            description: "Invoke an editor context menu item by title at a position through its action and report the result.",
            arguments: [
                ArgumentSpec(
                    name: "path",
                    type: .path,
                    required: true,
                    positional: true,
                    description: "File in the open workspace."
                ),
                ArgumentSpec(
                    name: "line",
                    type: .integer,
                    required: true,
                    positional: false,
                    description: "One-based line number."
                ),
                ArgumentSpec(
                    name: "column",
                    type: .integer,
                    required: false,
                    positional: false,
                    description: "One-based column number. Defaults to 1."
                ),
                ArgumentSpec(
                    name: "query",
                    type: .string,
                    required: true,
                    positional: false,
                    description: "Context menu item title to invoke."
                )
            ]
        ) { values in
            .remote("editor-menu-item", values)
        },
        CommandSpec(
            name: "definition",
            description: "Command-click a position and report the definition jump.",
            arguments: [
                ArgumentSpec(
                    name: "path",
                    type: .path,
                    required: true,
                    positional: true,
                    description: "File in the open workspace."
                ),
                ArgumentSpec(
                    name: "line",
                    type: .integer,
                    required: true,
                    positional: false,
                    description: "One-based line number."
                ),
                ArgumentSpec(
                    name: "column",
                    type: .integer,
                    required: false,
                    positional: false,
                    description: "One-based column number. Defaults to 1."
                )
            ]
        ) { values in
            .remote("definition", values)
        },
        CommandSpec(
            name: "command-click",
            description: "Command-click a position without pre-warming waits and report jump, flash and click latency.",
            arguments: [
                ArgumentSpec(
                    name: "path",
                    type: .path,
                    required: true,
                    positional: true,
                    description: "File in the open workspace."
                ),
                ArgumentSpec(
                    name: "line",
                    type: .integer,
                    required: true,
                    positional: false,
                    description: "One-based line number."
                ),
                ArgumentSpec(
                    name: "column",
                    type: .integer,
                    required: false,
                    positional: false,
                    description: "One-based column number. Defaults to 1."
                )
            ]
        ) { values in
            .remote("command-click", values)
        },
        CommandSpec(
            name: "language-server",
            description: "Refresh the language server in the background, or report its state, generation and relaunch flag.",
            arguments: [
                ArgumentSpec(
                    name: "action",
                    type: .string,
                    required: false,
                    positional: false,
                    description: "refresh or state. Defaults to state."
                )
            ]
        ) { values in
            .remote("language-server", values)
        },
        CommandSpec(
            name: "hover",
            description: "Move the pointer over a position and report the Command-hover symbol highlight.",
            arguments: [
                ArgumentSpec(
                    name: "path",
                    type: .path,
                    required: true,
                    positional: true,
                    description: "File in the open workspace."
                ),
                ArgumentSpec(
                    name: "line",
                    type: .integer,
                    required: true,
                    positional: false,
                    description: "One-based line number."
                ),
                ArgumentSpec(
                    name: "column",
                    type: .integer,
                    required: false,
                    positional: false,
                    description: "One-based column number. Defaults to 1."
                ),
                ArgumentSpec(
                    name: "command",
                    type: .boolean,
                    required: false,
                    positional: false,
                    description: "Hold Command while moving."
                )
            ]
        ) { values in
            .remote("hover", values)
        },
        CommandSpec(
            name: "command-key",
            description: "Press (down) or release (up) Command at a position and report the Command-hover symbol highlight.",
            arguments: [
                ArgumentSpec(
                    name: "path",
                    type: .path,
                    required: true,
                    positional: true,
                    description: "File in the open workspace."
                ),
                ArgumentSpec(
                    name: "line",
                    type: .integer,
                    required: true,
                    positional: false,
                    description: "One-based line number."
                ),
                ArgumentSpec(
                    name: "column",
                    type: .integer,
                    required: false,
                    positional: false,
                    description: "One-based column number. Defaults to 1."
                ),
                ArgumentSpec(
                    name: "action",
                    type: .string,
                    required: true,
                    positional: false,
                    description: "down or up."
                )
            ]
        ) { values in
            .remote("command-key", values)
        },
        CommandSpec(
            name: "hover-state",
            description: "Report the current Command-hover symbol highlight without moving the pointer.",
            arguments: [
                ArgumentSpec(
                    name: "path",
                    type: .path,
                    required: true,
                    positional: true,
                    description: "File in the open workspace."
                ),
                ArgumentSpec(
                    name: "line",
                    type: .integer,
                    required: true,
                    positional: false,
                    description: "One-based line number."
                ),
                ArgumentSpec(
                    name: "column",
                    type: .integer,
                    required: false,
                    positional: false,
                    description: "One-based column number. Defaults to 1."
                )
            ]
        ) { values in
            .remote("hover-state", values)
        },
        CommandSpec(
            name: "command-mouse",
            description: "Send only the mouse-down or mouse-up half of a Command-click at a position.",
            arguments: [
                ArgumentSpec(
                    name: "path",
                    type: .path,
                    required: true,
                    positional: true,
                    description: "File in the open workspace."
                ),
                ArgumentSpec(
                    name: "line",
                    type: .integer,
                    required: true,
                    positional: false,
                    description: "One-based line number."
                ),
                ArgumentSpec(
                    name: "column",
                    type: .integer,
                    required: false,
                    positional: false,
                    description: "One-based column number. Defaults to 1."
                ),
                ArgumentSpec(
                    name: "action",
                    type: .string,
                    required: true,
                    positional: false,
                    description: "down or up."
                )
            ]
        ) { values in
            .remote("command-mouse", values)
        },
        CommandSpec(
            name: "find-references",
            description: "Find every reference to the symbol at a file position and list them grouped by file.",
            arguments: [
                ArgumentSpec(
                    name: "path",
                    type: .path,
                    required: true,
                    positional: true,
                    description: "File in the open workspace."
                ),
                ArgumentSpec(
                    name: "line",
                    type: .integer,
                    required: true,
                    positional: false,
                    description: "One-based line number."
                ),
                ArgumentSpec(
                    name: "column",
                    type: .integer,
                    required: false,
                    positional: false,
                    description: "One-based column number. Defaults to 1."
                )
            ]
        ) { values in
            .remote("find-references", values)
        },
        CommandSpec(
            name: "press",
            description: "Trigger a toolbar control or navigator action by identifier.",
            arguments: [
                ArgumentSpec(
                    name: "identifier",
                    type: .string,
                    required: true,
                    positional: true,
                    description: "Action identifier. Run list-actions for the registry."
                )
            ]
        ) { values in
            .remote("press", values)
        },
        CommandSpec(
            name: "finder-scope",
            description: "Set the scope of the Open Quickly finder.",
            arguments: [
                ArgumentSpec(
                    name: "scope",
                    type: .string,
                    required: true,
                    positional: true,
                    description: "One of workspace, folder or tabs."
                )
            ]
        ) { values in
            .remote("finder-scope", values)
        },
        CommandSpec(
            name: "finder-query",
            description: "Set the search text of the Open Quickly finder.",
            arguments: [
                ArgumentSpec(
                    name: "query",
                    type: .string,
                    required: true,
                    positional: true,
                    description: "Text to filter the scoped files."
                )
            ]
        ) { values in
            .remote("finder-query", values)
        },
        CommandSpec(
            name: "list-actions",
            description: "Print every command and press action name with a one-line description.",
            arguments: []
        ) { _ in
            .local(listActions())
        },
        CommandSpec(
            name: "toggle-issue",
            description: "Expand or collapse the issue banner on a line.",
            arguments: [
                ArgumentSpec(
                    name: "path",
                    type: .path,
                    required: true,
                    positional: true,
                    description: "File in the open workspace."
                ),
                ArgumentSpec(
                    name: "line",
                    type: .integer,
                    required: true,
                    positional: false,
                    description: "One-based line number."
                )
            ]
        ) { values in
            .remote("toggle-issue", values)
        },
        CommandSpec(
            name: "issue-rows",
            description: "Print the diagnostics and expanded popover rows on a line.",
            arguments: [
                ArgumentSpec(
                    name: "path",
                    type: .path,
                    required: true,
                    positional: true,
                    description: "File in the open workspace."
                ),
                ArgumentSpec(
                    name: "line",
                    type: .integer,
                    required: true,
                    positional: false,
                    description: "One-based line number."
                )
            ]
        ) { values in
            .remote("issue-rows", values)
        },
        CommandSpec(
            name: "inspect",
            description: "Print editor identities, attributes and issue banner frames at a file position.",
            arguments: [
                ArgumentSpec(
                    name: "path",
                    type: .path,
                    required: true,
                    positional: true,
                    description: "File in the open workspace."
                ),
                ArgumentSpec(
                    name: "line",
                    type: .integer,
                    required: false,
                    positional: false,
                    description: "One-based line number. Use with optional --column."
                ),
                ArgumentSpec(
                    name: "column",
                    type: .integer,
                    required: false,
                    positional: false,
                    description: "One-based column number. Defaults to 1."
                ),
                ArgumentSpec(
                    name: "offset",
                    type: .integer,
                    required: false,
                    positional: false,
                    description: "Zero-based UTF-16 offset. Use instead of --line."
                )
            ]
        ) { values in
            let hasLine = values["line"] != nil
            let hasOffset = values["offset"] != nil
            guard hasLine != hasOffset else {
                throw CLIError("Use exactly one of --line or --offset.")
            }
            guard hasLine || values["column"] == nil else {
                throw CLIError("--column requires --line.")
            }
            return .remote("inspect", values)
        },
        CommandSpec(
            name: "appearance",
            description: "Set the instance appearance without changing system settings.",
            arguments: [
                ArgumentSpec(
                    name: "mode",
                    type: .string,
                    required: true,
                    positional: true,
                    description: "light, dark or system."
                )
            ]
        ) { values in
            .remote("appearance", values)
        },
        CommandSpec(
            name: "window-click",
            description: "Send a left click to the instance window at a top-left point, without activating the app.",
            arguments: [
                ArgumentSpec(name: "x", type: .integer, required: true, positional: true, description: "Horizontal window point."),
                ArgumentSpec(name: "y", type: .integer, required: true, positional: true, description: "Vertical window point from the top.")
            ]
        ) { values in
            .remote("window-click", values)
        },
        CommandSpec(
            name: "window-drag",
            description: "Send a continuous left-button drag across the instance window using top-left points, without activating the app.",
            arguments: [
                ArgumentSpec(name: "fromX", type: .integer, required: true, positional: true, description: "Starting horizontal window point."),
                ArgumentSpec(name: "fromY", type: .integer, required: true, positional: true, description: "Starting vertical window point from the top."),
                ArgumentSpec(name: "toX", type: .integer, required: true, positional: true, description: "Ending horizontal window point."),
                ArgumentSpec(name: "toY", type: .integer, required: true, positional: true, description: "Ending vertical window point from the top."),
                ArgumentSpec(name: "steps", type: .integer, required: false, positional: false, description: "Number of intermediate drag steps. Defaults to 12.")
            ]
        ) { values in
            .remote("window-drag", values)
        },
        CommandSpec(
            name: "window-type",
            description: "Insert text into the focused text editor.",
            arguments: [
                ArgumentSpec(name: "text", type: .string, required: true, positional: true, description: "Text to insert.")
            ]
        ) { values in
            .remote("window-type", values)
        },
        CommandSpec(
            name: "window-key",
            description: "Send a key press to the instance window.",
            arguments: [
                ArgumentSpec(name: "keyCode", type: .integer, required: true, positional: true, description: "Virtual key code. Codes 6 (Z), 36 (Return), 51 (Delete), 53 (Escape) and 117 (forward Delete) carry their characters."),
                ArgumentSpec(name: "command", type: .boolean, required: false, positional: false, description: "Hold Command."),
                ArgumentSpec(name: "shift", type: .boolean, required: false, positional: false, description: "Hold Shift.")
            ]
        ) { values in
            .remote("window-key", values)
        },
        CommandSpec(
            name: "navigator-drag",
            description: "Simulate pressing and dragging across the navigator tab row.",
            arguments: [
                ArgumentSpec(
                    name: "from",
                    type: .integer,
                    required: true,
                    positional: true,
                    description: "Starting tab position, 0 to 3."
                ),
                ArgumentSpec(
                    name: "to",
                    type: .integer,
                    required: true,
                    positional: true,
                    description: "Ending tab position, 0 to 3."
                )
            ]
        ) { values in
            .remote("navigator-drag", values)
        },
        CommandSpec(
            name: "navigator",
            description: "Run a navigator action on a file or folder row.",
            arguments: [
                ArgumentSpec(
                    name: "action",
                    type: .string,
                    required: true,
                    positional: true,
                    description: "open, open-in-new-tab, new-file, new-folder, rename, duplicate, move-to-trash, reveal, show-in-finder, copy-path, copy-name, select, context-menu, menu-items, menu-item or dismiss-menu."
                ),
                ArgumentSpec(
                    name: "path",
                    type: .path,
                    required: false,
                    positional: true,
                    description: "File or folder row to act on. Defaults to the current selection."
                ),
                ArgumentSpec(
                    name: "query",
                    type: .string,
                    required: false,
                    positional: false,
                    description: "Filter text for the filter action, or the new name for rename-to."
                ),
                ArgumentSpec(
                    name: "out",
                    type: .path,
                    required: false,
                    positional: false,
                    description: "PNG file for the context-menu-shot action. Pass __empty__ as the path for the empty-space menu."
                )
            ]
        ) { values in
            .remote("navigator", values)
        },
        CommandSpec(
            name: "jump-bar",
            description: "Report the editor jump bar components, caret and current symbol for the active file.",
            arguments: []
        ) { _ in
            .remote("jump-bar", [:])
        },
        CommandSpec(
            name: "jump-bar-open-menu",
            description: "Open a jump bar component menu, present it anchored under the component, and list the menu entries.",
            arguments: [
                ArgumentSpec(name: "component", type: .integer, required: true, positional: false, description: "Zero-based jump bar component index.")
            ]
        ) { values in
            .remote("jump-bar-open-menu", values)
        },
        CommandSpec(
            name: "jump-bar-choose",
            description: "Choose a jump bar menu item by title, opening the file or moving the caret to the symbol.",
            arguments: [
                ArgumentSpec(name: "component", type: .integer, required: true, positional: false, description: "Zero-based jump bar component index."),
                ArgumentSpec(name: "title", type: .string, required: true, positional: false, description: "Menu item title to choose.")
            ]
        ) { values in
            .remote("jump-bar-choose", values)
        },
        CommandSpec(
            name: "window-move",
            description: "Move the instance window to a screen position and bring it to the front without activating the app.",
            arguments: [
                ArgumentSpec(name: "x", type: .integer, required: true, positional: true, description: "Screen x of the window origin."),
                ArgumentSpec(name: "y", type: .integer, required: true, positional: true, description: "Screen y of the window origin.")
            ]
        ) { values in
            .remote("window-move", values)
        },
        CommandSpec(
            name: "image-state",
            description: "Print the image viewer state for the active image tab: zoom, pixel size, GIF frame index and playback.",
            arguments: []
        ) { _ in
            .remote("image-state", [:])
        },
        CommandSpec(
            name: "image-control",
            description: "Drive the image viewer: zoom-in, zoom-out, fit, actual, set-zoom-percent, pan, toggle-play, seek, force-visible or clear-force-visible.",
            arguments: [
                ArgumentSpec(
                    name: "action",
                    type: .string,
                    required: true,
                    positional: true,
                    description: "zoom-in, zoom-out, fit, actual, set-zoom-percent, pan, toggle-play, seek, force-visible or clear-force-visible."
                ),
                ArgumentSpec(
                    name: "percent",
                    type: .integer,
                    required: false,
                    positional: false,
                    description: "Zoom percent for set-zoom-percent."
                ),
                ArgumentSpec(
                    name: "frame",
                    type: .integer,
                    required: false,
                    positional: false,
                    description: "Frame index for seek."
                ),
                ArgumentSpec(
                    name: "x",
                    type: .integer,
                    required: false,
                    positional: false,
                    description: "Pan delta x in points for pan."
                ),
                ArgumentSpec(
                    name: "y",
                    type: .integer,
                    required: false,
                    positional: false,
                    description: "Pan delta y in points for pan."
                )
            ]
        ) { values in
            .remote("image-control", values)
        },
        CommandSpec(
            name: "screenshot",
            description: "Capture the instance window, including popovers, without activating it.",
            arguments: [
                ArgumentSpec(
                    name: "out",
                    type: .path,
                    required: true,
                    positional: false,
                    description: "PNG file to write."
                )
            ]
        ) { values in
            .remote("screenshot", values)
        },
        CommandSpec(
            name: "window-resize",
            description: "Resize the instance window while keeping its top-left origin.",
            arguments: [
                ArgumentSpec(name: "width", type: .integer, required: true, positional: true, description: "Window width in points."),
                ArgumentSpec(name: "height", type: .integer, required: true, positional: true, description: "Window height in points.")
            ]
        ) { values in
            .remote("window-resize", values)
        },
        CommandSpec(
            name: "slice",
            description: "Run Live Slice on the active or specified Swift file and wait for completion.",
            arguments: [
                ArgumentSpec(name: "path", type: .path, required: false, positional: true, description: "Optional Swift file path to select before slicing.")
            ]
        ) { values in
            .remote("slice", values)
        },
        CommandSpec(
            name: "preview-state",
            description: "Report simulator preview visibility, width, stream state, device frame toggle, and auto-slice state.",
            arguments: []
        ) { _ in
            .remote("preview-state", [:])
        },
        CommandSpec(
            name: "preview-frame",
            description: "Toggle the device frame in the simulator preview sidebar.",
            arguments: [
                ArgumentSpec(name: "enabled", type: .boolean, required: true, positional: false, description: "Show or hide the device frame.")
            ]
        ) { values in
            .remote("preview-frame", values)
        },
        CommandSpec(
            name: "preview-auto-slice",
            description: "Toggle Auto-Reload on Change in the simulator preview and wait for the immediate slice when enabled.",
            arguments: [
                ArgumentSpec(name: "enabled", type: .boolean, required: false, positional: false, description: "Enable or disable auto-reload (defaults to true).")
            ]
        ) { values in
            .remote("preview-auto-slice", values)
        },
        CommandSpec(
            name: "preview-pinch",
            description: "Send a multi-step pinch magnification gesture to the live simulator surface and report view identity and zoom samples.",
            arguments: [
                ArgumentSpec(name: "delta", type: .string, required: false, positional: false, description: "Per-step magnification delta (default 0.08)."),
                ArgumentSpec(name: "steps", type: .integer, required: false, positional: false, description: "Number of magnification events (default 6)."),
                ArgumentSpec(name: "reset", type: .boolean, required: false, positional: false, description: "Reset zoom to 1.0 before pinching.")
            ]
        ) { values in
            .remote("preview-pinch", values)
        },
        CommandSpec(
            name: "preview-home",
            description: "Trigger the Go to Home gesture on the live simulator preview.",
            arguments: []
        ) { _ in
            .remote("preview-home", [:])
        },
        CommandSpec(
            name: "preview-app-switcher",
            description: "Trigger the App Switcher gesture on the live simulator preview.",
            arguments: []
        ) { _ in
            .remote("preview-app-switcher", [:])
        },
        CommandSpec(
            name: "preview-button",
            description: "Press a hardware button on the live simulator preview (volume-up, volume-down, power, lock, home).",
            arguments: [
                ArgumentSpec(name: "button", type: .string, required: true, positional: true, description: "volume-up, volume-down, power, lock, or home."),
                ArgumentSpec(name: "hold", type: .integer, required: false, positional: false, description: "Hold duration in milliseconds (default 80).")
            ]
        ) { values in
            .remote("preview-button", values)
        },
        CommandSpec(
            name: "file-tree-focus-check",
            description: "Simulate window focus change and report whether the file explorer shows a spinner, dims rows, or flashes package loaders.",
            arguments: []
        ) { _ in
            .remote("file-tree-focus-check", [:])
        },
        CommandSpec(
            name: "split-state",
            description: "Report live AppKit split pane frames, toolbar height, tab strip top Y, and console state.",
            arguments: []
        ) { _ in
            .remote("split-state", [:])
        },
        CommandSpec(
            name: "console-state",
            description: "Report console visibility, active bottom tab, line count, and native NSTextView presence.",
            arguments: []
        ) { _ in
            .remote("console-state", [:])
        },
        CommandSpec(
            name: "console-append",
            description: "Append a line to the workspace console for testing.",
            arguments: [
                ArgumentSpec(name: "text", type: .string, required: true, positional: true, description: "Log text to append."),
                ArgumentSpec(name: "source", type: .string, required: false, positional: false, description: "app or system. Defaults to app.")
            ]
        ) { values in
            .remote("console-append", values)
        },
        CommandSpec(
            name: "toolbar-state",
            description: "Report window width, compact status mode, run group primary button, and hover override.",
            arguments: []
        ) { _ in
            .remote("toolbar-state", [:])
        },
        CommandSpec(
            name: "toolbar-hover-run",
            description: "Override the hover-expanded state of the run/slice/stop toolbar group.",
            arguments: [
                ArgumentSpec(name: "expanded", type: .boolean, required: false, positional: false, description: "Set expanded state."),
                ArgumentSpec(name: "clear", type: .boolean, required: false, positional: false, description: "Clear the override and return to real hover.")
            ]
        ) { values in
            .remote("toolbar-hover-run", values)
        },
        CommandSpec(
            name: "inspector-state",
            description: "Print the inspector visibility, active tab, symbols, references, and file inspector state.",
            arguments: []
        ) { _ in
            .remote("inspector-state", [:])
        },
        CommandSpec(
            name: "inspector-select-symbol",
            description: "Select a symbol in the Symbols inspector tab and jump to it.",
            arguments: [
                ArgumentSpec(
                    name: "name",
                    type: .string,
                    required: true,
                    positional: true,
                    description: "Symbol name or prefix to select."
                )
            ]
        ) { values in
            .remote("inspector-select-symbol", values)
        },
        CommandSpec(
            name: "inspector-select-reference",
            description: "Select a reference by zero-based index in the References inspector tab and jump to it.",
            arguments: [
                ArgumentSpec(
                    name: "index",
                    type: .integer,
                    required: false,
                    positional: false,
                    description: "Zero-based reference index. Defaults to 0."
                )
            ]
        ) { values in
            .remote("inspector-select-reference", values)
        },
        CommandSpec(
            name: "assets",
            description: "Operate on an asset catalog: tree, create-image, create-color, create-folder, rename, delete, move, set-image, clear-image, set-image-attributes, set-color, set-color-appearances, set-folder-namespace, undo or redo.",
            arguments: [
                ArgumentSpec(name: "action", type: .string, required: true, positional: true, description: "Assets subcommand."),
                ArgumentSpec(name: "catalog", type: .path, required: true, positional: false, description: "Path to the .xcassets catalog."),
                ArgumentSpec(name: "parent", type: .string, required: false, positional: false, description: "Folder inside the catalog for create; absolute or catalog-relative."),
                ArgumentSpec(name: "item", type: .string, required: false, positional: false, description: "Item inside the catalog; absolute or catalog-relative."),
                ArgumentSpec(name: "name", type: .string, required: false, positional: false, description: "Name for create or rename."),
                ArgumentSpec(name: "destination", type: .string, required: false, positional: false, description: "Destination folder for move; absolute or catalog-relative."),
                ArgumentSpec(name: "file", type: .path, required: false, positional: false, description: "Source image file for set-image."),
                ArgumentSpec(name: "idiom", type: .string, required: false, positional: false, description: "Slot idiom. Defaults to universal."),
                ArgumentSpec(name: "scale", type: .string, required: false, positional: false, description: "Slot scale 1x, 2x or 3x; none for the unscaled slot."),
                ArgumentSpec(name: "dark", type: .boolean, required: false, positional: false, description: "Dark appearance slot."),
                ArgumentSpec(name: "confirm", type: .boolean, required: false, positional: false, description: "Confirm removing files held by removed slots."),
                ArgumentSpec(name: "scales", type: .string, required: false, positional: false, description: "individual or single."),
                ArgumentSpec(name: "appearances", type: .string, required: false, positional: false, description: "none or dark."),
                ArgumentSpec(name: "render-as", type: .string, required: false, positional: false, description: "default, original or template."),
                ArgumentSpec(name: "preserve-vector", type: .boolean, required: false, positional: false, description: "Preserve vector representation; pass =true or =false."),
                ArgumentSpec(name: "hex", type: .string, required: false, positional: false, description: "Colour as RRGGBB or #RRGGBB for set-color."),
                ArgumentSpec(name: "alpha", type: .string, required: false, positional: false, description: "Alpha from 0 to 1 for set-color. Defaults to 1."),
                ArgumentSpec(name: "color-space", type: .string, required: false, positional: false, description: "srgb or display-p3. Defaults to srgb."),
                ArgumentSpec(name: "provides-namespace", type: .boolean, required: false, positional: false, description: "Provides namespace on or off; pass =true or =false.")
            ]
        ) { values in
            .remote("assets", values)
        },
        CommandSpec(
            name: "assets-ui",
            description: "Drive the open asset catalog view: state, select, filter, plus, create-in, rename-begin, rename-commit, rename-cancel, name-commit, delete, move, show-in-finder, select-well, drop-image, clear-well, open-color-well, close-color-well, set-color-well, set-color-space, set-scales, set-appearances, set-render-as, set-preserve-vector, set-color-appearances, set-folder-namespace, confirm-removal, cancel-removal, undo or redo.",
            arguments: [
                ArgumentSpec(name: "action", type: .string, required: true, positional: true, description: "Assets-ui subcommand."),
                ArgumentSpec(name: "catalog", type: .path, required: true, positional: false, description: "Path to the open .xcassets catalog."),
                ArgumentSpec(name: "kind", type: .string, required: false, positional: false, description: "image, color or folder for plus and create-in."),
                ArgumentSpec(name: "item", type: .string, required: false, positional: false, description: "Item inside the catalog; absolute or catalog-relative."),
                ArgumentSpec(name: "destination", type: .string, required: false, positional: false, description: "Destination folder for move; absolute or catalog-relative."),
                ArgumentSpec(name: "query", type: .string, required: false, positional: false, description: "Search text for filter."),
                ArgumentSpec(name: "name", type: .string, required: false, positional: false, description: "Name for rename-commit and name-commit."),
                ArgumentSpec(name: "file", type: .path, required: false, positional: false, description: "Source image file for drop-image."),
                ArgumentSpec(name: "idiom", type: .string, required: false, positional: false, description: "Slot idiom. Defaults to universal."),
                ArgumentSpec(name: "scale", type: .string, required: false, positional: false, description: "Slot scale 1x, 2x or 3x; none for the unscaled slot."),
                ArgumentSpec(name: "dark", type: .boolean, required: false, positional: false, description: "Dark appearance slot."),
                ArgumentSpec(name: "confirm", type: .boolean, required: false, positional: false, description: "Confirm removing files held by removed slots."),
                ArgumentSpec(name: "scales", type: .string, required: false, positional: false, description: "individual or single."),
                ArgumentSpec(name: "appearances", type: .string, required: false, positional: false, description: "none or dark."),
                ArgumentSpec(name: "render-as", type: .string, required: false, positional: false, description: "default, original or template."),
                ArgumentSpec(name: "preserve-vector", type: .boolean, required: false, positional: false, description: "Preserve vector representation; pass =true or =false."),
                ArgumentSpec(name: "hex", type: .string, required: false, positional: false, description: "Colour as RRGGBB or #RRGGBB for set-color-well."),
                ArgumentSpec(name: "alpha", type: .string, required: false, positional: false, description: "Alpha from 0 to 1 for set-color-well. Defaults to 1."),
                ArgumentSpec(name: "color-space", type: .string, required: false, positional: false, description: "srgb or display-p3 for set-color-well and set-color-space."),
                ArgumentSpec(name: "provides-namespace", type: .boolean, required: false, positional: false, description: "Provides namespace on or off; pass =true or =false.")
            ]
        ) { values in
            .remote("assets-ui", values)
        },
    ]

    static func listActions() -> [String: Any] {
        [
            "commands": commands.map { ["name": $0.name, "description": $0.description] },
            "actions": pressActions.map { ["identifier": $0.identifier, "description": $0.description] }
        ]
    }
}
