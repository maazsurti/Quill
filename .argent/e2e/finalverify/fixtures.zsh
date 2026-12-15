#!/bin/zsh
set -eu

BASE="$FIX/finalverify"
mkdir -p "$BASE/main/Sources/Many" "$BASE/nongit/Sources" "$BASE/big/Sources"

cat > "$BASE/main/Package.swift" <<'EOF'
// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "FinalVerify", targets: [.executableTarget(name: "FinalVerify", path: "Sources")])
EOF
printf 'struct AddAddressVC {}\n' > "$BASE/main/Sources/AddAddressVC.swift"
printf 'struct AddAddressModel {}\n' > "$BASE/main/Sources/AddAddressModel.swift"
printf 'struct AddButton {}\n' > "$BASE/main/Sources/AddButton.swift"
printf 'struct EditAddress {}\n' > "$BASE/main/Sources/EditAddress.swift"
printf 'struct ContentView {}\n' > "$BASE/main/Sources/ContentView.swift"
printf 'struct AOne { let v = 1 }\n' > "$BASE/main/Sources/A.swift"
printf '# Final verify notes\n' > "$BASE/main/Notes.md"
mkdir -p "$BASE/main/Sources/AVeryDeepLongPathSegmentForFinderTruncation/NestedDownHere"
printf 'struct LongNamed {}\n' > "$BASE/main/Sources/AVeryDeepLongPathSegmentForFinderTruncation/NestedDownHere/AVeryLongFileNameThatExistsOnlyToTestFinderRowTruncationBehaviour.swift"
python3 - "$BASE/main/Sources/Many" <<'PY'
import pathlib, sys
d = pathlib.Path(sys.argv[1])
for i in range(1, 66):
    (d / f"ManyFile{i:02d}.swift").write_text(f"struct ManyFile{i:02d} {{}}\n")
PY
python3 - "$BASE/main/Report.pdf" <<'PY'
import sys
path = sys.argv[1]
pages = ["Verify Page One", "Verify Page Two Seahorse", "Verify Page Three", "Verify Page Four"]
objects = []
def add(body):
    objects.append(body)
    return len(objects)
add("<< /Type /Catalog /Pages 2 0 R >>")
kids = " ".join(f"{3 + i * 2} 0 R" for i in range(len(pages)))
add(f"<< /Type /Pages /Kids [{kids}] /Count {len(pages)} >>")
for i, text in enumerate(pages):
    stream = f"BT /F1 24 Tf 72 720 Td ({text}) Tj ET"
    content_id = 3 + i * 2 + 1
    add(f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents {content_id} 0 R /Resources << /Font << /F1 << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> >> >> >>")
    add(f"<< /Length {len(stream)} >>\nstream\n{stream}\nendstream")
out = bytearray(b"%PDF-1.4\n")
offsets = []
for i, body in enumerate(objects, 1):
    offsets.append(len(out))
    out += f"{i} 0 obj\n{body}\nendobj\n".encode()
xref = len(out)
out += f"xref\n0 {len(objects) + 1}\n".encode()
out += b"0000000000 65535 f \n"
for off in offsets:
    out += f"{off:010d} 00000 n \n".encode()
out += f"trailer\n<< /Size {len(objects) + 1} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n".encode()
open(path, "wb").write(bytes(out))
PY
printf 'this is not a pdf at all\n' > "$BASE/main/Corrupt.pdf"
git -C "$BASE/main" init -q -b main
git -C "$BASE/main" config user.name "Quill E2E"
git -C "$BASE/main" config user.email "quill-e2e@example.com"
git -C "$BASE/main" add -A
git -C "$BASE/main" commit -q -m "Initial commit"
printf 'struct AOne { let v = 2 }\nstruct AExtra {}\n' > "$BASE/main/Sources/A.swift"
printf 'struct Uncommitted {}\n' > "$BASE/main/Sources/Uncommitted.swift"

cat > "$BASE/nongit/Package.swift" <<'EOF'
// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "FinalNoGit", targets: [.executableTarget(name: "FinalNoGit", path: "Sources")])
EOF
printf 'struct FinalNoGitApp {}\n' > "$BASE/nongit/Sources/App.swift"
printf '# No git fixture\n' > "$BASE/nongit/README.md"

cat > "$BASE/big/Package.swift" <<'EOF'
// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "FinalBig", targets: [.executableTarget(name: "FinalBig", path: "Sources")])
EOF
printf 'struct ZZBigMarker0001 {}\n' > "$BASE/big/Sources/ZZBigMarker0001.swift"
python3 - "$BASE/big/Sources" <<'PY'
import pathlib, sys
root = pathlib.Path(sys.argv[1])
for m in range(12):
    d = root / f"Mod{m:02d}"
    d.mkdir(exist_ok=True)
    for n in range(100):
        (d / f"File{m:02d}{n:03d}.swift").write_text(f"struct S{m:02d}{n:03d} {{}}\n")
PY

make_project() {
  local name="$1"
  mkdir -p "$BASE/$name/Sources"
  {
    print -r -- "name: $name"
    print -r -- "options:"
    print -r -- "  deploymentTarget:"
    print -r -- "    macOS: "12.0""
    print -r -- "targets:"
    print -r -- "  $name:"
    print -r -- "    type: tool"
    print -r -- "    platform: macOS"
    print -r -- "    sources:"
    print -r -- "      - Sources"
  } > "$BASE/$name/project.yml"
  (cd "$BASE/$name" && xcodegen generate --quiet > /dev/null)
}
mkdir -p "$BASE/FinalWarnings/Sources" "$BASE/FinalErrors/Sources"
printf 'import Foundation\n\nfunc warn() {\n    let unusedFinal: Int = 42\n}\n\nwarn()\nprint("FinalWarnings ok")\n' > "$BASE/FinalWarnings/Sources/main.swift"
printf 'import Foundation\n\n#error("FinalErrors bad symbol")\nprint("unused")\n' > "$BASE/FinalErrors/Sources/main.swift"
make_project FinalWarnings
make_project FinalErrors

mkdir -p "$BASE/changes/Sources"
cat > "$BASE/changes/Package.swift" <<'EOF'
// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "FinalChanges", targets: [.executableTarget(name: "FinalChanges", path: "Sources")])
EOF
python3 - "$BASE/changes" <<'PY'
import pathlib, sys
root = pathlib.Path(sys.argv[1])
for i in range(1, 31):
    (root / "Sources" / f"Modified{i:02d}.swift").write_text(f"struct Modified{i:02d} {{ let v = 1 }}\n")
PY
git -C "$BASE/changes" init -q -b main
git -C "$BASE/changes" config user.name "Quill E2E"
git -C "$BASE/changes" config user.email "quill-e2e@example.com"
git -C "$BASE/changes" add -A
git -C "$BASE/changes" commit -q -m "Initial commit"
python3 - "$BASE/changes" <<'PY'
import pathlib, sys
root = pathlib.Path(sys.argv[1])
for i in range(1, 31):
    p = root / "Sources" / f"Modified{i:02d}.swift"
    p.write_text(p.read_text().replace("let v = 1", "let v = 2"))
    (root / "Sources" / f"Added{i:02d}.swift").write_text(f"struct Added{i:02d} {{}}\n")
PY
