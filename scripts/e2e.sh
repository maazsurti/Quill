#!/bin/zsh
set -u

REPO=${0:A:h:h}
DD=/private/tmp/Quill-e2e-dd-$(print -rn -- "$REPO" | md5 | cut -c1-8)
DD_LOCK="$DD.lock"
SOURCE_APP="$DD/Build/Products/E2E/Quill.app"

instance() {
  local id="$1"
  id=${id//[^A-Za-z0-9-]/-}
  id=${(L)id}
  [[ -n "$id" ]] || id=suite
  ID="$id"
  BUNDLE="app.quill.Quill.e2e.$id"
  DEVICE="macos-app-$BUNDLE"
  FIX="/private/tmp/quill-e2e-fixtures-$id"
  APP="$DD/E2E/$id/Quill.app"
  LOCK="/tmp/quill-e2e-$id.lock"
}

safe_rm() {
  case "$1" in
    /private/tmp/quill-e2e-fixtures-*|/private/tmp/quill-e2e-render-*|/private/tmp/quill-e2e-run-marker-*)
      /bin/rm -rf -- "$1"
      ;;
  esac
}

stop_instance() {
  argent run stop-all-simulator-servers --devices "$DEVICE" >/dev/null 2>&1 || true
  for pid in $(ps -axo pid=,command= | awk -v app="$APP/Contents/MacOS/Quill" '$2 == app { print $1 }'); do
    kill "$pid" 2>/dev/null || true
  done
}

render_suite() {
  local suite="$1" render="$2"
  shift 2
  mkdir -p "$render/.argent/e2e" "$render/scripts"
  if [[ -d "$REPO/.argent/e2e/$suite" ]]; then
    mkdir -p "$render/.argent/e2e/$suite"
    cp -R "$REPO/.argent/e2e/$suite/." "$render/.argent/e2e/$suite/"
  else
    for name in "$@"; do
      if [[ -f "$REPO/.argent/e2e/$name.yaml" ]]; then
        cp "$REPO/.argent/e2e/$name.yaml" "$render/.argent/e2e/$name.yaml"
      fi
    done
  fi
  cp -R "$REPO/scripts/." "$render/scripts/"
  python3 - "$render" "$BUNDLE" "$FIX" <<'PY'
import pathlib, re, sys
root = pathlib.Path(sys.argv[1])
bundle = sys.argv[2]
fix = sys.argv[3]
for path in root.rglob("*"):
    if not path.is_file() or path.is_symlink():
        continue
    try:
        text = path.read_text()
    except UnicodeDecodeError:
        continue
    updated = re.sub(r"app\.quill\.Quill\.e2e(?![A-Za-z0-9_.-])", bundle, text)
    updated = re.sub(r"/private/tmp/quill-e2e-fixtures(?![A-Za-z0-9_-])", fix, updated)
    if updated != text:
        path.write_text(updated)
PY
}

build_fixtures() {
  local hook="$1"
  safe_rm "$FIX"
  mkdir -p "$FIX/template" "$FIX/empty" "$FIX/no-project" "$FIX/broken/Broken.xcodeproj" "$FIX/broken/Sources"
  git -C "$REPO" archive HEAD | tar -x -C "$FIX/template" 2>/dev/null || return 1
  cp -R "$FIX/template" "$FIX/repo"
  cp -R "$FIX/template" "$FIX/files"
  cp -R "$FIX/template" "$FIX/deleted"
  cp -R "$FIX/template" "$FIX/unicode ünicode 空格"
  printf '# Standalone folder\n\nNo Xcode project here.\n' > "$FIX/no-project/README.md"
  printf 'this is not a pbxproj' > "$FIX/broken/Broken.xcodeproj/project.pbxproj"
  printf 'print("hello")\n' > "$FIX/broken/Sources/main.swift"
  printf 'let gone = 1\n' > "$FIX/deleted/Gone.swift"
  : > "$FIX/files/zero.txt"
  python3 - "$FIX" <<'PY'
import pathlib, sys
fix = pathlib.Path(sys.argv[1])
(fix / "files" / "binary.bin").write_bytes(bytes(range(256)) * 40)
data = ("line of text for the five megabyte fixture\n" * 130000).encode()
(fix / "files" / "big.txt").write_bytes(data[:5 * 1024 * 1024])
PY
  if [[ -n "$hook" && -f "$hook" ]]; then
    FIX="$FIX" REPO="$REPO" BUNDLE="$BUNDLE" zsh "$hook" || return 1
  fi
}

case "${1:-}" in
  --build)
    xcodebuild -project "$REPO/Quill.xcodeproj" -scheme QuillE2E -configuration E2E \
      -destination 'platform=macOS' -derivedDataPath "$DD" build > "$2" 2>&1
    exit $?
    ;;
  --copy)
    instance "$2"
    local_render="$3"
    mkdir -p "$DD/E2E/$ID"
    rsync -a --delete "$SOURCE_APP/" "$APP/" || exit 1
    /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $BUNDLE" "$APP/Contents/Info.plist" || exit 1
    entitlements="$local_render/entitlements.plist"
    codesign -d --entitlements :- "$SOURCE_APP" > "$entitlements" 2>/dev/null || true
    if [[ -s "$entitlements" ]]; then
      codesign --force --deep -s - --entitlements "$entitlements" "$APP" >/dev/null 2>&1 || exit 1
    else
      codesign --force --deep -s - "$APP" >/dev/null 2>&1 || exit 1
    fi
    exit 0
    ;;
  --stop-one)
    instance "$2"
    stop_instance
    safe_rm "$FIX"
    exit 0
    ;;
esac

case "${1:-}" in
  --prepare|--stop)
    mode="$1"
    [[ $# -ge 2 ]] || { print -u2 "usage: $0 --prepare <name> | --stop <name>"; exit 2; }
    suite="$2"
    shift 2
    [[ $# -eq 0 ]] || { print -u2 "usage: $0 $mode <name>"; exit 2; }
    instance "$suite"
    if [[ "$mode" == --stop ]]; then
      lockf -t 7200 "$LOCK" "$0" --stop-one "$suite"
      exit $?
    fi
    RUN_TMP=$(mktemp -d /private/tmp/quill-e2e-render-XXXXXX)
    trap 'safe_rm "$RUN_TMP"' EXIT
    lockf -t 7200 "$LOCK" "$0" --prepare-one "$suite" "$RUN_TMP"
    exit $?
    ;;
esac

case "${1:-}" in
  --prepare-one)
    suite="$2"
    RUN_TMP="$3"
    instance "$suite"
    RENDER="$RUN_TMP/render-$ID"
    render_suite "$suite" "$RENDER" || exit 1
    build_fixtures "$RENDER/.argent/e2e/$suite/fixtures.zsh" || exit 1
    lockf -t 7200 "$DD_LOCK" "$0" --copy "$suite" "$RENDER" || exit 1
    argent run boot-device --macosAppPath "$APP" > "$RUN_TMP/$ID-boot.json" 2>&1 || {
      print -u2 "BOOT FAIL — $RUN_TMP/$ID-boot.json"
      exit 1
    }
    print -r -- "BUNDLE=$BUNDLE"
    print -r -- "DEVICE=$DEVICE"
    print -r -- "APP=$APP"
    print -r -- "FIX=$FIX"
    exit 0
    ;;
  --run-suite)
    suite="$2"
    RUN_TMP="$3"
    shift 3
    instance "$suite"
    RENDER="$RUN_TMP/render-$ID"
    ART="$RUN_TMP/artifacts"
    RESULTS="$ART/$ID.results"
    MARKER="/private/tmp/quill-e2e-run-marker-$ID-$$"
    : > "$RESULTS"
    : > "$MARKER"
    trap 'stop_instance; safe_rm "$FIX"; safe_rm "$RENDER"; safe_rm "$MARKER"' EXIT
    record_fail() {
      print -r -- "FAIL $suite/$1 0.00s" >> "$RESULTS"
    }
    lockf -t 7200 "$DD_LOCK" "$0" --copy "$suite" "$RENDER" || { record_fail setup; exit 1; }
    sleep 1
    argent run boot-device --macosAppPath "$APP" > "$ART/$ID-boot.json" 2>&1 || {
      record_fail setup
      exit 1
    }
    TESTS=()
    failed=0
    if (( $# )); then
      for name in "$@"; do
        if [[ "$suite" == e2e ]]; then
          test="$RENDER/.argent/e2e/$name.yaml"
        else
          test="$RENDER/.argent/e2e/$suite/$name.yaml"
        fi
        if [[ -f "$test" ]]; then
          TESTS+=("$test")
        else
          record_fail "$name"
          failed=1
        fi
      done
    else
      for test in "$RENDER/.argent/e2e/$suite"/*.yaml(N); do TESTS+=("$test"); done
    fi
    for test in "${TESTS[@]}"; do
      name=${test:t:r}
      out="$ART/$ID-$name.json"
      argent e2e run "$test" --device "$DEVICE" --platform macos --json --output "$ART" > "$out" 2>&1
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
      crashes=$(python3 - "$MARKER" "$BUNDLE" <<'PY'
import os, pathlib, sys
marker = os.stat(sys.argv[1]).st_mtime
bundle = sys.argv[2]
count = 0
for path in (pathlib.Path.home() / "Library/Logs/DiagnosticReports").glob("Quill*.ips"):
    try:
        if path.stat().st_mtime > marker and bundle in path.read_text(errors="ignore"):
            count += 1
    except OSError:
        pass
print(count)
PY
)
      if [[ "$crashes" != "0" || "$alive" == "0" ]]; then verdict=FAIL; fi
      print -r -- "$verdict $suite/$name $duration" >> "$RESULTS"
      if [[ "$verdict" == FAIL ]]; then
        failed=1
        argent run screenshot --udid "$DEVICE" --out "$ART/$ID-$name.png" > "$ART/$ID-$name-screen.log" 2>&1 || true
        argent run describe --udid "$DEVICE" > "$ART/$ID-$name-ax.txt" 2>&1 || true
      fi
    done
    exit $failed
    ;;
esac

typeset -A tests_by_suite
suites=()
add_suite() {
  local suite="$1"
  shift
  (( ${suites[(I)$suite]} )) || suites+=("$suite")
  for name in "$@"; do
    tests_by_suite[$suite]="${tests_by_suite[$suite]:-}${name} "
  done
}

if (( $# == 0 )); then
  for dir in "$REPO"/.argent/e2e/*(/N); do
    names=()
    for test in "$dir"/*.yaml(N); do names+=("${test:t:r}"); done
    add_suite "${dir:t}" "${names[@]}"
  done
else
  for arg in "$@"; do
    if [[ -d "$REPO/.argent/e2e/$arg" ]]; then
      names=()
      for test in "$REPO/.argent/e2e/$arg"/*.yaml(N); do names+=("${test:t:r}"); done
      add_suite "$arg" "${names[@]}"
    elif [[ -f "$REPO/.argent/e2e/$arg.yaml" ]]; then
      add_suite e2e "$arg"
    elif [[ -f "$REPO/.argent/e2e/smoke/$arg.yaml" ]]; then
      add_suite smoke "$arg"
    else
      print -u2 "unknown suite: $arg"
      exit 2
    fi
  done
fi

(( ${#suites[@]} )) || { print -u2 "no suites found"; exit 2; }

RUN_TMP=$(mktemp -d /private/tmp/quill-e2e-render-XXXXXX)
ART="$RUN_TMP/artifacts"
mkdir -p "$ART"
trap 'safe_rm "$RUN_TMP"' EXIT
lockf -t 7200 "$DD_LOCK" "$0" --build "$ART/build.log" || {
  print -u2 "BUILD FAIL — $ART/build.log"
  exit 1
}

for suite in "${suites[@]}"; do
  instance "$suite"
  RENDER="$RUN_TMP/render-$ID"
  names=()
  for name in ${(z)${tests_by_suite[$suite]:-}}; do names+=("$name"); done
  render_suite "$suite" "$RENDER" "${names[@]}" || {
    print -r -- "FAIL $suite/setup 0.00s"
    exit 1
  }
  build_fixtures "$RENDER/.argent/e2e/$suite/fixtures.zsh" || {
    print -r -- "FAIL $suite/setup 0.00s"
    exit 1
  }
done

typeset -A pids
for suite in "${suites[@]}"; do
  instance "$suite"
  command=("$0" --run-suite "$suite" "$RUN_TMP")
  for name in ${(z)${tests_by_suite[$suite]:-}}; do command+=("$name"); done
  lockf -t 7200 "$LOCK" "${command[@]}" > "$ART/$ID.log" 2>&1 &
  pids[$ID]="$!"
done

failed=0
for suite in "${suites[@]}"; do
  instance "$suite"
  if ! wait ${pids[$ID]}; then failed=1; fi
  if [[ -f "$ART/$ID.results" ]]; then
    cat "$ART/$ID.results"
  else
    cat "$ART/$ID.log" 2>/dev/null || true
  fi
done
exit $failed
