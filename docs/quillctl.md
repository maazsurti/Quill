# quillctl

`quillctl` drives a running Quill instance from a shell. It is a debug tool for
working on Quill itself. The automation server is compiled only into the Debug
and E2E configurations; a Release build contains no server and opens no socket.

## Build

```sh
xcodebuild -project Quill.xcodeproj -scheme quillctl -configuration Debug build
```

The binary lands in the build products directory, for example
`.build/Debug/quillctl` when a derived data path is passed. Add that directory to
`PATH` or call the binary by path.

## Choosing an instance

Each Quill instance listens on a Unix domain socket in its Application Support
folder:

- The default app bundle `app.quill.Quill` uses
  `~/Library/Application Support/Quill/quillctl.sock`.
- An E2E instance `app.quill.Quill.e2e.<suite>` uses
  `~/Library/Application Support/app.quill.Quill.e2e.<suite>/quillctl.sock`.

Pass `--bundle-id` to drive an instance other than the default:

```sh
quillctl --bundle-id app.quill.Quill.e2e.quill-cli state
```

For live work, prepare an instance and use its bundle identifier:

```sh
scripts/e2e.sh --prepare quill-cli
quillctl --bundle-id app.quill.Quill.e2e.quill-cli state
scripts/e2e.sh --stop quill-cli
```

## Commands

Every command prints JSON and exits non-zero on error. Run
`quillctl list-actions` for the full registry, and
`quillctl <command> --help` for its arguments.

| Command | Description |
| --- | --- |
| `insert-text <path> <text>` | Insert text at the caret in a file. |
| `close-file <path>` | Close the tab for a file. |
| `state` | Open workspace, tabs, selected file and cursor, scheme, destination, build status, diagnostics count and Open Quickly scope with its first results. |
| `open <path>` | Open a project folder, workspace or file. A file opens its containing workspace with that file selected. |
| `select-file <path>` | Select a file in the open workspace, opening a tab if needed. |
| `goto <path> --line N [--column N]` | Place the caret at a line and column. |
| `definition <path> --line N [--column N]` | Command-click a position and return the jump result (opened document, line, column, elapsed ms, flash, or reason). |
| `command-click <path> --line N [--column N]` | Command-click a position without pre-warming waits and return jump, flash and click latency. |
| `hover <path> --line N [--column N] [--command]` | Move the pointer over a position and report the symbol highlight. |
| `command-key <path> --line N [--column N] --action down|up` | Press or release Command at a position, as if the key changed while the pointer rested there, and report the highlight. |
| `hover-state <path> --line N [--column N]` | Report the current Command-hover highlight without moving the pointer. |
| `command-mouse <path> --line N [--column N] --action down|up` | Send only one half of a Command-click at a position. |
| `quick-help <path> --line N [--column N]` | Option-click a position and report the Quick Help popover (shown, elapsed ms, frame). |
| `editor-menu-items <path> --line N [--column N]` | Place the caret at a position and list the editor context menu items (title, enabled state, submenu titles) without showing the menu. |
| `editor-menu-item <path> --line N [--column N] --query <title>` | Invoke an editor context menu item by title through its action at a position and report the result: Jump to Definition location, Find References panel state, or Quick Help popover. |
| `find-references <path> --line N [--column N]` | Find every reference to the symbol at a position, grouped by file, and print the panel state. |
| `press <identifier>` | Trigger a registered toolbar control or navigator action. |
| `finder-scope <workspace\|folder\|tabs>` | Set the Open Quickly scope: the workspace, the active file's folder or open tabs. |
| `finder-query <text>` | Set the Open Quickly search text. |
| `list-actions` | List every command and press action name with a one-line description. |
| `toggle-issue <path> --line N` | Expand or collapse the issue banner on a line. |
| `issue-rows <path> --line N` | Print the diagnostics and expanded popover rows on a line, with each row message and frame. |
| `inspect <path> [--line N --column N \| --offset N]` | Editor identities, attributes and issue banner frames at a position. |
| `jump-bar` | Jump bar components, caret and current symbol for the active file, with component frames. Each frame also reports `hitView` (class of the view hit-testing at the component centre), `hitIsBarView`, `hitViewFrame`, `barViewClass` and `barViewInWindow`. |
| `jump-bar-open-menu --component N` | Open a jump bar component menu anchored under the component and list the entries. |
| `jump-bar-choose --component N --title <text>` | Choose a jump bar menu item by title: open the file or move the caret to the symbol. |
| `navigator-drag <from> <to>` | Drag across the navigator tab row from one position to another. |
| `navigator <action> [path]` | Run a navigator action on a file or folder row. |
| `appearance <mode>` | Set the instance appearance to light, dark or system. |
| `window-click <x> <y>` | Send a click to the instance window without activating it. |
| `window-type <text>` | Type into the focused editor. |
| `window-key <keyCode> [--command] [--shift]` | Send a key press to the instance window. Key codes 6 (Z), 36 (Return), 51 (Delete), 53 (Escape) and 117 (forward Delete) carry their characters, so Command-Z, Command-Shift-Z, Return, Escape and Delete key equivalents match. |
| `screenshot --out <png>` | Capture the instance window and its popovers without activating the app. |
| `assets <action> --catalog <path>` | Edit an asset catalog and print its tree as JSON. See Asset catalogs below. |
| `window-move <x> <y>` | Move the instance window to a screen position and bring it to the front without activating the app. |
| `image-state` | Print the image viewer state for the active image tab: zoom percent, fit zoom, pixel size, frame index and count, and playback. |
| `image-control <action>` | Drive the image viewer: `zoom-in`, `zoom-out`, `fit`, `actual`, `set-zoom-percent --percent N`, `pan --x N --y N`, `toggle-play`, `force-visible` or `clear-force-visible`. |
| `assets-ui <action> --catalog <path>` | Drive the open asset catalog view and print its state as JSON. See Asset catalog UI below. |

## Navigator actions

`navigator` targets the file tree. Pass a path to select that row first; omit it to use the current selection.

| Action | Effect |
| --- | --- |
| `open` | Open the file or project. |
| `open-in-new-tab` | Open the file in a tab. |
| `new-file` / `new-folder` | Create a row and begin an inline name edit. |
| `rename` | Begin an inline rename on the row. |
| `rename-to` | Rename the row to `--query`. |
| `filter` | Set the navigator filter to `--query`; an empty query clears it. |
| `expand-all` | Expand every folder in the tree. |
| `duplicate` | Copy the row beside itself. |
| `move-to-trash` | Move the row to the Trash and close its tab. |
| `reveal` / `show-in-finder` | Select the row in Finder or open its folder. |
| `copy-path` / `copy-name` | Write the path or name to the pasteboard. |
| `select` | Select the row without opening it. |
| `context-menu` / `dismiss-menu` | Show or close the row's context menu. Pass `__empty__` as the path for the empty-space menu below the rows. |
| `menu-items` | List the context menu items (title and enabled state) for a row, the project root, or `__empty__` space, without showing the menu. The result carries `menuItems`. |
| `menu-item` | Invoke a context menu item by its exact title from `--query`, on a row, the project root, or `__empty__` space. |

## Press identifiers

The registry maps stable identifiers to existing controller actions:

- `toolbar.run`
- `toolbar.stop`
- `navigator.toggle`
- `navigator.files`
- `navigator.issues`
- `navigator.changes`
- `navigator.history`
- `inspector.symbols`
- `inspector.references`
- `inspector.file`
- `editor.openQuickly`

## Inspect

`inspect` is for debugging the editor. It reports the identity of the text
controller, text view, layout manager and text storage for the file, the
foreground colour and font held by the text storage at the position, the same
attributes read from the drawn line fragment, and the frames of any diagnostic
banner or expanded issue card on that line. Frames are given in the overlay and
in window coordinates.

```sh
quillctl --bundle-id app.quill.Quill.e2e.quill-cli inspect \
  Sources/Fixture/main.swift --line 4 --column 18
```

## Toggle an issue banner

`toggle-issue` runs the same toggle as a click on the banner, so a script can expand
or collapse a card without coordinates, focus or a synthetic mouse event.

```sh
quillctl --bundle-id app.quill.Quill.e2e.issue-card-polish toggle-issue \
  Sources/Fixture/main.swift --line 3
```

## Asset catalogs

`assets` edits any `.xcassets` catalog on disk through the running instance
and prints the catalog tree as JSON. Paths for `--parent`, `--item` and
`--destination` are absolute or relative to the catalog. Each operation is
one named undo action; `undo` and `redo` replay the catalog's undo stack
in the running instance.

| Action | Effect |
| --- | --- |
| `tree` | Reload and print the catalog tree. |
| `create-image` | Add an image set to `--parent` (default: catalog root), named `--name` or a unique default. |
| `create-color` | Add a color set the same way. |
| `create-folder` | Add a folder the same way. |
| `rename` | Rename `--item` to `--name`. Empty, duplicate and invalid names fail. |
| `delete` | Move `--item` to the Trash. |
| `move` | Move `--item` into `--destination`. |
| `set-image` | Copy `--file` into the `--item` image set slot (`--idiom`, `--scale`, `--dark`). |
| `clear-image` | Clear the slot's image file. |
| `set-image-attributes` | Apply any of `--scales` (individual/single), `--appearances` (none/dark), `--render-as` (default/original/template) and `--preserve-vector=true|false`. Removing slots that hold files reports `needsConfirmation` unless `--confirm` is passed. |
| `set-color` | Set the `--item` color set slot from `--hex` RRGGBB, with optional `--alpha`, `--color-space` (srgb/display-p3), `--idiom` and `--dark`. |
| `set-color-appearances` | Set appearances to `--appearances` none or dark. |
| `set-folder-namespace` | Set `--provides-namespace=true|false` on the `--item` folder. |
| `undo` / `redo` | Undo or redo the last catalog operation. |

App icon sets, data sets, symbol sets, AR resources, sticker packs and
unknown set types are read-only: mutations naming them fail, but `tree`
lists them.

The same operations are available in the app model as
`AssetCatalogEditor` (`createImageSet`, `createColorSet`, `createFolder`,
`rename`, `delete`, `move`, `setImageFile`, `clearImageSlot`,
`setImageScales`, `setImageAppearances`, `setRenderAs`,
`setPreservesVector`, `setColor`, `setColorAppearances`,
`setProvidesNamespace`, `reload`, `undoLast`, `redoLast`). It publishes
the reloaded `AssetCatalog` snapshot and keeps filesystem changes from
outside the app merged by item path.

```sh
quillctl assets create-image --catalog /path/App.xcassets
quillctl assets set-color --catalog /path/App.xcassets --item Brand/Secondary.colorset --hex 3366CC --dark
quillctl assets undo --catalog /path/App.xcassets
```

## Asset catalog UI

`assets-ui` drives the asset catalog view open in the running instance. The
catalog must be the active document. Each action runs the same handler the
view control runs and prints the view state as JSON: selection, renaming,
selected well, selected color slot, pending file removal, inline errors,
panel visibility, visible rows and the catalog tree.

| Action | Effect |
| --- | --- |
| `state` | Print the current view state. |
| `select` | Select `--item` in the list. |
| `filter` | Set the list search text to `--query`; an empty query clears it. |
| `plus` | Run the `+` menu for `--kind` (image, color or folder) in the selected folder and begin an inline rename of the new item. |
| `create-in` | Create `--kind` in the `--item` folder and begin an inline rename. |
| `rename-begin` | Begin an inline rename of `--item`. |
| `rename-commit` | Commit the inline rename to `--name`. The state carries `renameError` on failure. |
| `rename-cancel` | Cancel the inline rename. |
| `name-commit` | Rename the selected item to `--name` through the inspector name field. |
| `delete` | Move `--item` to the Trash through the list delete action. |
| `move` | Move `--item` into `--destination`, as a drag onto a folder row does. |
| `show-in-finder` | Reveal `--item` in Finder. |
| `select-well` | Select the image well (`--idiom`, `--scale`, `--dark`) in `--item`. |
| `drop-image` | Copy `--file` into that well, as a drop onto the well does. |
| `clear-well` | Clear that well, as the well context menu and Delete key do. |
| `open-color-well` | Select `--item` and open its color well (`--dark`): the shared color panel opens for the slot. The state carries `panelVisible` and `panelColor`. |
| `close-color-well` | Close the color panel. |
| `set-color-well` | Write `--hex` to that color slot through the same handler the color panel calls. |
| `set-color-space` | Set the selected color slot's color space to `--color-space`. |
| `set-scales` | Set image scales to `--scales`; the state carries `needsConfirmation` and the files to remove until confirmed. |
| `set-appearances` | Set image appearances to `--appearances`, with the same confirmation state. |
| `set-render-as` | Set render intent to `--render-as`. |
| `set-preserve-vector` | Set preserve vector data to `--preserve-vector=true|false`. |
| `set-color-appearances` | Set color appearances to `--appearances`. |
| `set-folder-namespace` | Set `--provides-namespace=true|false` on the `--item` folder. |
| `confirm-removal` | Apply the pending scale or appearance change, removing its files. |
| `cancel-removal` | Drop the pending change and keep its files. |
| `undo` / `redo` | Undo or redo through the view editor's undo stack. |

Items for `--item` and `--destination` are absolute paths or paths relative
to the catalog.

```sh
quillctl assets-ui select --catalog /path/App.xcassets --item Existing.imageset
quillctl assets-ui drop-image --catalog /path/App.xcassets --item Existing.imageset --file /path/icon@2x.png --scale 2x
quillctl assets-ui open-color-well --catalog /path/App.xcassets --item Existing.colorset
```
## Protocol

The tool and the app exchange one newline-delimited JSON request and response
per connection. A request has a `command` string and an `arguments` object. A
response has `ok`, plus either `result` or `error`. The CLI owns the command
table; the app dispatches the same command names on the main actor.
