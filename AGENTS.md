# Quill

- Read `~/.agents/AGENTS.md` at session start and follow its task routing.
- Do not run `scripts/e2e.sh` or the unit tests to verify a change unless the user asks.
- Add a test only to guard a specific edge case; never a happy-path test.
- Each suite owns one area; a test asserts behaviour no other test covers.
- While authoring, re-run only the tests you changed.
- After a significant app change that builds, run `./install.sh`. Skip docs, tests and agent-only changes.
- Mechanical rules fail the build via `scripts/lint-agent-rules.sh`.
- Build: `xcodebuild -project Quill.xcodeproj -scheme Quill -configuration Debug build`

## Task routing

- Fixing a bug, building a feature or calling a change done: read [`.agents/references/verification.md`](.agents/references/verification.md).
- Building or changing UI: read [`.agents/references/liquid-glass.md`](.agents/references/liquid-glass.md).
- Editor or surrounding workspace UI: read [`.agents/references/editor-ui.md`](.agents/references/editor-ui.md).
- Driving the app from a shell: read [`docs/quillctl.md`](docs/quillctl.md).
- Issue work: read [`docs/agents/issue-tracker.md`](docs/agents/issue-tracker.md).
