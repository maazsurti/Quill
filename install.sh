#!/bin/sh
set -e
cd "$(dirname "$0")"

APP=Quill.app
DMG=dist/Quill.dmg

xcodebuild -project Quill.xcodeproj -scheme Quill \
  -configuration Release -destination 'platform=macOS' \
  -derivedDataPath .build build -quiet

STAGE=$(mktemp -d)
cp -R ".build/Build/Products/Release/$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
mkdir -p dist
hdiutil create -volname Quill -srcfolder "$STAGE" -ov -format UDZO "$DMG" -quiet
mv "$STAGE" ~/.Trash/"quill-dmg-stage-$(date +%s)"

for PID in $(pgrep -f "/Applications/$APP/Contents/MacOS/Quill"); do
  kill -TERM "$PID" 2>/dev/null || true
done
while pgrep -f "/Applications/$APP/Contents/MacOS/Quill" >/dev/null; do sleep 0.2; done

MOUNT=$(mktemp -d)
hdiutil attach "$DMG" -nobrowse -readonly -mountpoint "$MOUNT" -quiet
if [ -d "/Applications/$APP" ]; then
  mv "/Applications/$APP" ~/.Trash/"Quill-$(date +%s).app"
fi
ditto "$MOUNT/$APP" "/Applications/$APP"
hdiutil detach "$MOUNT" -quiet
rmdir "$MOUNT"

echo "Built $DMG and installed /Applications/$APP"
