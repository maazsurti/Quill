# Quill

A native macOS app that builds, installs and runs iOS apps by driving Xcode's command-line tools: `xcodebuild`, `simctl` and `devicectl`. It does not use the Xcode IDE.

## Always

- Read `~/.agents/AGENTS.md` at session start and follow its task routing.
- Regenerate the project with `xcodegen` after changing `project.yml`; commit the generated `.xcodeproj` with it.
- Keep the App Sandbox off. Quill spawns child processes.
- Never add code comments.
- After every significant change to the app (a new feature, a behaviour change or a bug fix), once it builds and its tests pass, run `./install.sh`. It builds the Release configuration, writes `dist/Quill.dmg` (untracked), quits the copy running from `/Applications`, moves the installed copy to the Trash and installs the new one from the DMG. Skip it for changes that only touch docs, tests or agent files.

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

- Run the app in the background so it never takes focus: launch with `open -g`, send keys with `CGEvent.postToPid`, press controls through Accessibility actions, and capture windows with `screencapture -x -o -l <windowID>`.
- Open a project by passing its folder to the specific build: `open -g -n -a <path/to/Quill.app> <folder>` (drop `-n` when that build is already running). Never use File > Open, Cmd-O or any other modal panel; panels come to the front.
- Keep test fixtures under `/tmp`.
- Never write, delete or reset the `app.quill.Quill` defaults domain; it holds the user's settings. Pass fixtures on the command line instead.
- Never change system settings such as the appearance; capture the appearance that is active.
- Never activate the app or send System Events keystrokes or clicks; both act on the frontmost app.
- Do not use CUA tooling unless no background approach works.

## Agent skills

### Issue tracker

Issues live in GitHub Issues on `maazsurti/Quill`, managed with `gh`. See `docs/agents/issue-tracker.md`.

### Triage labels

The five default labels: `needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: `GLOSSARY.md` and `docs/adr/` at the repo root, created when needed. See `docs/agents/domain.md`.
