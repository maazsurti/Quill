# Quill

- Read `~/.agents/AGENTS.md` at session start and follow its task routing.
- Build: `xcodebuild -project Quill.xcodeproj -scheme Quill -configuration Debug build`

## Verification

- Test every implemented feature end-to-end inside the running Quill app using `quillctl` commands before calling it done.
- If no `quillctl` command exists for the feature, add the command to `Tools/quillctl/CommandRegistry.swift` and `Quill/Automation/AutomationDispatcher.swift` first, then test it end-to-end with it.
- Measure performance changes with a concrete before/after benchmark and inspect a fresh `quillctl screenshot` for visual changes.
- Never run concurrent `xcodebuild` commands against the same `DerivedData` (`SourcePackages` locks/corrupts).

## Build & Lint

- Run `sh scripts/lint-agent-rules.sh` before building; never leave `//` or `/*` comment lines in `Quill/` or `Tools/` Swift files.
- Local verification build without a signing cert: `xcodebuild -project Quill.xcodeproj -scheme Quill -configuration Debug CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO build`.

## Agent skills

### Issue tracker

GitHub Issues in maazsurti/Quill. See `docs/agents/issue-tracker.md`.

### Triage labels

Default triage labels. See `docs/agents/triage-labels.md`.
