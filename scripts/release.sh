#!/bin/sh
set -eu
cd "$(dirname "$0")/.."

APP_NAME=Quill
SCHEME=Quill
IDENTITY="Developer ID Application: RCD WEB DESIGN AND MANAGEMENT COMPANY (3Z59KNR7ZY)"
NOTARY_PROFILE=${NOTARY_PROFILE:-quill-notary}
DERIVED_DATA=.build/release
ENTITLEMENTS=Quill/Resources/Quill.entitlements

if [ -n "${ASC_KEY_PATH:-}" ]; then
  : "${ASC_KEY_ID:?ASC_KEY_ID is required with ASC_KEY_PATH}"
  : "${ASC_ISSUER_ID:?ASC_ISSUER_ID is required with ASC_KEY_PATH}"
fi

notary() {
  if [ -n "${ASC_KEY_PATH:-}" ]; then
    xcrun notarytool "$@" --key "$ASC_KEY_PATH" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID"
  else
    xcrun notarytool "$@" --keychain-profile "$NOTARY_PROFILE"
  fi
}

if ! security find-identity -v -p codesigning | grep -qF "$IDENTITY"; then
  echo "Missing signing identity: $IDENTITY" >&2
  exit 1
fi

if ! notary history >/dev/null 2>&1; then
  echo "Notary credentials failed for profile $NOTARY_PROFILE." >&2
  echo "Set ASC_KEY_PATH, ASC_KEY_ID and ASC_ISSUER_ID, or run:" >&2
  echo "  xcrun notarytool store-credentials $NOTARY_PROFILE --key <p8-path> --key-id <key-id> --issuer <issuer-id>" >&2
  exit 1
fi

if pgrep -x xcodebuild >/dev/null 2>&1; then
  echo "Waiting for running xcodebuild processes to finish"
  while pgrep -x xcodebuild >/dev/null 2>&1; do
    sleep 5
  done
fi

echo "Building $APP_NAME $SCHEME Release"
xcodebuild -project Quill.xcodeproj -scheme "$SCHEME" \
  -configuration Release -destination 'platform=macOS' \
  -derivedDataPath "$DERIVED_DATA" CODE_SIGNING_ALLOWED=NO build -quiet

APP="$DERIVED_DATA/Build/Products/Release/$APP_NAME.app"
VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")
DMG="dist/$APP_NAME-$VERSION.dmg"

sign() {
  codesign --force --timestamp --options runtime --sign "$IDENTITY" "$@"
}

echo "Signing nested code"
find "$APP/Contents" -type f | while IFS= read -r FILE; do
  case "$FILE" in
    "$APP/Contents/MacOS/$APP_NAME") continue ;;
  esac
  [ -x "$FILE" ] || continue
  file "$FILE" | grep -q Mach-O || continue
  sign "$FILE"
done

find "$APP/Contents" -depth -type d \
  \( -name '*.framework' -o -name '*.appex' -o -name '*.xpc' -o -name '*.app' \) |
while IFS= read -r BUNDLE; do
  sign "$BUNDLE"
done

find "$APP/Contents" -depth -type d -name '*.bundle' | while IFS= read -r BUNDLE; do
  find "$BUNDLE" -type f -exec file {} + | grep -q Mach-O || continue
  sign "$BUNDLE"
done

echo "Signing $APP_NAME.app"
codesign --force --timestamp --options runtime \
  --entitlements "$ENTITLEMENTS" --sign "$IDENTITY" "$APP"
codesign --verify --strict --verbose=2 "$APP"

STAGE=$(mktemp -d)
RESULT=$(mktemp)
trap 'rm -rf "$STAGE" "$RESULT"' EXIT

ditto "$APP" "$STAGE/$APP_NAME.app"
ln -s /Applications "$STAGE/Applications"
mkdir -p dist
hdiutil create -volname "$APP_NAME" -srcfolder "$STAGE" -ov -format UDZO "$DMG" -quiet
codesign --force --timestamp --sign "$IDENTITY" "$DMG"

echo "Submitting $DMG for notarization"
notary submit "$DMG" --wait --output-format json > "$RESULT"
SUBMISSION=$(plutil -extract id raw -o - "$RESULT")
STATUS=$(plutil -extract status raw -o - "$RESULT")
echo "Submission $SUBMISSION: $STATUS"

if [ "$STATUS" != Accepted ]; then
  plutil -extract message raw -o - "$RESULT" >&2 || true
  exit 1
fi

xcrun stapler staple "$DMG"
xcrun stapler validate "$DMG"
spctl --assess --type install --verbose=2 "$DMG"

echo "$DMG"
shasum -a 256 "$DMG"
