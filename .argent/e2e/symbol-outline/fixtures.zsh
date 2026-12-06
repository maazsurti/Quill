#!/bin/zsh
set -eu

BASE="$FIX/symbol-outline"
mkdir -p "$BASE/lsp/Sources"

cat > "$BASE/lsp/Package.swift" <<'EOF'
// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "SymbolOutlineFixture", targets: [.executableTarget(name: "SymbolOutlineFixture", path: "Sources")])
EOF

cat > "$BASE/lsp/Sources/OutlineFixture.swift" <<'EOF'
protocol Speaker {
    func speak()
}

struct OutlineFixture: Speaker {
    let marker = 11

    func speak() {
        print(marker)
    }
}

enum OutlineMode {
    case first
    case second
}
EOF

printf 'Plain text has no document symbols.\n' > "$BASE/lsp/Sources/Notes.txt"
