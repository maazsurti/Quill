# Quill

A native macOS app that builds, installs and runs iOS apps by driving Xcode's command-line tools: `xcodebuild`, `simctl` and `devicectl`. It does not use the Xcode IDE.

## Always

- Read `~/.agents/AGENTS.md` at session start and follow its task routing.
- Change `Quill.xcodeproj` through Xcode or `xcrun xcodeproj`, then run `xcrun xcprojformatter --update Quill.xcodeproj` and commit `project.xcproj`.
- Swift files under `Quill/` and `QuillTests/` belong to synchronized folders; no project edit registers them.
- Keep the App Sandbox off. Quill spawns child processes.
- Never add code comments.
- Build a rounded shape that nests inside another from its container, not from its own radius: give the container `.containerShape(_:)`, draw the inner shape with `ConcentricRectangle`, and pad the container once with one inset on every side.
- Do not run `scripts/e2e.sh` or the unit tests to verify a change unless the user asks. Add a unit or E2E test only to guard a specific edge case; never add a happy-path test.
- After every significant change to the app (a new feature, a behaviour change or a bug fix), once it builds, run `./install.sh`. It builds the Release configuration, writes `dist/Quill.dmg` (untracked), quits the copy running from `/Applications`, moves the installed copy to the Trash and installs the new one from the DMG. Skip it for changes that only touch docs, tests or agent files.

## Build

```sh
xcodebuild -project Quill.xcodeproj -scheme Quill -configuration Debug build
```

## Layout

- `Quill/App/` — app entry point.
- `Quill/Models/` — value types shared by services and views.
- `Quill/Services/` — process, project, scheme, destination, build, run and project-creation logic.
- `Quill/Views/` — SwiftUI views.
- `Quill/Resources/` — bundle resources, including the app icon artwork.

UI uses `@Observable` and SwiftUI. Services are not `MainActor` except controllers.

## Task routing

- Fixing a bug, building a feature or calling a change done: read [`.agents/references/verification.md`](.agents/references/verification.md).
- Building or changing UI: read [`.agents/references/liquid-glass.md`](.agents/references/liquid-glass.md).
- Building or changing anything in the editor or its surrounding workspace UI (tabs, find, diagnostics, file tree, status bar, LSP, navigator, utility area): first look for how the CodeEdit app does it, in a shallow clone of https://github.com/CodeEditApp/CodeEdit at `~/Developer/Reference/CodeEdit` (`git pull` it first; clone it there if missing). Reuse or adapt its approach and code instead of writing a new one, and credit any copied code in `THIRD_PARTY_NOTICES.md` (MIT). Write new code only for what CodeEdit lacks.

## Live UI testing

- Run `scripts/e2e.sh [suite ...]`; no arguments runs every suite. Each suite gets its own app instance (`app.quill.Quill.e2e.<suite>`, device `macos-app-app.quill.Quill.e2e.<suite>`), fixtures under `/private/tmp/quill-e2e-fixtures-<suite>` and its own lock. Suites run in parallel after one shared build. Results print as `PASS|FAIL <suite>/<test> <duration>`; any failure fails the call.
- A suite that needs its own fixtures adds `.argent/e2e/<suite>/fixtures.zsh`; the runner calls it with `FIX` and `REPO` set. A suite run stops its device and deletes its fixtures and rendered files.
- Use `scripts/e2e.sh --prepare <name>` for live authoring and `scripts/e2e.sh --stop <name>` when done. A prepared instance stays running until stopped; `--stop` removes its fixtures and leaves the signed app copy in derived data.
- Live Argent sessions touch only their own instance. Never drive, stop or reset another suite's app or fixtures.
- The app under test never takes focus. Argent starts it with `boot-device`; do not use `open`, `osascript`, activation or modal panels.
- Open fixture folders through the app with a `file:` URL from a test, or with launch arguments. Never use File > Open or Cmd-O.
- Never write, delete or reset the `app.quill.Quill` defaults domain. Each instance owns its bundle ID and application support directory.
- Never change system settings such as the appearance; capture the appearance that is active.
- Use `quillctl` to drive a Debug or E2E instance from a shell without focus or screen coordinates: see `docs/quillctl.md`.
- Each suite owns one area of the app. A test asserts behavior no other test covers; add a test only for a different edge case.
- While authoring, re-run only the tests you changed. New tests need two consecutive full passes of their own suite before merge.

## Agent skills

### Issue tracker

Issues live in GitHub Issues on `maazsurti/Quill`, managed with `gh`. See `docs/agents/issue-tracker.md`.

### Triage labels

The five default labels: `needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: `GLOSSARY.md` and `docs/adr/` at the repo root, created when needed. See `docs/agents/domain.md`.
