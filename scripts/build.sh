#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT"

LOCK_DIR="${QUILL_BUILD_LOCK:-/tmp/quill-xcodebuild.lock}"

if ! mkdir "$LOCK_DIR" 2>/dev/null; then
  holder=$(cat "$LOCK_DIR/pid" 2>/dev/null || echo "unknown")
  if [ "$holder" != "unknown" ] && ! kill -0 "$holder" 2>/dev/null; then
    rm -rf "$LOCK_DIR"
    mkdir "$LOCK_DIR"
  else
    printf 'build.sh: another xcodebuild is running (pid %s, lock %s)\n' "$holder" "$LOCK_DIR" >&2
    exit 1
  fi
fi

printf '%s\n' "$$" > "$LOCK_DIR/pid"
trap 'rm -rf "$LOCK_DIR"' EXIT INT TERM

sh scripts/lint-agent-rules.sh
exec xcodebuild -project Quill.xcodeproj -scheme Quill -configuration Debug "$@" build
