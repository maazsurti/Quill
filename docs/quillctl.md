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
| `state` | Open workspace, tabs, selected file and cursor, scheme, destination, build status, diagnostics count and Open Quickly scope with its first results. |
| `open <path>` | Open a project folder, workspace or file. A file opens its containing workspace with that file selected. |
| `select-file <path>` | Select a file in the open workspace, opening a tab if needed. |
| `goto <path> --line N [--column N]` | Place the caret at a line and column. |
| `quick-help <path> --symbol NAME [--occurrence N]` | Place the caret on a symbol and show its Quick Help popover. |
| `find-references <path> --line N [--column N]` | Find every reference to the symbol at a position, grouped by file, and print the panel state. |
| `toggle-issue <path> --line N` | Expand or collapse the issue banner on a line. |
| `press <identifier>` | Trigger a registered toolbar control or navigator action. |
| `finder-scope <workspace\|folder\|tabs>` | Set the Open Quickly scope: the workspace, the active file's folder or open tabs. |
| `finder-query <text>` | Set the Open Quickly search text. |
| `inspect <path> [--line N --column N \| --offset N]` | Editor identities, attributes and issue banner frames at a position. |
| `screenshot --out <png>` | Capture the instance window and its popovers without activating the app. |

## Press identifiers

The registry maps stable identifiers to existing controller actions:

- `toolbar.run`
- `toolbar.stop`
- `navigator.toggle`
- `navigator.files`
- `navigator.issues`
- `navigator.changes`
- `navigator.history`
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

## Protocol

The tool and the app exchange one newline-delimited JSON request and response
per connection. A request has a `command` string and an `arguments` object. A
response has `ok`, plus either `result` or `error`. The CLI owns the command
table; the app dispatches the same command names on the main actor.
