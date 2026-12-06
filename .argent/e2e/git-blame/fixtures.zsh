#!/bin/zsh
set -eu

BASE="$FIX/git-blame"
mkdir -p "$BASE/repo/Sources"

cat > "$BASE/repo/Package.swift" <<'EOF'
// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "BlameFixture", targets: [.target(name: "BlameFixture", path: "Sources")])
EOF

printf 'let committedValue = 1\nlet committedSecond = 2\n' > "$BASE/repo/Sources/Committed.swift"
printf 'let untrackedValue = 3\n' > "$BASE/repo/Sources/Untracked.swift"

git -C "$BASE/repo" init -q
git -C "$BASE/repo" config user.name "Blame Fixture"
git -C "$BASE/repo" config user.email "blame@fixture.test"
git -C "$BASE/repo" add Package.swift Sources/Committed.swift
git -C "$BASE/repo" commit -qm "Add the blame fixture"
