#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

APP_VERSION="${APP_VERSION:-$(tr -d '[:space:]' < "$ROOT_DIR/VERSION" 2>/dev/null || echo "1.1.0")}"
APP_VERSION="${APP_VERSION#v}"
if [[ -z "${BUILD_NUMBER:-}" ]]; then
  COMMIT_COUNT="$(git -C "$ROOT_DIR" rev-list --count HEAD 2>/dev/null || echo "1")"
  if [[ -n "$(git -C "$ROOT_DIR" status --porcelain 2>/dev/null || true)" ]]; then
    BUILD_NUMBER=$((COMMIT_COUNT + 1))
  else
    BUILD_NUMBER="$COMMIT_COUNT"
  fi
fi

BUILD_DIR="$ROOT_DIR/build/ios"
DERIVED_DIR="$BUILD_DIR/DerivedData"
IPA_NAME="KPAttendance-v${APP_VERSION}-unsigned.ipa"
IPA_PATH="$ROOT_DIR/build/$IPA_NAME"

if ! xcodebuild -version >/dev/null 2>&1; then
  echo "Error: Full Xcode (with iPhoneOS SDK) is required to build an iOS .ipa."
  echo "Install Xcode from the Mac App Store, select it with:"
  echo "  sudo xcode-select -s /Applications/Xcode.app/Contents/Developer"
  echo "Then re-run ./scripts/build_ipa.sh"
  exit 1
fi

if ! xcrun --sdk iphoneos --show-sdk-path >/dev/null 2>&1; then
  echo "Error: iPhoneOS SDK not found. Ensure iOS platform support is installed in Xcode."
  exit 1
fi

if command -v xcodegen >/dev/null 2>&1; then
  echo "Refreshing KPAttendanceiOS.xcodeproj via xcodegen..."
  xcodegen generate --spec "$ROOT_DIR/project.yml"
fi

rm -rf "$BUILD_DIR"
mkdir -p "$BUILD_DIR"

echo "Building unsigned iOS app + Widget/LiveActivity extension (v$APP_VERSION build $BUILD_NUMBER)..."
xcodebuild \
  -project "$ROOT_DIR/KPAttendanceiOS.xcodeproj" \
  -scheme KPAttendanceiOS \
  -configuration Release \
  -sdk iphoneos \
  -destination "generic/platform=iOS" \
  -derivedDataPath "$DERIVED_DIR" \
  MARKETING_VERSION="$APP_VERSION" \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  clean build

APP_PATH="$DERIVED_DIR/Build/Products/Release-iphoneos/KPAttendance.app"
if [[ ! -d "$APP_PATH" ]]; then
  echo "Error: Built iOS .app not found at $APP_PATH"
  exit 1
fi

PAYLOAD_DIR="$BUILD_DIR/Payload"
rm -rf "$PAYLOAD_DIR" "$IPA_PATH" "$ROOT_DIR"/build/KPAttendance*unsigned.ipa
mkdir -p "$PAYLOAD_DIR"
cp -R "$APP_PATH" "$PAYLOAD_DIR/KPAttendance.app"

echo "Packaging unsigned IPA for Feather sideloading..."
(cd "$BUILD_DIR" && zip -qry "$IPA_PATH" Payload)

echo "Built unsigned IPA: $IPA_PATH"
echo "Import this file into Feather on your iPhone to sign & install."
