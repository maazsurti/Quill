#!/bin/zsh
set -eu

BASE="$FIX/references"
mkdir -p "$BASE/Sources"

cat > "$BASE/Package.swift" <<'EOF'
// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "ReferencesFixture", targets: [.target(name: "ReferencesFixture", path: "Sources")])
EOF

cat > "$BASE/Sources/Usage.swift" <<'EOF'
struct ReferenceTarget {
    let value: Int
}

enum Usage {
    static let sharedTarget = ReferenceTarget(value: 1)
    static let firstUse = sharedTarget
    static let secondUse = sharedTarget.value
}
EOF

cat > "$BASE/Sources/Other.swift" <<'EOF'
func otherUse() {
    _ = Usage.sharedTarget
}
EOF

cat > "$BASE/Sources/Unused.swift" <<'EOF'
let declarationOnlyValue = 3
let useOfDeclaration = declarationOnlyValue
EOF
