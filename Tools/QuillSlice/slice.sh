#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOST_DIR="$SCRIPT_DIR/Host"
OUT_DIR="/tmp/quill-slice"
APP_BUNDLE="$OUT_DIR/QuillSliceHost.app"
HOST_BIN="$APP_BUNDLE/QuillSliceHost"
HOST_BUNDLE_ID="app.quill.QuillSliceHost"
PORT="${QUILL_SLICE_PORT:-47321}"

mkdir -p "$OUT_DIR"

SDK_PATH="$(xcrun --sdk iphonesimulator --show-sdk-path)"
SWIFTC="$(xcrun -sdk iphonesimulator -f swiftc)"
ARCH="$(uname -m)"
TARGET="${ARCH}-apple-ios17.0-simulator"

build_and_launch_host() {
    mkdir -p "$APP_BUNDLE"
    cp "$HOST_DIR/Info.plist" "$APP_BUNDLE/Info.plist"

    echo "Building QuillSliceHost ($TARGET)..."
    xcrun -sdk iphonesimulator swiftc \
        -sdk "$SDK_PATH" \
        -target "$TARGET" \
        -module-name QuillSliceHost \
        -parse-as-library \
        -O \
        "$HOST_DIR/AppDelegate.swift" \
        -o "$HOST_BIN"

    codesign --force --sign - "$APP_BUNDLE" >/dev/null 2>&1 || true

    echo "Installing and launching on booted simulator..."
    xcrun simctl install booted "$APP_BUNDLE"
    xcrun simctl terminate booted "$HOST_BUNDLE_ID" >/dev/null 2>&1 || true
    xcrun simctl launch booted "$HOST_BUNDLE_ID"
    for _ in $(seq 1 40); do
        if python3 -c "import socket; s=socket.create_connection(('127.0.0.1', $PORT), 0.25); s.close()" >/dev/null 2>&1; then
            echo "Ready on 127.0.0.1:$PORT"
            return 0
        fi
        sleep 0.25
    done
    echo "Timed out waiting for QuillSliceHost on 127.0.0.1:$PORT" >&2
    return 1
}

detect_class_name() {
    local file="$1"
    python3 - "$file" <<'PY'
import re, sys
src = open(sys.argv[1], "r", encoding="utf-8").read()
m = re.search(r'\bclass\s+([A-Za-z_][A-Za-z0-9_]*)\s*:\s*[^{]*\b(?:UIViewController|UITableViewController|UICollectionViewController|UINavigationController|UIView)\b', src)
if m:
    print(m.group(1))
PY
}

send_slice() {
    local dylib="$1"
    local cls="$2"
    local wrap_nav="$3"
    local port="$4"

    python3 - "$dylib" "$cls" "$wrap_nav" "$port" <<'PY'
import json, socket, sys

dylib, cls, wrap_nav, port = sys.argv[1], sys.argv[2], sys.argv[3] == "1", int(sys.argv[4])
payload = json.dumps({
    "dylibPath": dylib,
    "className": cls,
    "wrapInNav": wrap_nav,
}) + "\n"

with socket.create_connection(("127.0.0.1", port), timeout=10) as s:
    s.sendall(payload.encode("utf-8"))
    data = b""
    while b"\n" not in data:
        chunk = s.recv(65536)
        if not chunk:
            break
        data += chunk

resp = data.decode("utf-8", errors="replace").strip()
print(resp)
parsed = json.loads(resp) if resp else {}
if not parsed.get("ok"):
    sys.exit(1)
PY
}

load_slice() {
    local file=""
    local cls=""
    local wrap_nav="0"

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --nav)
                wrap_nav="1"
                shift
                ;;
            *)
                if [[ -z "$file" ]]; then
                    file="$1"
                elif [[ -z "$cls" ]]; then
                    cls="$1"
                fi
                shift
                ;;
        esac
    done

    if [[ -z "$file" || ! -f "$file" ]]; then
        echo "Usage: $0 load <file.swift> [ClassName] [--nav]" >&2
        exit 1
    fi

    if [[ -z "$cls" ]]; then
        cls="$(detect_class_name "$file")"
    fi
    if [[ -z "$cls" ]]; then
        echo "Could not auto-detect a UIViewController or UIView subclass in $file. Pass ClassName explicitly." >&2
        exit 1
    fi

    local stamp
    stamp="$(date +%s%N 2>/dev/null || python3 -c 'import time; print(int(time.time()*1000))')"
    local module_name="QuillSlice_${stamp}"
    local dylib="$OUT_DIR/slice-${stamp}.dylib"

    local t0 t1 compile_ms
    t0="$(python3 -c 'import time; print(time.perf_counter())')"

    mkdir -p "$OUT_DIR/module-cache"
    "$SWIFTC" \
        -sdk "$SDK_PATH" \
        -target "$TARGET" \
        -module-name "$module_name" \
        -module-cache-path "$OUT_DIR/module-cache" \
        -Onone \
        -swift-version 5 \
        -emit-library \
        -Xlinker -install_name -Xlinker "@rpath/$(basename "$dylib")" \
        "$file" \
        -o "$dylib"

    codesign --force --sign - "$dylib" >/dev/null 2>&1 || true

    t1="$(python3 -c 'import time; print(time.perf_counter())')"
    compile_ms="$(python3 -c "print(round(($t1 - $t0) * 1000, 1))")"

    local qualified_cls="$cls"
    if [[ "$cls" != *.* ]]; then
        qualified_cls="${module_name}.${cls}"
    fi

    local resp
    resp="$(send_slice "$dylib" "$qualified_cls" "$wrap_nav" "$PORT")"
    echo "compile=${compile_ms}ms host=${resp}"
}

watch_slice() {
    local file="$1"
    shift
    if [[ -z "$file" || ! -f "$file" ]]; then
        echo "Usage: $0 watch <file.swift> [ClassName] [--nav]" >&2
        exit 1
    fi
    local last_mtime=""
    echo "Watching $file (Ctrl+C to stop)..."
    while true; do
        local mtime
        mtime="$(stat -f %m "$file" 2>/dev/null || stat -c %Y "$file")"
        if [[ "$mtime" != "$last_mtime" ]]; then
            last_mtime="$mtime"
            load_slice "$file" "$@" || true
        fi
        sleep 0.25
    done
}

case "${1:-}" in
    host)
        build_and_launch_host
        ;;
    load)
        shift
        load_slice "$@"
        ;;
    watch)
        shift
        watch_slice "$@"
        ;;
    *)
        echo "Usage:"
        echo "  $0 host                                # Build, install, and launch QuillSliceHost on booted simulator"
        echo "  $0 load <file.swift> [ClassName] [--nav]   # Compile a single UIKit file to a dylib and hot-load it"
        echo "  $0 watch <file.swift> [ClassName] [--nav]  # Re-slice automatically on every save"
        exit 1
        ;;
esac
