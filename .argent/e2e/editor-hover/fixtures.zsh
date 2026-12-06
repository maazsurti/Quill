#!/bin/zsh
set -eu

BASE="$FIX/editor-hover"
mkdir -p "$BASE/target/Sources"

cat > "$BASE/target/Package.swift" <<'EOF'
// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "HoverFixture", targets: [.executableTarget(name: "HoverFixture", path: "Sources")])
EOF
cat > "$BASE/target/Sources/HoverValues.swift" <<'EOF'
/// A measurement of how far an item has travelled.
///
/// Use a `Measurement` when comparing distances without
/// converting units by hand.
///
/// - Parameters:
///   - value: The distance in metres.
///   - unit: The unit the value is expressed in.
/// - Returns: A measurement scaled to the requested unit.
/// - Throws: An error when the unit is invalid.
func measure(value: Double, unit: String) throws -> Measurement {
    Measurement(value: value, unit: unit)
}

struct Measurement {
    let value: Double
    let unit: String
}

func plainTarget(value: Int) -> Int {
    value
}

func overloaded(value: Int) -> Int {
    value
}

func overloaded(value: String) -> String {
    value
}
EOF
cat > "$BASE/target/Sources/main.swift" <<'EOF'
_ = try? measure(value: 1, unit: "m")
_ = Measurement(value: 2, unit: "m")
_ = plainTarget(value: 3)
_ = overloaded(value: 1)
let broken: Int = "text"
 
EOF
