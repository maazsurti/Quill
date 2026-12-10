# Verification

Read when fixing a bug, building a feature or calling a change done.

- Reproduce first in the running app; script launch/drive/capture/read; keep script+fixture in /tmp.
- Fix the first wrong place; a guard is a fix only for legitimate state.
- Search for the same fault elsewhere; fix every instance.
- Done = behaviour observed in built app (OCR/pixel/accessibility); build/test pass alone is not proof.
- Run reproduction before and after: fails before, passes after.
- On failure suspect observation first: window ID, stale build, wrong process.
- Report each claim with evidence, labelled measured/inferred/unverified.
- Units end at a passing check; next unit only when green.
- Commit order: removals before reshaping; reproduction before fix.
- Tests assert caller-observed public behaviour; keep only if behaviour-breaking fails it and internals-only change passes it.
- New tests need two consecutive full passes of their own suite before merge.
- Never take focus in e2e (boot-device only, no open/osascript/activation); open fixtures via file: URL or launch args, never File>Open/Cmd-O; never change system appearance, capture the active one.
