#!/bin/zsh
set -eu

ROOT="$FIX/git"
mkdir -p "$ROOT"

make_repo() {
  local dir="$ROOT/$1"
  mkdir -p "$dir/Fixture.xcworkspace"
  git -C "$dir" init -q -b main
  git -C "$dir" config user.name "Quill E2E"
  git -C "$dir" config user.email "quill-e2e@example.com"
}

commit_repo() {
  local dir="$ROOT/$1"
  local message="$2"
  git -C "$dir" add -A
  GIT_AUTHOR_DATE="2020-01-01T00:00:00+0000" GIT_COMMITTER_DATE="2020-01-01T00:00:00+0000" git -C "$dir" commit -q -m "$message"
}

make_repo basic
printf 'struct A { let one = 1 }\n' > "$ROOT/basic/A.swift"
printf 'struct Gone {}\n' > "$ROOT/basic/Gone.swift"
printf 'struct Before {}\n' > "$ROOT/basic/Before.swift"
commit_repo basic "Initial commit"
printf 'struct A { let one = 2 }\n' > "$ROOT/basic/A.swift"
printf 'struct New {}\n' > "$ROOT/basic/New.swift"
mkdir -p "$ROOT/removed"
mv "$ROOT/basic/Gone.swift" "$ROOT/removed/Gone.swift"
git -C "$ROOT/basic" mv Before.swift After.swift

make_repo binary
printf 'notes\n' > "$ROOT/binary/notes.txt"
python3 -c 'import pathlib,sys; pathlib.Path(sys.argv[1]).write_bytes(bytes(range(256))*8)' "$ROOT/binary/asset.bin"
commit_repo binary "Add binary"
python3 -c 'import pathlib,sys; pathlib.Path(sys.argv[1]).write_bytes(bytes(range(255,-1,-1))*8)' "$ROOT/binary/asset.bin"

make_repo whitespace
printf 'let value = 1\n' > "$ROOT/whitespace/Space.swift"
commit_repo whitespace "Add file"
printf '    let value = 1\n' > "$ROOT/whitespace/Space.swift"

make_repo nonewline
printf 'let old = 1' > "$ROOT/nonewline/NoNewline.swift"
commit_repo nonewline "Add file"
printf 'let new = 2' > "$ROOT/nonewline/NoNewline.swift"

make_repo unicode
printf 'let value = 1\n' > "$ROOT/unicode/café 空格.swift"
commit_repo unicode "Add file"
printf 'let value = 2\n' > "$ROOT/unicode/café 空格.swift"

make_repo large
python3 -c 'import pathlib,sys; pathlib.Path(sys.argv[1]).write_text("".join("let line%d = %d\n" % (i,i) for i in range(4000)))' "$ROOT/large/Big.swift"
commit_repo large "Add big file"
python3 -c 'import pathlib,sys; pathlib.Path(sys.argv[1]).write_text("".join("let changed%d = %d\n" % (i,i) for i in range(6000)))' "$ROOT/large/Big.swift"

make_repo history
printf 'struct A { let one = 1 }\n' > "$ROOT/history/A.swift"
git -C "$ROOT/history" add -A
GIT_AUTHOR_DATE="2020-01-01T00:00:00+0000" GIT_COMMITTER_DATE="2020-01-01T00:00:00+0000" git -C "$ROOT/history" commit -q -m "Initial commit"
printf 'struct Added {}\nlet end = true\n' > "$ROOT/history/Added.swift"
git -C "$ROOT/history" add -A
GIT_AUTHOR_DATE="2020-01-02T00:00:00+0000" GIT_COMMITTER_DATE="2020-01-02T00:00:00+0000" git -C "$ROOT/history" commit -q -m "Add file"
printf 'struct A { let one = 2 }\n' > "$ROOT/history/A.swift"
git -C "$ROOT/history" add -A
GIT_AUTHOR_DATE="2020-01-03T00:00:00+0000" GIT_COMMITTER_DATE="2020-01-03T00:00:00+0000" git -C "$ROOT/history" commit -q -m "Second change"
printf 'struct A { let one = 3 }\n' > "$ROOT/history/A.swift"

make_repo empty
printf 'struct Draft {}\n' > "$ROOT/empty/Draft.swift"

make_repo multi
python3 -c 'import pathlib,sys; pathlib.Path(sys.argv[1]).write_text("".join("line %d\n" % i for i in range(1,26)))' "$ROOT/multi/A.swift"
printf 'let b = 1\n' > "$ROOT/multi/B.swift"
commit_repo multi "Add files"
python3 - <<PY
import pathlib
p = pathlib.Path("$ROOT/multi/A.swift")
lines = p.read_text().splitlines()
lines[1] = "line two changed"
lines[20] = "line twentyone changed"
p.write_text("\n".join(lines) + "\n")
PY
printf 'let b = 2\n' > "$ROOT/multi/B.swift"

make_repo nested
printf 'struct Root {}\n' > "$ROOT/nested/Root.swift"
commit_repo nested "Add root"
mkdir -p "$ROOT/nested/Sources/Deep/Fixture.xcworkspace"
printf 'struct Nested {}\n' > "$ROOT/nested/Sources/Deep/Nested.swift"

make_repo rename
printf 'struct Before {}\n' > "$ROOT/rename/Before.swift"
commit_repo rename "Add before"
git -C "$ROOT/rename" mv Before.swift After.swift
git -C "$ROOT/rename" add -A
GIT_AUTHOR_DATE="2020-01-02T00:00:00+0000" GIT_COMMITTER_DATE="2020-01-02T00:00:00+0000" git -C "$ROOT/rename" commit -q -m "Rename file"

mkdir -p "$ROOT/nongit/Fixture.xcworkspace"
printf '# Standalone folder\n\nNo repository here.\n' > "$ROOT/nongit/README.md"
