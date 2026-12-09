# Quill

## Always

- Read `~/.agents/AGENTS.md` at session start and follow its task routing.
- Mechanical project rules are checked by `scripts/lint-agent-rules.sh`.
- Do not run `scripts/e2e.sh` or the unit tests to verify a change unless the user asks. Add a unit or E2E test only to guard a specific edge case; never add a happy-path test.
- Each suite owns one area of the app. A test asserts behavior no other test covers.
- While authoring, re-run only the tests you changed. New tests need two consecutive full passes of their own suite before merge.
- Run `scripts/e2e.sh [suite ...]` when asked. For live authoring use `scripts/e2e.sh --prepare <name>` and `--stop <name>`; a prepared instance stays until stopped.
- The app under test never takes focus. Argent starts it with `boot-device`; do not use `open`, `osascript`, activation or modal panels.
- Open fixture folders through the app with a `file:` URL from a test, or with launch arguments. Never use File > Open or Cmd-O.
- Never change system settings such as the appearance; capture the appearance that is active.
- Use `quillctl` to drive a Debug or E2E instance from a shell (see `docs/quillctl.md`); add a command whenever controlling the editor or verifying a behaviour needs one, and use existing commands to debug and test end to end.

## Build

```sh
xcodebuild -project Quill.xcodeproj -scheme Quill -configuration Debug build
```

## Install

After a significant app change that builds, run `./install.sh`:

- Build Release and write `dist/Quill.dmg` (untracked).
- Quit `/Applications/Quill.app`, move the installed copy to the Trash, install from the DMG.
- Skip docs, tests and agent-only changes.

## Task routing

- Fixing a bug, building a feature or calling a change done: read [`.agents/references/verification.md`](.agents/references/verification.md).
- Building or changing UI: read [`.agents/references/liquid-glass.md`](.agents/references/liquid-glass.md).
- Editor or surrounding workspace UI (tabs, find, diagnostics, file tree, status bar, LSP, navigator, utility area): first look at the CodeEdit reference at `~/Developer/Reference/CodeEdit` (`git pull` it first; clone if missing). Reuse its approach and code, credit copies in `THIRD_PARTY_NOTICES.md` (MIT); write new code only for what it lacks.

## Agent skills

- Issues: `docs/agents/issue-tracker.md`.
- Triage labels: `docs/agents/triage-labels.md`.
- Domain docs: `docs/agents/domain.md`.
