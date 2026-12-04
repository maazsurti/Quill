#!/bin/zsh
set -u

if [[ -z ${QUILL_E2E_LOCKED:-} ]]; then
  QUILL_E2E_LOCKED=1 exec lockf -t 7200 /tmp/quill-e2e.lock "${0:A}" "$@"
fi

REPO=${0:A:h:h}
DD=/private/tmp/Quill-e2e-dd-$(print -rn -- "$REPO" | md5 | cut -c1-8)
APP="$DD/Build/Products/E2E/Quill.app"
DEVICE=macos-app-app.quill.Quill.e2e
BUNDLE=app.quill.Quill.e2e
FIX=/private/tmp/quill-e2e-fixtures
ART=/tmp/quill-e2e-artifacts/$(date +%Y%m%d-%H%M%S)-$$
MARKER=/tmp/quill-e2e-run-marker-$$
mkdir -p "$ART"
touch "$MARKER"

cleanup() {
  argent run stop-all-simulator-servers --devices "$DEVICE" >/dev/null 2>&1 || true
  for pid in $(ps -axo pid=,command= | awk -v app="$APP/Contents/MacOS/Quill" '$2 == app { print $1 }'); do
    kill "$pid" 2>/dev/null || true
  done
  if [[ -d "$FIX" ]]; then
    mv "$FIX" ~/.Trash/quill-e2e-fixtures-$(date +%Y%m%d-%H%M%S)-$$ 2>/dev/null || true
  fi
  if [[ -f "$MARKER" ]]; then
    mv "$MARKER" ~/.Trash/quill-e2e-marker-$(date +%Y%m%d-%H%M%S)-$$ 2>/dev/null || true
  fi
}
trap cleanup EXIT

build_fixtures() {
  [[ -d "$FIX" ]] && mv "$FIX" ~/.Trash/quill-e2e-fixtures-old-$(date +%Y%m%d-%H%M%S)-$$ 2>/dev/null || true
  mkdir -p "$FIX/template" "$FIX/empty" "$FIX/no-project" "$FIX/broken/Broken.xcodeproj" "$FIX/broken/Sources"
  git -C "$REPO" archive HEAD | tar -x -C "$FIX/template" 2>/dev/null || return 1
  cp -R "$FIX/template" "$FIX/repo"
  cp -R "$FIX/template" "$FIX/files"
  cp -R "$FIX/template" "$FIX/deleted"
  cp -R "$FIX/template" "$FIX/unicode ünicode 空格"
  mv "$FIX/template" ~/.Trash/quill-e2e-template-$(date +%Y%m%d-%H%M%S)-$$ 2>/dev/null || true
  printf '# Standalone folder\n\nNo Xcode project here.\n' > "$FIX/no-project/README.md"
  printf 'this is not a pbxproj' > "$FIX/broken/Broken.xcodeproj/project.pbxproj"
  printf 'print("hello")\n' > "$FIX/broken/Sources/main.swift"
  printf 'let gone = 1\n' > "$FIX/deleted/Gone.swift"
  : > "$FIX/files/zero.txt"
  python3 -c 'import pathlib; p=pathlib.Path("/private/tmp/quill-e2e-fixtures/files/binary.bin"); p.write_bytes(bytes(range(256))*40)'
  python3 -c 'import pathlib; p=pathlib.Path("/private/tmp/quill-e2e-fixtures/files/big.txt"); data=("line of text for the five megabyte fixture\n" * 130000).encode(); p.write_bytes(data[:5*1024*1024])'
  for setup in "$REPO"/.argent/e2e/*/fixtures.zsh(N); do
    FIX="$FIX" REPO="$REPO" zsh "$setup" || return 1
  done
}

targets=()
if (( $# == 0 )); then
  for dir in "$REPO"/.argent/e2e/*(/N); do
    for test in "$dir"/*.yaml(N); do targets+=("$test"); done
  done
else
  for suite in "$@"; do
    if [[ -d "$REPO/.argent/e2e/$suite" ]]; then
      for test in "$REPO/.argent/e2e/$suite"/*.yaml(N); do targets+=("$test"); done
    elif [[ -f "$REPO/.argent/e2e/$suite.yaml" ]]; then
      targets+=("$REPO/.argent/e2e/$suite.yaml")
    elif [[ -f "$REPO/.argent/e2e/smoke/$suite.yaml" ]]; then
      targets+=("$REPO/.argent/e2e/smoke/$suite.yaml")
    else
      print -u2 "unknown suite: $suite"
      exit 2
    fi
  done
fi

xcodebuild -project "$REPO/Quill.xcodeproj" -scheme QuillE2E -configuration E2E \
  -destination 'platform=macOS' -derivedDataPath "$DD" build > "$ART/build.log" 2>&1
if (( $? != 0 )); then
  print -u2 "BUILD FAIL — $ART/build.log"
  exit 1
fi
build_fixtures || { print -u2 "FIXTURE FAIL"; exit 1; }
for pid in $(ps -axo pid=,command= | awk -v app="$APP/Contents/MacOS/Quill" '$2 == app { print $1 }'); do
  kill "$pid" 2>/dev/null || true
done
sleep 1
argent run boot-device --macosAppPath "$APP" > "$ART/boot.json" 2>&1 || { print -u2 "BOOT FAIL"; exit 1; }

failed=0
for test in "${targets[@]}"; do
  name=${test:t:r}
  start=$(python3 -c 'import time; print(time.time())')
  out="$ART/$name.json"
  argent e2e run "$test" --platform macos --json --output "$ART" > "$out" 2>&1
  rc=$?
  result=$(python3 - "$out" "$rc" <<'PY'
import json, sys
raw = open(sys.argv[1]).read()
try:
    data = json.loads(raw[raw.index("{"):raw.rindex("}") + 1])
except Exception:
    print("FAIL 0.00s")
    raise SystemExit
status = "PASS" if data.get("ok") else "FAIL"
duration = sum(step.get("durationMs", 0) for step in data.get("steps", [])) / 1000
print(f"{status} {duration:.2f}s")
PY
)
  verdict=${result%% *}
  duration=${result##* }
  alive=$(ps -axo command= | grep -F -c "$APP/Contents/MacOS/Quill")
  crashes=$(find "$HOME/Library/Logs/DiagnosticReports" -maxdepth 1 -name 'Quill*.ips' -newer "$MARKER" 2>/dev/null | wc -l | tr -d ' ')
  if [[ "$crashes" != "0" || "$alive" == "0" ]]; then verdict=FAIL; fi
  print -r -- "$verdict $name $duration"
  if [[ "$verdict" == FAIL ]]; then
    failed=1
    argent run screenshot --udid "$DEVICE" --out "$ART/$name.png" > "$ART/$name-screen.log" 2>&1 || true
    argent run describe --udid "$DEVICE" > "$ART/$name-ax.txt" 2>&1 || true
  fi
done

exit $failed
