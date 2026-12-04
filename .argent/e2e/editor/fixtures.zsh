#!/bin/zsh
set -eu

BASE="$FIX/editor"
mkdir -p "$BASE/tabs/Sources/Alpha" "$BASE/tabs/Sources/Beta" \
  "$BASE/finder/Sources/Deep/Nested" "$BASE/finder/Sources/Resources" \
  "$BASE/finder/.git" "$BASE/finder/DerivedData" "$BASE/finder/Web/node_modules/pkg" \
  "$BASE/finder/App/__pycache__" "$BASE/languages/Sources" "$BASE/lsp/Sources"

cat > "$BASE/tabs/Package.swift" <<'EOF'
// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "TabsFixture", targets: [.executableTarget(name: "TabsFixture", path: "Sources")])
EOF
printf 'struct AlphaShared { let text = "alpha" }\n' > "$BASE/tabs/Sources/Alpha/Shared.swift"
printf 'struct BetaShared { let text = "beta" }\n' > "$BASE/tabs/Sources/Beta/Shared.swift"
printf '# Tabs notes\n\nAlpha and Beta both define Shared.swift.\n' > "$BASE/tabs/Notes.md"

cat > "$BASE/finder/Package.swift" <<'EOF'
// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "FinderFixture", targets: [.executableTarget(name: "FinderFixture", path: "Sources")])
EOF
printf 'struct ContentView {}\n' > "$BASE/finder/Sources/ContentView.swift"
printf 'struct Xcontentview {}\n' > "$BASE/finder/Sources/Xcontentview.swift"
printf 'struct Sample {}\n' > "$BASE/finder/Sources/Sample.swift"
printf 'struct SAAAmple {}\n' > "$BASE/finder/Sources/SAAAmple.swift"
printf 'struct DeepTarget {}\n' > "$BASE/finder/Sources/Deep/Nested/DeepTarget.swift"
printf 'struct UnicodeFile {}\n' > "$BASE/finder/Sources/Ünicode_文件.swift"
printf 'resource\n' > "$BASE/finder/Sources/Resources/Logo.txt"
printf 'secret\n' > "$BASE/finder/.git/config"
printf 'junk\n' > "$BASE/finder/.DS_Store"
printf 'struct HiddenThing {}\n' > "$BASE/finder/DerivedData/Thing.swift"
printf 'module\n' > "$BASE/finder/Web/node_modules/pkg/index.js"
printf 'cache\n' > "$BASE/finder/App/__pycache__/Thing.pyc"

cat > "$BASE/languages/Package.swift" <<'EOF'
// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "LanguagesFixture", targets: [.executableTarget(name: "LanguagesFixture", path: "Sources")])
EOF
printf 'struct Highlighted { let value: Int = 7 }\n' > "$BASE/languages/Sources/Highlighted.swift"
printf '{"key": [1, true, null]}\n' > "$BASE/languages/Sources/data.json"
printf 'title: Quill\ncount: 2\n' > "$BASE/languages/Sources/config.yaml"
printf '# Heading\n\nSome **marked** text.\n' > "$BASE/languages/Sources/notes.md"
printf '#!/bin/sh\necho "shell"\n' > "$BASE/languages/Sources/script.sh"

cat > "$BASE/lsp/Package.swift" <<'EOF'
// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "DefinitionFixture", targets: [.executableTarget(name: "DefinitionFixture", path: "Sources")])
EOF
cat > "$BASE/lsp/Sources/Definitions.swift" <<'EOF'
struct CrossFileDefinition {}
EOF
cat > "$BASE/lsp/Sources/SameFile.swift" <<'EOF'
let first = sameFileValue
let sameFileValue = 41
EOF
printf 'let value = CrossFileDefinition()\nlet missing = definitionWarmupSymbol\n' > "$BASE/lsp/Sources/CrossFile.swift"
printf 'let unknown = totallyUnknownSymbol\n' > "$BASE/lsp/Sources/NoDefinition.swift"
