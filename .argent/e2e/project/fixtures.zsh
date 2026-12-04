set -u
FIX=${FIX:?}
REPO=${REPO:?}

mkdir -p "$FIX/project/Taken" "$FIX/project/TestResultsFixture/Sources" "$FIX/project/TestResultsFixture/Tests" "$FIX/project/DestinationsFixture/Sources"

stale=$(xcrun simctl list devices 2>/dev/null | awk -F'[()]' '/Quill Test E2E/ {print $2; exit}')
[[ -n "$stale" ]] && xcrun simctl delete "$stale" 2>/dev/null || true
printf 'existing folder\n' > "$FIX/project/Taken/README.md"

defaults write app.quill.Quill.e2e Quill.newProjectLocation "$FIX/project"

cat > "$FIX/project/DestinationsFixture/project.yml" <<'YAML'
name: DestinationsFixture
options:
  deploymentTarget:
    macOS: "13.0"
configs:
  Debug: debug
  Release: release
settings:
  base:
    CODE_SIGN_IDENTITY: "-"
    CODE_SIGNING_ALLOWED: NO
    SWIFT_VERSION: "5.0"
targets:
  DestinationsFixture:
    type: application
    platform: macOS
    sources:
      - path: Sources
    settings:
      base:
        GENERATE_INFOPLIST_FILE: YES
        PRODUCT_BUNDLE_IDENTIFIER: fixture.destinations
        SUPPORTED_PLATFORMS: "macosx iphonesimulator"
YAML

cat > "$FIX/project/DestinationsFixture/Sources/App.swift" <<'SWIFT'
import SwiftUI

@main
struct DestinationsFixture: App {
    var body: some Scene {
        WindowGroup { Text("Fixture") }
    }
}
SWIFT

cat > "$FIX/project/TestResultsFixture/project.yml" <<'YAML'
name: FixtureTests
options:
  generateSchemes: false
  deploymentTarget:
    macOS: "14.0"
configs:
  Debug: debug
  Release: release
settings:
  base:
    CODE_SIGN_IDENTITY: "-"
    CODE_SIGNING_ALLOWED: NO
    SWIFT_VERSION: "5.0"
    SDKROOT: macosx
    SUPPORTED_PLATFORMS: macosx
targets:
  FixtureLib:
    type: framework
    platform: macOS
    sources:
      - path: Sources
  FixtureTests:
    type: bundle.unit-test
    platform: macOS
    sources:
      - path: Tests
    dependencies:
      - target: FixtureLib
schemes:
  FixtureTests:
    build:
      targets:
        FixtureLib: [build]
        FixtureTests: [test]
    run:
      config: Debug
    test:
      config: Debug
      targets:
        - FixtureTests
YAML

cat > "$FIX/project/TestResultsFixture/Sources/FixtureValue.swift" <<'SWIFT'
public enum FixtureValue {
    public static let one = 1
}
SWIFT

cat > "$FIX/project/TestResultsFixture/Tests/FixtureTests.swift" <<'SWIFT'
import XCTest
import FixtureLib

final class FixtureTests: XCTestCase {
    func testPassesFirst() throws {
        XCTAssertEqual(FixtureValue.one, 1)
    }

    func testPassesSecond() {
        XCTAssertTrue(true)
    }

    func testFailsOnPurpose() {
        XCTAssertEqual(2, 3, "Two should not equal three")
    }
}
SWIFT

for project in "$FIX/project/TestResultsFixture" "$FIX/project/DestinationsFixture"; do
  (cd "$project" && xcodegen generate >/dev/null 2>&1)
done
