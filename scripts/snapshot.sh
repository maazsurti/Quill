#!/bin/sh
set -u

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT" || exit 1

SCENARIOS=${1:-}
OUT=${2:-/private/tmp/quill-snapshot-out}
DD=${SNAPSHOT_DD:-/private/tmp/Quill-quill-offscreen-snapshots-dd}
FIX=/private/tmp/quill-snapshot-fixtures
APP="$DD/Build/Products/Debug/Quill.app"
BIN="$APP/Contents/MacOS/Quill"
RECENTS_DOMAIN=app.quill.Quill.debug
RECENTS_KEY=Quill.recentProjects
CHROME_DOMAIN=app.quill.Quill
CHROME_KEY=chromeFontSize
ALL_SCENARIOS="welcome-collapsed welcome-expanded welcome-minimum welcome-wide welcome-18pt finder-collapsed finder-results finder-nomatch finder-dark pdf-toolbar settings-appearance settings-general settings-editor settings-source-control settings-shortcuts settings-acknowledgements settings-accounts accounts-key-sheet new-project-step1 new-project-step2 signing-sheet edit-scheme new-scheme manage-schemes add-package simulators-list simulator-create asset-catalog image-preview video-preview diff-detail finder-over-diff finder-over-diff-expanded inspector-file inspector-symbols inspector-symbols-empty inspector-references inspector-references-search console-view terminal-pane changes-pane changes-pane-typed history-pane scheme-picker destination-picker running-processes load-error-workspace settings-general-18pt edit-scheme-18pt simulators-18pt asset-catalog-18pt changes-pane-18pt issues-sidebar issue-panel issue-panel-warning"

failures=0
note() { printf '%s\n' "$*"; }
fail_note() { printf 'FAIL %s\n' "$*" >&2; failures=$((failures + 1)); }

front_bundle() {
  if command -v lsappinfo >/dev/null 2>&1; then
    front=$(lsappinfo front 2>/dev/null | head -n 1)
    if [ -n "$front" ]; then
      lsappinfo info -only bundleID "$front" 2>/dev/null | sed -n 's/.*bundleID="\([^"]*\)".*/\1/p' | head -n 1
    fi
  fi
}

read_key() {
  defaults read "$1" "$2" 2>/dev/null
}

recents_before=""
recents_before_present=0
if recents_before=$(read_key "$RECENTS_DOMAIN" "$RECENTS_KEY"); then
  recents_before_present=1
fi
chrome_before=""
chrome_before_present=0
if chrome_before=$(read_key "$CHROME_DOMAIN" "$CHROME_KEY"); then
  chrome_before_present=1
fi
PANE_KEY=settingsPane
pane_before=""
pane_before_present=0
if pane_before=$(read_key "$CHROME_DOMAIN" "$PANE_KEY"); then
  pane_before_present=1
fi
note "DEFAULTS recentsPresent=$recents_before_present chromePresent=$chrome_before_present chromeBefore=$chrome_before panePresent=$pane_before_present paneBefore=$pane_before"

restore_pane() {
  if [ "$pane_before_present" -eq 1 ]; then
    defaults write "$CHROME_DOMAIN" "$PANE_KEY" "$pane_before" 2>/dev/null || true
  else
    defaults delete "$CHROME_DOMAIN" "$PANE_KEY" 2>/dev/null || true
  fi
}

restore_recents() {
  restore_pane
  if [ "$recents_before_present" -eq 1 ]; then
    printf '%s' "$recents_before" | sed -n 's/^[[:space:]]*"\([^"]*\)",\{0,1\}$/\1/p; s/^[[:space:]]*\([^",][^,]*\),\{0,1\}$/\1/p' | grep -v '^($' | grep -v '^)$' > "$FIX/.restore-values" || true
    set --
    while IFS= read -r line; do set -- "$@" "$line"; done < "$FIX/.restore-values"
    defaults write "$RECENTS_DOMAIN" "$RECENTS_KEY" -array "$@" 2>/dev/null || true
  else
    defaults delete "$RECENTS_DOMAIN" "$RECENTS_KEY" 2>/dev/null || true
  fi
  recents_after=""
  recents_after_present=0
  if recents_after=$(read_key "$RECENTS_DOMAIN" "$RECENTS_KEY"); then
    recents_after_present=1
  fi
  chrome_after=""
  chrome_after_present=0
  if chrome_after=$(read_key "$CHROME_DOMAIN" "$CHROME_KEY"); then
    chrome_after_present=1
  fi
  pane_after=""
  pane_after_present=0
  if pane_after=$(read_key "$CHROME_DOMAIN" "$PANE_KEY"); then
    pane_after_present=1
  fi
  recents_match=no
  if [ "$recents_after" = "$recents_before" ] && [ "$recents_after_present" -eq "$recents_before_present" ]; then recents_match=yes; fi
  chrome_match=no
  if [ "$chrome_after" = "$chrome_before" ] && [ "$chrome_after_present" -eq "$chrome_before_present" ]; then chrome_match=yes; fi
  pane_match=no
  if [ "$pane_after" = "$pane_before" ] && [ "$pane_after_present" -eq "$pane_before_present" ]; then pane_match=yes; fi
  note "RESTORED recentsMatch=$recents_match chromeMatch=$chrome_match paneMatch=$pane_match chromeAfter=$chrome_after paneAfter=$pane_after"
  if [ "$recents_match" != yes ]; then
    printf 'WARN recents restoration mismatch domain=%s\n' "$RECENTS_DOMAIN" >&2
  fi
  if [ "$chrome_match" != yes ]; then
    printf 'WARN chrome restoration mismatch domain=%s key=%s before=%s after=%s\n' "$CHROME_DOMAIN" "$CHROME_KEY" "$chrome_before" "$chrome_after" >&2
  fi
  if [ "$pane_match" != yes ]; then
    printf 'WARN pane restoration mismatch domain=%s key=%s before=%s after=%s\n' "$CHROME_DOMAIN" "$PANE_KEY" "$pane_before" "$pane_after" >&2
  fi
}

cleanup() {
  restore_recents
}
trap cleanup EXIT INT TERM

case "$FIX" in
  /private/tmp/quill-snapshot-fixtures) ;;
  *) note "refusing unexpected fixtures path $FIX"; exit 1 ;;
esac

front_before=$(front_bundle)
note "FRONT before=$front_before"

if [ "${SNAPSHOT_SKIP_BUILD:-0}" != "1" ]; then
  mkdir -p "$OUT" "$DD"
  build_log="$OUT.build.log"
  note "BUILD xcodebuild Debug derivedData=$DD log=$build_log"
  if ! xcodebuild -project "$ROOT/Quill.xcodeproj" -scheme Quill -configuration Debug -destination 'platform=macOS' -derivedDataPath "$DD" build > "$build_log" 2>&1; then
    tail -n 80 "$build_log" >&2 || true
    fail_note "build failed see $build_log"
    exit 1
  fi
  note "BUILD ok"
fi

if [ ! -x "$BIN" ]; then
  fail_note "missing binary $BIN"
  exit 1
fi

/bin/rm -rf -- "$FIX"
mkdir -p "$FIX/welcome/AlphaApp" "$FIX/welcome/BetaApp" "$FIX/welcome/GammaApp"
mkdir -p "$FIX/finder/Sources/AddAddress" "$FIX/finder/Sources/Shared"
printf 'alpha fixture\n' > "$FIX/welcome/AlphaApp/README.md"
printf 'beta fixture\n' > "$FIX/welcome/BetaApp/README.md"
printf 'gamma fixture\n' > "$FIX/welcome/GammaApp/README.md"
printf 'import Foundation\nfinal class AddAddressVC {}\n' > "$FIX/finder/Sources/AddAddress/AddAddressVC.swift"
printf 'import Foundation\nstruct AddAddressModel {}\n' > "$FIX/finder/Sources/AddAddress/AddAddressModel.swift"
printf 'import SwiftUI\nstruct AddButton: View { var body: some View { Text("Add") } }\n' > "$FIX/finder/Sources/Shared/AddButton.swift"
printf 'import SwiftUI\nstruct MainView: View { var body: some View { Text("Main") } }\n' > "$FIX/finder/Sources/Shared/MainView.swift"
printf 'import SwiftUI\nstruct SettingsView: View { var body: some View { Text("Settings") } }\n' > "$FIX/finder/Sources/Shared/SettingsView.swift"
printf 'enum Helper {}\n' > "$FIX/finder/Sources/Shared/Helper.swift"
printf 'enum AVeryLongFixtureFileNameForTruncationTestingPurposesInFinderPanels {}\n' > "$FIX/finder/Sources/Shared/AVeryLongFixtureFileNameForTruncationTestingPurposesInFinderPanels.swift"

mkdir -p "$FIX/assets/Assets.xcassets/AppIcon.appiconset" "$FIX/assets/Assets.xcassets/Primary.colorset" "$FIX/assets/Assets.xcassets/Documentation" "$FIX/media" "$FIX/inspector"
printf '' > "$FIX/inspector/Empty.swift"
printf '%s\n' '{"images":[{"filename":"AppIcon-1024.png","idiom":"universal","platform":"ios","size":"1024x1024"}],"info":{"author":"xcode","version":1}}' > "$FIX/assets/Assets.xcassets/AppIcon.appiconset/Contents.json"
printf '%s\n' '{"colors":[{"color":{"color-space":"srgb","components":{"alpha":"1.000","blue":"0.850","green":"0.350","red":"0.900"}},"idiom":"universal"}],"info":{"author":"xcode","version":1}}' > "$FIX/assets/Assets.xcassets/Primary.colorset/Contents.json"
printf '%s\n' '{"info":{"author":"xcode","version":1},"properties":{"provides-namespace":true}}' > "$FIX/assets/Assets.xcassets/Documentation/Contents.json"

python3 - "$FIX/assets/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png" "$FIX/media/sample.png" <<'PY'
import struct
import sys
import zlib

def chunk(tag, data):
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

def write_png(path, width, height, pixel):
    rows = []
    for y in range(height):
        row = bytearray(b"\x00")
        for x in range(width):
            row += bytes(pixel(x, y))
        rows.append(bytes(row))
    raw = b"".join(rows)
    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(raw, 6))
    png += chunk(b"IEND", b"")
    open(path, "wb").write(png)

write_png(sys.argv[1], 1024, 1024, lambda x, y: (120, 60, 200))
write_png(sys.argv[2], 480, 320, lambda x, y: (x * 255 // 480, y * 255 // 320, 128))
PY
if [ ! -s "$FIX/assets/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png" ] || [ ! -s "$FIX/media/sample.png" ]; then
  fail_note "PNG fixture generation failed"
  exit 1
fi

if command -v ffmpeg >/dev/null 2>&1; then
  note "VIDEO ffmpeg present $(command -v ffmpeg)"
  if ! ffmpeg -y -f lavfi -i color=c=blue:s=640x360:d=2 -f lavfi -i sine=frequency=440:d=2 -c:v libx264 -pix_fmt yuv420p -c:a aac -shortest "$FIX/media/sample.mp4" >/dev/null 2>&1; then
    ffmpeg -y -f lavfi -i color=c=blue:s=640x360:d=2 -f lavfi -i sine=frequency=440:d=2 -c:v mpeg4 -pix_fmt yuv420p -c:a aac -shortest "$FIX/media/sample.mp4" >/dev/null 2>&1 || note "VIDEO ffmpeg mp4 generation failed both codecs"
  fi
else
  note "VIDEO BLOCKED-TOOLING ffmpeg missing sample.mp4 not generated"
fi
if [ -s "$FIX/media/sample.mp4" ]; then
  note "VIDEO fixture ready $FIX/media/sample.mp4 $(wc -c < "$FIX/media/sample.mp4" | tr -d ' ') bytes"
else
  note "VIDEO fixture missing sample.mp4 video-preview will capture failure state"
fi

GITREPO="$FIX/git-repo"
mkdir -p "$GITREPO/Sources"
printf '# Snapshot fixture\n' > "$GITREPO/README.md"
printf 'import Foundation\n\nstruct SnapshotApp {\n    var name: String = "Snapshot"\n    func greeting() -> String {\n        return "Hello"\n    }\n}\n' > "$GITREPO/Sources/App.swift"
git -C "$GITREPO" init -b main >/dev/null 2>&1 || git -C "$GITREPO" init >/dev/null 2>&1
git -C "$GITREPO" add -A
env GIT_AUTHOR_NAME="Snapshot Fixture" GIT_AUTHOR_EMAIL="snapshot@example.com" GIT_COMMITTER_NAME="Snapshot Fixture" GIT_COMMITTER_EMAIL="snapshot@example.com" git -C "$GITREPO" commit -m "Base snapshot commit" >/dev/null 2>&1 || fail_note "git fixture base commit failed"
printf 'import Foundation\n\nstruct SnapshotApp {\n    var name: String = "Snapshot"\n    var count: Int = 1\n    func greeting() -> String {\n        return "Hello from snapshot"\n    }\n}\n' > "$GITREPO/Sources/App.swift"
git -C "$GITREPO" checkout -b feature/snapshot >/dev/null 2>&1 || note "git fixture branch create failed"
printf 'struct SnapshotExtra {}\n' > "$GITREPO/Sources/Extra.swift"
git -C "$GITREPO" add Sources/Extra.swift
env GIT_AUTHOR_NAME="Snapshot Fixture" GIT_AUTHOR_EMAIL="snapshot@example.com" GIT_COMMITTER_NAME="Snapshot Fixture" GIT_COMMITTER_EMAIL="snapshot@example.com" git -C "$GITREPO" commit -m "Add SnapshotExtra on branch" >/dev/null 2>&1 || fail_note "git fixture branch commit failed"
note "GIT fixture repo=$GITREPO log=$(git -C "$GITREPO" log --oneline | tr '\n' ';') status=$(git -C "$GITREPO" status --short | tr '\n' ';')"


python3 - "$FIX/sample.pdf" <<'PY'
import sys
path = sys.argv[1]
pages = []
for index in range(4):
    lines = [
        f"Quill Snapshot Page {index + 1} of 4",
        "Finder and PDF toolbar fixture paragraph for rendering.",
        "Second line of body text on this fixture page.",
    ]
    content_parts = ["BT", "/F1 18 Tf", "72 720 Td"]
    for line_index, line in enumerate(lines):
        escaped = line.replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)")
        if line_index:
            content_parts.append("0 -28 Td")
        content_parts.append(f"({escaped}) Tj")
    content_parts.append("ET")
    stream = "\n".join(content_parts).encode()
    pages.append(stream)
objects = []
objects.append(b"<< /Type /Catalog /Pages 2 0 R >>")
kids = " ".join(f"{3 + i * 2} 0 R" for i in range(4))
objects.append(f"<< /Type /Pages /Kids [{kids}] /Count 4 >>".encode())
for i, stream in enumerate(pages):
    objects.append(f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents {4 + i * 2} 0 R /Resources << /Font << /F1 {13 + i} 0 R >> >> >>".encode())
    objects.append(b"<< /Length " + str(len(stream)).encode() + b" >>\nstream\n" + stream + b"\nendstream")
for i in range(4):
    objects.append(b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
out = bytearray(b"%PDF-1.4\n")
offsets = []
for number, body in enumerate(objects, start=1):
    offsets.append(len(out))
    out += f"{number} 0 obj\n".encode() + body + b"\nendobj\n"
xref = len(out)
out += f"xref\n0 {len(objects) + 1}\n".encode()
out += b"0000000000 65535 f \n"
for offset in offsets:
    out += f"{offset:010d} 00000 n \n".encode()
out += f"trailer\n<< /Size {len(objects) + 1} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n".encode()
open(path, "wb").write(bytes(out))
PY
if [ ! -s "$FIX/sample.pdf" ]; then
  fail_note "PDF fixture generation failed"
  exit 1
fi

defaults write "$RECENTS_DOMAIN" "$RECENTS_KEY" -array "$FIX/welcome/AlphaApp" "$FIX/welcome/BetaApp" "$FIX/welcome/GammaApp" "$FIX/welcome/MissingApp" || fail_note "could not seed recents"
note "SEEDED recents domain=$RECENTS_DOMAIN fixtures=$FIX"

mkdir -p "$OUT"
run_log="$OUT/snapshot.log"
note "RUN binary=$BIN out=$OUT scenarios=${SCENARIOS:-default}"
QUILL_SNAPSHOT_REPO="$ROOT" QUILL_SNAPSHOT_OUT="$OUT" QUILL_SNAPSHOT_FIXTURES="$FIX" QUILL_SNAPSHOT_SCENARIOS="$SCENARIOS" "$BIN" > "$run_log" 2>&1 &
run_pid=$!
run_deadline=$(( $(date +%s) + 900 ))
while kill -0 "$run_pid" 2>/dev/null; do
  if [ "$(date +%s)" -ge "$run_deadline" ]; then
    kill "$run_pid" 2>/dev/null || true
    sleep 2
    kill -9 "$run_pid" 2>/dev/null || true
    fail_note "snapshot run timed out after 900s log=$run_log"
    break
  fi
  sleep 1
done
wait "$run_pid"
run_rc=$?
cat "$run_log"
if [ "$run_rc" -ne 0 ]; then
  fail_note "snapshot binary exit rc=$run_rc log=$run_log"
fi

front_after=$(front_bundle)
front_match=no
if [ "$front_before" = "$front_after" ]; then front_match=yes; fi
note "FRONT after=$front_after match=$front_match"
if [ -n "$front_before" ] && [ "$front_before" != "$front_after" ]; then
  fail_note "frontmost changed before=$front_before after=$front_after"
fi

wanted=$SCENARIOS
if [ -z "$wanted" ]; then
  wanted=$(printf '%s' "$ALL_SCENARIOS" | tr ' ' ',')
fi
printf '%s' "$wanted" | tr ',' ' ' > "$OUT/.wanted"
while read -r scenario; do
  [ -n "$scenario" ] || continue
  png="$OUT/$scenario.png"
  if [ -s "$png" ]; then
    note "PASS $scenario $png $(wc -c < "$png" | tr -d ' ') bytes"
  else
    fail_note "missing or empty $png"
  fi
done < "$OUT/.wanted"

if [ "$failures" -ne 0 ]; then
  note "snapshot harness failures=$failures"
  exit 1
fi
note "snapshot harness ok out=$OUT"