set -e
mkdir -p "$FIX/terminal/repo" "$FIX/terminal/unicode ünicode 空格" "$FIX/terminal/broken/Broken.xcodeproj" "$FIX/terminal/broken/Sources" "$FIX/terminal/broken2/Broken.xcodeproj" "$FIX/terminal/broken2/Sources" "$FIX/terminal/markers"
git -C "$REPO" archive HEAD | tar -x -C "$FIX/terminal/repo"
git -C "$REPO" archive HEAD | tar -x -C "$FIX/terminal/unicode ünicode 空格"
printf 'this is not a pbxproj' > "$FIX/terminal/broken/Broken.xcodeproj/project.pbxproj"
printf 'print("hello")\n' > "$FIX/terminal/broken/Sources/main.swift"
cp "$FIX/terminal/broken/Broken.xcodeproj/project.pbxproj" "$FIX/terminal/broken2/Broken.xcodeproj/project.pbxproj"
printf 'print("hello 2")\n' > "$FIX/terminal/broken2/Sources/main.swift"
: > "$FIX/terminal/markers/.keep"
