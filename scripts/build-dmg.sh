#!/usr/bin/env bash
set -euo pipefail

APP_NAME="AiUsageBar"
PROJECT="AiUsageBar.xcodeproj"
SCHEME="AiUsageBar"
CONFIGURATION="Release"
DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-13.0}"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build/dmg"
DERIVED_DATA="$BUILD_DIR/DerivedData"
DMG_ROOT="$BUILD_DIR/dmgroot"
DIST_DIR="$ROOT_DIR/dist"

if [[ -z "${DEVELOPER_DIR:-}" ]]; then
  if [[ -d "/Applications/Xcode.app/Contents/Developer" ]]; then
    DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
  elif [[ -d "/Applications/Xcode-beta.app/Contents/Developer" ]]; then
    DEVELOPER_DIR="/Applications/Xcode-beta.app/Contents/Developer"
  else
    echo "error: no Xcode found in /Applications (looked for Xcode.app and Xcode-beta.app)" >&2
    echo "       install Xcode or set DEVELOPER_DIR explicitly" >&2
    exit 1
  fi
fi
export DEVELOPER_DIR

cd "$ROOT_DIR"

echo "Building $APP_NAME ($CONFIGURATION)..."
xcodebuild \
  -project "$PROJECT" \
  -scheme "$SCHEME" \
  -configuration "$CONFIGURATION" \
  -destination "platform=macOS" \
  -derivedDataPath "$DERIVED_DATA" \
  CODE_SIGN_STYLE=Manual \
  CODE_SIGN_IDENTITY=- \
  DEVELOPMENT_TEAM= \
  MACOSX_DEPLOYMENT_TARGET="$DEPLOYMENT_TARGET" \
  build

APP_PATH="$DERIVED_DATA/Build/Products/$CONFIGURATION/$APP_NAME.app"

if [[ ! -d "$APP_PATH" ]]; then
  echo "error: expected app not found at $APP_PATH" >&2
  exit 1
fi

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_PATH/Contents/Info.plist" 2>/dev/null || true)"
BUILD_NUMBER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP_PATH/Contents/Info.plist" 2>/dev/null || true)"
VERSION="${VERSION:-1.0}"

DMG_NAME="$APP_NAME-$VERSION"
if [[ -n "$BUILD_NUMBER" && "$BUILD_NUMBER" != "$VERSION" ]]; then
  DMG_NAME="$DMG_NAME-build-$BUILD_NUMBER"
fi

DMG_PATH="$DIST_DIR/$DMG_NAME.dmg"

echo "Preparing DMG contents..."
rm -rf "$DMG_ROOT"
mkdir -p "$DMG_ROOT" "$DIST_DIR"

ditto "$APP_PATH" "$DMG_ROOT/$APP_NAME.app"
ln -s /Applications "$DMG_ROOT/Applications"

echo "Creating $DMG_PATH..."
hdiutil create \
  -volname "$APP_NAME" \
  -srcfolder "$DMG_ROOT" \
  -ov \
  -format UDZO \
  "$DMG_PATH"

echo
echo "Created:"
echo "  $DMG_PATH"
echo
echo "This DMG is suitable for sharing directly with a teammate."
echo "It uses ad hoc signing, so no Apple Developer certificate is required."
echo "Because it is not notarized for public distribution, macOS may warn on first open."
echo "If needed, your teammate can right-click the app and choose Open."
