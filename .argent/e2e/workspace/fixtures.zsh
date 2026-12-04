set -eu
W="$FIX/workspace"
mkdir -p "$W"

make_package() {
  local root="$1"
  local name="$2"
  mkdir -p "$root/Sources" "$root/Sources/$name" "$root/LocalCore/Sources/LocalCore" "$root/LocalCore/Dependencies/NestedKit/Sources/NestedKit" "$root/StrayPackage/Sources/StrayPackage"
  cat > "$root/project.yml" <<YAML
name: $name
options:
  bundleIdPrefix: fixture.workspace
  deploymentTarget:
    macOS: "13.0"
packages:
  LocalCore:
    path: LocalCore
targets:
  $name:
    type: tool
    platform: macOS
    sources:
      - path: Sources
    dependencies:
      - package: LocalCore
        product: LocalCore
schemes:
  $name:
    build:
      targets:
        $name: all
YAML
  cat > "$root/Sources/main.swift" <<SWIFT
print("$name")
SWIFT
  cat > "$root/LocalCore/Package.swift" <<'SWIFT'
// swift-tools-version: 5.9
import PackageDescription
let package = Package(
  name: "LocalCore",
  products: [.library(name: "LocalCore", targets: ["LocalCore"])],
  dependencies: [.package(path: "Dependencies/NestedKit")],
  targets: [.target(name: "LocalCore", dependencies: [.product(name: "NestedKit", package: "NestedKit")])]
)
SWIFT
  cat > "$root/LocalCore/Sources/LocalCore/LocalCore.swift" <<'SWIFT'
public let localCore = 1
SWIFT
  cat > "$root/LocalCore/Dependencies/NestedKit/Package.swift" <<'SWIFT'
// swift-tools-version: 5.9
import PackageDescription
let package = Package(
  name: "NestedKit",
  products: [.library(name: "NestedKit", targets: ["NestedKit"])],
  targets: [.target(name: "NestedKit")]
)
SWIFT
  cat > "$root/LocalCore/Dependencies/NestedKit/Sources/NestedKit/NestedKit.swift" <<'SWIFT'
public let nestedKit = 1
SWIFT
  cat > "$root/StrayPackage/Package.swift" <<'SWIFT'
// swift-tools-version: 5.9
import PackageDescription
let package = Package(
  name: "StrayPackage",
  products: [.library(name: "StrayPackage", targets: ["StrayPackage"])],
  targets: [.target(name: "StrayPackage")]
)
SWIFT
  cat > "$root/StrayPackage/Sources/StrayPackage/StrayPackage.swift" <<'SWIFT'
public let stray = 1
SWIFT
  xcodegen generate -s "$root/project.yml" -p "$root" -q
  mkdir -p "$root/PackageHost.xcodeproj/project.xcworkspace/xcshareddata/swiftpm"
  cat > "$root/PackageHost.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved" <<'JSON'
{
  "pins" : [
    {
      "identity" : "alamofire",
      "kind" : "remoteSourceControl",
      "location" : "https://github.com/Alamofire/Alamofire.git",
      "state" : {
        "revision" : "a1b2c3d4e5f60718293a4b5c6d7e8f9012345678",
        "version" : "5.10.2"
      }
    },
    {
      "identity" : "swiftterm",
      "kind" : "remoteSourceControl",
      "location" : "https://github.com/migueldeicaza/SwiftTerm.git",
      "state" : {
        "revision" : "b2c3d4e5f60718293a4b5c6d7e8f9012345678c3d4e5f",
        "version" : "1.10.0"
      }
    }
  ],
  "version" : 2
}
JSON
}

make_plain() {
  local root="$1"
  local name="$2"
  mkdir -p "$root/Sources"
  cat > "$root/project.yml" <<YAML
name: $name
options:
  bundleIdPrefix: fixture.workspace
  deploymentTarget:
    macOS: "13.0"
targets:
  $name:
    type: tool
    platform: macOS
    sources:
      - path: Sources
schemes:
  $name:
    build:
      targets:
        $name: all
YAML
  printf 'print("%s")
' "$name" > "$root/Sources/main.swift"
  xcodegen generate -s "$root/project.yml" -p "$root" -q
}

make_package "$W/packages" PackageHost

make_plain "$W/no-packages" NoPackages

mkdir -p "$W/schemes/Sources"
cat > "$W/schemes/project.yml" <<'YAML'
name: SchemeHost
options:
  bundleIdPrefix: fixture.workspace
  deploymentTarget:
    macOS: "13.0"
targets:
  Alpha:
    type: tool
    platform: macOS
    sources:
      - path: Sources
  Beta:
    type: tool
    platform: macOS
    sources:
      - path: Sources
  Gamma:
    type: tool
    platform: macOS
    sources:
      - path: Sources
schemes:
  Alpha:
    build:
      targets:
        Alpha: all
  Beta:
    build:
      targets:
        Beta: all
  Gamma:
    build:
      targets:
        Gamma: all
YAML
printf 'print("alpha")
' > "$W/schemes/Sources/main.swift"
xcodegen generate -s "$W/schemes/project.yml" -p "$W/schemes" -q
python3 - "$W/schemes/SchemeHost.xcodeproj" "$USER" <<'PY'
import plistlib, pathlib, sys
root = pathlib.Path(sys.argv[1]) / "xcuserdata" / (sys.argv[2] + ".xcuserdatad") / "xcschemes"
root.mkdir(parents=True, exist_ok=True)
state = {}
for name, hint, shown in (("Gamma", 0, True), ("Alpha", 1, True), ("Beta", 2, False)):
    state[name + ".xcscheme_^#shared#^_"] = {"orderHint": hint, "isShown": shown}
data = {"SchemeUserState": state, "SuppressBuildableAutocreation": {}}
(root / "xcschememanagement.plist").write_bytes(plistlib.dumps(data))
PY

make_plain "$W/single-scheme" SingleScheme

mkdir -p "$W/no-scheme"
cat > "$W/no-scheme/project.yml" <<'YAML'
name: EmptyHost
options:
  bundleIdPrefix: fixture.workspace
  deploymentTarget:
    macOS: "13.0"
YAML
xcodegen generate -s "$W/no-scheme/project.yml" -p "$W/no-scheme" -q

mkdir -p "$W/icons/Sources" "$W/icons/Assets.xcassets" "$W/icons/.git" "$W/icons/node_modules" "$W/icons/build" "$W/icons/Pods" "$W/icons/Carthage" "$W/icons/__pycache__"
cat > "$W/icons/project.yml" <<'YAML'
name: IconHost
options:
  bundleIdPrefix: fixture.workspace
  deploymentTarget:
    macOS: "13.0"
targets:
  IconHost:
    type: tool
    platform: macOS
    sources:
      - path: Sources
schemes:
  IconHost:
    build:
      targets:
        IconHost: all
YAML
printf 'print("icons")
' > "$W/icons/Sources/main.swift"
xcodegen generate -s "$W/icons/project.yml" -p "$W/icons" -q
for name in config.json Info.plist workflow.yml README.md photo.png logo.svg App.entitlements Localizable.xcstrings Localizable.strings build.sh index.html theme.css app.js AppDelegate.m Bridge.h Package.resolved Program.cs App.SWIFT .gitignore LICENSE notes.zzz; do
  printf 'fixture\n' > "$W/icons/$name"
done
for folder in .git node_modules build Pods Carthage __pycache__; do
  printf 'fixture\n' > "$W/icons/$folder/hidden.txt"
done
