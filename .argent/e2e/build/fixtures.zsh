set -e
mkdir -p "$FIX/build"

make_project() {
  local name="$1"
  local delay="$2"
  mkdir -p "$FIX/build/$name/Sources"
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
    if [[ -n "$delay" ]]; then
      print -r -- "    preBuildScripts:"
      print -r -- "      - name: Delay"
      print -r -- "        script: sleep 12"
    fi
  } > "$FIX/build/$name/project.yml"
  (cd "$FIX/build/$name" && xcodegen generate --quiet > /dev/null)
}

for name in BuildGood BuildErrors BuildWarnings BuildFixable BuildSlow; do
  mkdir -p "$FIX/build/$name/Sources"
done
printf 'import Foundation\n\nprint("BuildGood ok")\n' > "$FIX/build/BuildGood/Sources/main.swift"
printf 'import Foundation\n\nlet answer: Int = "not an integer"\n\nprint(answer)\n' > "$FIX/build/BuildFixable/Sources/main.swift"
printf 'import Foundation\n\n#error("Line 3: bad symbol")\n\nprint("unused")\n' > "$FIX/build/BuildErrors/Sources/main.swift"
printf 'import Foundation\n\nfunc broken() {\n    #error("Line 4: bad symbol")\n}\n' > "$FIX/build/BuildErrors/Sources/Other.swift"
printf 'import Foundation\n\nfunc warn() {\n    let unused: Int = 42\n}\n\nwarn()\n' > "$FIX/build/BuildWarnings/Sources/main.swift"
printf 'import Foundation\n\nprint("BuildSlow ok")\n' > "$FIX/build/BuildSlow/Sources/main.swift"

make_project BuildGood ""
make_project BuildErrors ""
make_project BuildWarnings ""
make_project BuildFixable ""
make_project BuildSlow "delay"

mkdir -p "$FIX/build/BuildNoScheme/BuildNoScheme.xcodeproj"
printf 'this is not a pbxproj\n' > "$FIX/build/BuildNoScheme/BuildNoScheme.xcodeproj/project.pbxproj"
