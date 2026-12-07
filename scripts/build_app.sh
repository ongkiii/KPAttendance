#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="KP Attendance"
BUNDLE_DIR="$ROOT_DIR/build/$APP_NAME.app"
ZIP_PATH="$ROOT_DIR/build/KPAttendance-macOS.zip"
CONTENTS_DIR="$BUNDLE_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

cd "$ROOT_DIR"

APP_VERSION="${APP_VERSION:-$(tr -d '[:space:]' < "$ROOT_DIR/VERSION" 2>/dev/null || echo "1.1.0")}"
APP_VERSION="${APP_VERSION#v}"
BUILD_NUMBER="${BUILD_NUMBER:-$(git -C "$ROOT_DIR" rev-list --count HEAD 2>/dev/null || echo "1")}"

# If CommandLineTools is active and MacOSX26.5.sdk is available (without Xcode's SwiftUIMacros),
# use MacOSX26.5.sdk so SwiftUI compiles cleanly with Apple Command Line Tools.
if [[ -z "${SDKROOT:-}" ]] && [[ "$(xcode-select -p 2>/dev/null || true)" == "/Library/Developer/CommandLineTools" ]]; then
  if [[ -d "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk" ]]; then
    export SDKROOT="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
  fi
fi

echo "Building macOS release binary (v$APP_VERSION build $BUILD_NUMBER)..."
swift build -c release

BIN_PATH="$(swift build -c release --show-bin-path)/KPAttendanceApp"
if [[ ! -f "$BIN_PATH" ]]; then
  echo "Error: executable not found at $BIN_PATH"
  exit 1
fi

echo "Assembling $BUNDLE_DIR..."
rm -rf "$BUNDLE_DIR" "$ZIP_PATH"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_PATH" "$MACOS_DIR/KPAttendanceApp"

# Generate app icon (.icns) using Swift + iconutil if available
if command -v iconutil >/dev/null 2>&1; then
  ICONSET_DIR="$ROOT_DIR/build/AppIcon.iconset"
  rm -rf "$ICONSET_DIR"
  mkdir -p "$ICONSET_DIR"
  swift "$ROOT_DIR/scripts/generate_icon.swift" "$ICONSET_DIR"
  iconutil -c icns "$ICONSET_DIR" -o "$RESOURCES_DIR/AppIcon.icns"
  rm -rf "$ICONSET_DIR"
fi

cat > "$CONTENTS_DIR/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>KP Attendance</string>
    <key>CFBundleExecutable</key>
    <string>KPAttendanceApp</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.angkit.KPAttendance</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>KP Attendance</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

echo "Ad-hoc signing app bundle..."
codesign --force --deep --sign - "$BUNDLE_DIR"

if command -v ditto >/dev/null 2>&1; then
  ditto -c -k --sequesterRsrc --keepParent "$BUNDLE_DIR" "$ZIP_PATH"
  echo "Packaged: $ZIP_PATH"
fi

echo "Built: $BUNDLE_DIR"
