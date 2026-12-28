#!/bin/sh
set -eu

LC_ALL=C
export LC_ALL

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT"

failures=0
fail() {
  printf 'FAIL %s: %s\n' "$1" "$2" >&2
  failures=$((failures + 1))
}
pass() {
  printf 'PASS %s\n' "$1"
}
finish() {
  if [ "$failures" -eq "$2" ]; then pass "$1"; fi
}

check_sandbox() {
  before=$failures
  entitlements="Quill/Resources/Quill.entitlements"
  if [ -f "$entitlements" ]; then
    hits=$(awk 'index($0, "<key>com.apple.security.app-sandbox</key>") { pending=1; next } pending && index($0, "<true") && index($0, "/>") { print FNR; pending=0 } pending && index($0, "<key>") { pending=0 }' "$entitlements")
    if [ -n "$hits" ]; then fail sandbox "app-sandbox entitlement is true at line $hits"; fi
  fi
  project="Quill.xcodeproj/project.xcproj"
  hits=$(awk 'index($0, "ENABLE_APP_SANDBOX") && (index($0, "\"YES\"") || index($0, "= YES") || index($0, "true")) { print FILENAME ":" FNR; next } index($0, "com.apple.security.app-sandbox") && index($0, "true") { print FILENAME ":" FNR }' "$project" || true)
  if [ -n "$hits" ]; then fail sandbox "sandbox enabled in build settings at $hits"; fi
  finish sandbox "$before"
}

check_comments() {
  before=$failures
  if command -v python3 >/dev/null 2>&1; then
    hits=$(python3 - <<'PY'
from pathlib import Path
import sys

hits = []
for root in ("Quill", "Tools"):
    for path in sorted(Path(root).rglob("*.swift")):
        for lineno, line in enumerate(path.read_text(errors="ignore").splitlines(), 1):
            in_str = False
            escaped = False
            i = 0
            while i < len(line):
                ch = line[i]
                if in_str:
                    if escaped:
                        escaped = False
                    elif ch == "\\":
                        escaped = True
                    elif ch == '"':
                        in_str = False
                    i += 1
                    continue
                if ch == '"':
                    in_str = True
                    i += 1
                    continue
                if ch == "/" and i + 1 < len(line) and line[i + 1] in ("/", "*"):
                    hits.append(f"{path}:{lineno}")
                    break
                i += 1
if hits:
    sys.stdout.write("\n".join(hits))
PY
)
  else
    hits=$(find Quill Tools -type f -name '*.swift' -exec awk '{ line=$0; sub(/^[[:space:]]*/, "", line); if (substr(line, 1, 2) == "//" || substr(line, 1, 2) == "/*") print FILENAME ":" FNR }' {} + || true)
  fi
  if [ -n "$hits" ]; then fail comments "comment lines in $hits"; fi
  finish comments "$before"
}

check_quillctl_parity() {
  before=$failures
  registry="Tools/quillctl/CommandRegistry.swift"
  dispatcher="Quill/Automation/AutomationDispatcher.swift"
  if [ -f "$registry" ] && [ -f "$dispatcher" ]; then
    hits=$(grep -oE '\.remote\("[^"]+"' "$registry" | sed 's/^\.remote("//; s/"$//' | sort -u | while IFS= read -r cmd; do
      [ -n "$cmd" ] || continue
      if ! grep -Eq "^[[:space:]]*case[[:space:]]+\"$cmd\":" "$dispatcher"; then
        printf '%s\n' "$cmd"
      fi
    done)
    if [ -n "$hits" ]; then fail quillctl-parity "missing AutomationDispatcher handler for: $(printf '%s' "$hits" | tr '\n' ' ')"; fi
  fi
  finish quillctl-parity "$before"
}

check_xcodegen() {
  before=$failures
  scan_dirs='Quill scripts docs'
  [ -d .agents ] && scan_dirs="$scan_dirs .agents"
  hits=$(find $scan_dirs -type f ! -name lint-agent-rules.sh -exec grep -nIiE 'xcodegen' {} + || true)
  if [ -n "$hits" ]; then fail xcodegen "reference at $hits"; fi
  hits=$(find $scan_dirs -type f ! -name lint-agent-rules.sh ! -path 'Quill/Signing/ProjectSigningInfo.swift' -exec grep -nIiE 'project\.yml' {} + || true)
  if [ -n "$hits" ]; then fail xcodegen "project.yml reference at $hits"; fi
  finish xcodegen "$before"
}

check_defaults() {
  before=$failures
  pattern='defaults[[:space:]]+(write|delete|reset)[[:space:]]+[^[:space:]]*app\.quill\.Quill([^A-Za-z0-9_.-]|$)'
  hits=$(find scripts .argent -type f ! -name lint-agent-rules.sh -exec grep -nIiE "$pattern" {} + || true)
  if [ -n "$hits" ]; then fail defaults "write to app.quill.Quill at $hits"; fi
  finish defaults "$before"
}

check_deployment() {
  before=$failures
  hits=$(awk '/MACOSX_DEPLOYMENT_TARGET/ { value=""; if (match($0, /"[0-9]+(\.[0-9]+)*"/)) value=substr($0, RSTART + 1, RLENGTH - 2); else if (match($0, /=[[:space:]]*[0-9]+(\.[0-9]+)*/)) { value=substr($0, RSTART, RLENGTH); sub(/^=[[:space:]]*/, "", value) } if (value == "") { print FILENAME ":" FNR ": no numeric value"; next } split(value, parts, "."); if (parts[1] + 0 < 26) print FILENAME ":" FNR ": " value; seen++ } END { if (seen == 0) print "no MACOSX_DEPLOYMENT_TARGET setting" }' Quill.xcodeproj/project.xcproj || true)
  if [ -n "$hits" ]; then fail deployment "$hits"; fi
  finish deployment "$before"
}

check_e2e_isolation() {
  before=$failures
  patterns='BUNDLE="app\.quill\.Quill\.e2e\.\$id"
DEVICE="macos-app-\$BUNDLE"
FIX="/private/tmp/quill-e2e-fixtures-\$id"'
  hits=$(printf '%s\n' "$patterns" | while IFS= read -r pattern; do
    [ -n "$pattern" ] || continue
    if ! grep -qE "$pattern" scripts/e2e.sh; then
      printf '%s\n' "scripts/e2e.sh lacks $pattern"
    fi
  done)
  for dir in .argent/e2e/*; do
    [ -d "$dir" ] || continue
    suite=${dir##*/}
    hook="$dir/fixtures.zsh"
    [ -f "$hook" ] || continue
    if ! grep -Fq "\$FIX/$suite" "$hook"; then hits="$hits $hook lacks \$FIX/$suite"; fi
  done
  if [ -n "$hits" ]; then fail e2e-isolation "$hits"; fi
  finish e2e-isolation "$before"
}

check_automation() {
  before=$failures
  project="Quill.xcodeproj/project.xcproj"
  if ! grep -Eq '"SWIFT_ACTIVE_COMPILATION_CONDITIONS\[config=Debug\]": "DEBUG QUILL_AUTOMATION"' "$project"; then fail automation "Debug build conditions do not define QUILL_AUTOMATION"; fi
  if ! grep -Eq '"SWIFT_ACTIVE_COMPILATION_CONDITIONS\[config=E2E\]": "DEBUG QUILL_AUTOMATION"' "$project"; then fail automation "E2E build conditions do not define QUILL_AUTOMATION"; fi
  hits=$(grep -nE 'SWIFT_ACTIVE_COMPILATION_CONDITIONS\[config=Release\].*QUILL_AUTOMATION' "$project" || true)
  if [ -n "$hits" ]; then fail automation "QUILL_AUTOMATION in Release conditions at $hits"; fi
  guard=$(awk 'NF { line=$0; sub(/[[:space:]]+$/, "", line); print line; exit }' Quill/Automation/AutomationDispatcher.swift)
  if [ "$guard" != "#if QUILL_AUTOMATION" ]; then fail automation "AutomationDispatcher.swift is not guarded by QUILL_AUTOMATION"; fi
  finish automation "$before"
}


glass_files() {
  find Quill/Views -type f -name '*.swift' -exec grep -lE '\.glassEffect\(' {} +
}

check_glass_scope() {
  before=$failures
  allowed='ImagePreviewView.swift|EditorArea.swift|FileFinderView.swift|IssueFilterBar.swift|NavigatorFilterBar.swift|NavigatorTabStrip.swift|ReferencesPane.swift|SidebarView.swift|WorkspaceToolbar.swift|AppearanceSettingsView.swift|WelcomeView.swift'
  hits=$(glass_files | awk -v allowed="$allowed" '{ if ($0 ~ ("/(" allowed ")$")) next; print }' || true)
  if [ -n "$hits" ]; then fail glass-scope "glass outside registered control surfaces: $hits"; fi
  finish glass-scope "$before"
}

check_glass_nesting() {
  before=$failures
  hits=$(find Quill/Views -type f -name '*.swift' -exec grep -F -n -H '.glassEffect(' {} + | while IFS=: read -r file line rest; do
    start=$((line - 6))
    [ "$start" -lt 1 ] && start=1
    end=$((line - 1))
    [ "$end" -lt 1 ] && continue
    previous=$(sed -n "${start},${end}p" "$file")
    if printf '%s\n' "$previous" | grep -Fq '.buttonStyle(.glass'; then
      printf '%s:%s\n' "$file" "$line"
    fi
  done)
  if [ -n "$hits" ]; then fail glass-nesting "glass on a glass-styled button: $hits"; fi
  finish glass-nesting "$before"
}

check_glass_containers() {
  before=$failures
  bars='ImagePreviewView.swift|EditorArea.swift|WorkspaceToolbar.swift'
  hits=$(glass_files | awk -v bars="$bars" '{ if ($0 ~ ("/(" bars ")$")) next; print }' | while IFS= read -r file; do
    grep -Fq 'GlassEffectContainer(' "$file" || printf '%s\n' "$file"
  done)
  if [ -n "$hits" ]; then fail glass-containers "glass without a container: $hits"; fi
  finish glass-containers "$before"
}

check_glass_ids() {
  before=$failures
  hits=$(find Quill/Views -type f -name '*.swift' -exec grep -F -n -H '.glassEffectID(' {} + | grep -E 'UUID\(\)|Date\(\)|random\(|objectID' || true)
  if [ -n "$hits" ]; then fail glass-ids "unstable glass identity: $hits"; fi
  finish glass-ids "$before"
}

check_glass_corners() {
  before=$failures
  hits=$(find Quill/Views -type f -name '*.swift' -exec grep -lE '\.containerShape\(|ConcentricRectangle' {} + | while IFS= read -r file; do
    grep -nE 'cornerRadius:[[:space:]]*[0-9]' "$file" | sed "s|^|$file:|" || true
  done)
  if [ -n "$hits" ]; then fail glass-corners "hard-coded nested radius: $hits"; fi
  finish glass-corners "$before"
}

check_popover_concentricity() {
  before=$failures
  hits=$(find Quill/Views -type f -name '*Popover*.swift' -exec grep -nE '\.background\([^)]*RoundedRectangle\([^)]*cornerRadius:' {} + || true)
  if [ -n "$hits" ]; then fail popover-concentricity "hard-coded cornerRadius in popover background (use Capsule or ConcentricRectangle): $hits"; fi
  finish popover-concentricity "$before"
}

check_focus() {
  before=$failures
  pattern='(^|[;&|])[[:space:]]*open[[:space:]]+(-|/|~|\$)|open[[:space:]]+-[a-zA-Z]|osascript|NSApp\.activate|\.activate\(|activateIgnoringOtherApps|(cmd|command)(\+|-)(o)([^A-Za-z0-9]|$)|[Ff]ile[[:space:]]*>[[:space:]]*Open'
  hits=$(find .argent/e2e -type f -exec grep -nIE "$pattern" {} + || true)
  hits="$hits$(find scripts -maxdepth 1 -type f -name 'e2e*' -exec grep -nIE "$pattern" {} + || true)"
  hits="$hits$(find .argent/e2e -type f -name '*.yaml' -exec grep -nIE 'path:[^]]*Open…' {} + || true)"
  if [ -n "$hits" ]; then fail focus "app launch or focus-taking input at $hits"; fi
  finish focus "$before"
}

check_glass_interactive() {
  before=$failures
  hits=$(find Quill/Views -type f -name '*.swift' -exec grep -F -n -H '.interactive()' {} + | while IFS=: read -r file line rest; do
    start=$((line - 12))
    [ "$start" -lt 1 ] && start=1
    end=$((line + 2))
    window=$(sed -n "${start},${end}p" "$file")
    if ! printf '%s\n' "$window" | grep -qE 'Button|Menu|onTapGesture|simultaneousGesture|gesture\(|contentShape|DragGesture|TapGesture'; then
      printf '%s:%s\n' "$file" "$line"
    fi
  done)
  if [ -n "$hits" ]; then fail glass-interactive "interactive glass with no pointer response nearby: $hits"; fi
  finish glass-interactive "$before"
}

check_glass_clip() {
  before=$failures
  hits=$(find Quill/Views -type f -name '*.swift' -exec grep -F -n -H '.glassEffect(' {} + | while IFS=: read -r file line rest; do
    start=$((line + 1))
    end=$((line + 3))
    if sed -n "${start},${end}p" "$file" | grep -Fq '.clipShape('; then
      printf '%s:%s\n' "$file" "$line"
    fi
  done)
  if [ -n "$hits" ]; then fail glass-clip "clipShape on glass at $hits"; fi
  finish glass-clip "$before"
}

check_glass_tint() {
  before=$failures
  hits=$(find Quill/Views -type f -name '*.swift' -exec grep -F -n -H '.glassEffect(' {} + | while IFS=: read -r file line rest; do
    end=$((line + 3))
    window=$(sed -n "${line},${end}p" "$file")
    if printf '%s\n' "$window" | grep -Fq 'tint(' && printf '%s\n' "$window" | grep -qE 'Gradient[[:space:]]*\('; then
      printf '%s:%s\n' "$file" "$line"
    fi
  done)
  if [ -n "$hits" ]; then fail glass-tint "gradient tint on glass at $hits"; fi
  finish glass-tint "$before"
}

check_glass_bg_extension() {
  before=$failures
  hits=$(find Quill/Views -type f -name '*.swift' -exec grep -F -c '.backgroundExtensionEffect(' {} + | awk -F: '$NF > 1 { print $1 }')
  if [ -n "$hits" ]; then fail glass-bg-extension "more than one background extension in $hits"; fi
  finish glass-bg-extension "$before"
}

check_sandbox
check_comments
check_xcodegen
check_defaults
check_deployment
check_e2e_isolation
check_automation
check_quillctl_parity
check_glass_scope
check_glass_nesting
check_glass_containers
check_glass_ids
check_glass_corners
check_popover_concentricity
check_focus
check_glass_interactive
check_glass_clip
check_glass_tint
check_glass_bg_extension

if [ "$failures" -ne 0 ]; then
  printf 'agent rules: %s check(s) failed\n' "$failures" >&2
  exit 1
fi
printf 'agent rules: all checks passed\n'