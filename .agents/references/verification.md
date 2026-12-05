# Verification

How to prove a Quill change works. Read before fixing a bug, building a feature or calling any change done.

## Before the fix

- Reproduce the problem in the running app first. Script the reproduction: a script that launches the build, drives it as in [Live UI testing](../../AGENTS.md#live-ui-testing), captures the window and reads the result. Keep the script with its fixture under `/tmp`.
- Trace the symptom to the first place the code went wrong and fix it there. A guard is a fix only when the state it handles is legitimate.
- Search for the same fault elsewhere and fix every instance.

## Proof

- A change is done when its behaviour was observed in the built app: the flow driven, and the result read from the window capture as OCR text, pixel samples or Accessibility values. A passing build or test run alone is not proof.
- Run the reproduction script before and after the change. It fails before and passes after.
- When a check fails, suspect the observation first: the window ID, a stale build, the wrong process.
- Report each claim with its evidence, or label it measured, inferred or unverified.

## Units of work

- Split multi-step work into units that each end in a passing check. Start the next unit only when the current one is green.
- Order commits so the sequence proves itself: removals before reshaping, the reproduction before the fix.

## Tests

- Run `scripts/e2e.sh [suite ...]` to replay the Argent YAML tests in `.argent/e2e/`. Suites run in parallel, each with its own app instance, bundle ID, device, fixtures and lock.
- Use `scripts/e2e.sh --prepare <name>` and `scripts/e2e.sh --stop <name>` for live authoring. A live Argent session drives only its own instance.
- Each suite owns one area of the app. A test asserts behavior no other test covers; add a test only for a different edge case.
- While authoring, re-run only the tests you changed. New tests need two consecutive full passes of their own suite before merge.
- Run the suites only when the user asks. Add a test only to guard a specific edge case; never add a happy-path test.
- A test asserts what a caller observes through the public interface. Keep it only if it fails when the behaviour breaks and passes when only the internals change.
