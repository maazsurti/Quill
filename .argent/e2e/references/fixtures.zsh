#!/bin/zsh
set -eu

BASE="$FIX/references"
mkdir -p "$BASE/Sources"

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

cat > "$BASE/Sources/Helper.swift" <<'EOF'
func helperUse(_ target: ReferenceTarget) -> Int {
    _ = Usage.sharedTarget
    return target.value
}
EOF

cat > "$BASE/Sources/Unused.swift" <<'EOF'
let declarationOnlyValue = 3
let useOfDeclaration = declarationOnlyValue
EOF

cat > "$BASE/Sources/main.swift" <<'EOF'
import Foundation

let target = ReferenceTarget(value: 1)
print(target.value)
EOF

cd "$BASE"
xcrun xcodeproj init ReferencesFixture.xcodeproj
xcrun xcodeproj target add ReferencesFixture --product-type application
xcrun xcodeproj target phase add --target ReferencesFixture sources
xcrun xcodeproj target phase add --target ReferencesFixture resources
for file in Usage.swift Other.swift Helper.swift Unused.swift main.swift; do
  xcrun xcodeproj group add-file "Sources/$file" --group /
done
for file in Usage.swift Other.swift Helper.swift Unused.swift main.swift; do
  xcrun xcodeproj group include "$file" --group / --target ReferencesFixture --phase 1
done
xcrun xcodeproj setting set --target ReferencesFixture SDKROOT iphoneos
xcrun xcodeproj setting set --target ReferencesFixture SUPPORTED_PLATFORMS "iphoneos iphonesimulator"
xcrun xcodeproj setting set --target ReferencesFixture IPHONEOS_DEPLOYMENT_TARGET 18.0
xcrun xcodeproj setting set --target ReferencesFixture SWIFT_VERSION 6.0
xcrun xcodeproj setting set --target ReferencesFixture PRODUCT_BUNDLE_IDENTIFIER fixture.references
xcrun xcodeproj setting set --target ReferencesFixture CODE_SIGNING_ALLOWED NO
xcrun xcodeproj setting set --target ReferencesFixture GENERATE_INFOPLIST_FILE YES
xcrun xcodeproj setting set --target ReferencesFixture TARGETED_DEVICE_FAMILY 1
