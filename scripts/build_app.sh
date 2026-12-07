#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

APP_VERSION="${APP_VERSION:-$(tr -d '[:space:]' < "$ROOT_DIR/VERSION" 2>/dev/null || echo "1.1.3")}"
APP_VERSION="${APP_VERSION#v}"
if [[ -z "${BUILD_NUMBER:-}" ]]; then
  COMMIT_COUNT="$(git -C "$ROOT_DIR" rev-list --count HEAD 2>/dev/null || echo "1")"
  if [[ -n "$(git -C "$ROOT_DIR" status --porcelain 2>/dev/null || true)" ]]; then
    BUILD_NUMBER=$((COMMIT_COUNT + 1))
  else
    BUILD_NUMBER="$COMMIT_COUNT"
  fi
fi

APP_NAME="KP Attendance"
BUNDLE_DIR="$ROOT_DIR/build/$APP_NAME.app"
ZIP_NAME="KPAttendance-v${APP_VERSION}-macOS.zip"
ZIP_PATH="$ROOT_DIR/build/$ZIP_NAME"
CONTENTS_DIR="$BUNDLE_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
PLUGINS_DIR="$CONTENTS_DIR/PlugIns"
WIDGET_BUNDLE="$PLUGINS_DIR/KPAttendanceMacWidgets.appex"
WIDGET_CONTENTS="$WIDGET_BUNDLE/Contents"
WIDGET_MACOS="$WIDGET_CONTENTS/MacOS"

# If CommandLineTools is active and MacOSX26.5.sdk is available (without Xcode's SwiftUIMacros),
# use MacOSX26.5.sdk so SwiftUI compiles cleanly with Apple Command Line Tools.
if [[ -z "${SDKROOT:-}" ]] && [[ "$(xcode-select -p 2>/dev/null || true)" == "/Library/Developer/CommandLineTools" ]]; then
  if [[ -d "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk" ]]; then
    export SDKROOT="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
  fi
fi

EFFECTIVE_SDK="${SDKROOT:-$(xcrun --sdk macosx --show-sdk-path)}"
ARCH="$(uname -m)"

echo "Building macOS release binary (v$APP_VERSION build $BUILD_NUMBER)..."
swift build -c release

BIN_DIR="$(swift build -c release --show-bin-path)"
BIN_PATH="$BIN_DIR/KPAttendanceApp"
if [[ ! -f "$BIN_PATH" ]]; then
  echo "Error: executable not found at $BIN_PATH"
  exit 1
fi

CORE_SWIFTMODULE="$(find "$BIN_DIR" -maxdepth 4 -name 'KPAttendanceCore.swiftmodule' 2>/dev/null | head -n 1 || true)"
if [[ -z "$CORE_SWIFTMODULE" ]]; then
  CORE_SWIFTMODULE="$(find "$ROOT_DIR/.build" -maxdepth 5 -name 'KPAttendanceCore.swiftmodule' 2>/dev/null | head -n 1 || true)"
fi
if [[ -z "$CORE_SWIFTMODULE" ]]; then
  echo "Error: KPAttendanceCore.swiftmodule not found under $BIN_DIR or $ROOT_DIR/.build"
  exit 1
fi
CORE_INC_DIR="$(dirname "$CORE_SWIFTMODULE")"

CORE_LINK_ARGS=()
CORE_ARCHIVE="$(find "$BIN_DIR" -maxdepth 4 -name 'libKPAttendanceCore.a' 2>/dev/null | head -n 1 || true)"
if [[ -n "$CORE_ARCHIVE" ]]; then
  CORE_LINK_ARGS=(-L "$(dirname "$CORE_ARCHIVE")" -lKPAttendanceCore)
else
  CORE_OBJ="$(find "$BIN_DIR" -maxdepth 4 -name 'KPAttendanceCore.o' 2>/dev/null | head -n 1 || true)"
  if [[ -n "$CORE_OBJ" ]]; then
    CORE_LINK_ARGS=("$CORE_OBJ")
  else
    while IFS= read -r obj; do
      CORE_LINK_ARGS+=("$obj")
    done < <(find "$BIN_DIR/KPAttendanceCore.build" -name '*.o' 2>/dev/null || true)
  fi
fi

if [[ ${#CORE_LINK_ARGS[@]} -eq 0 ]]; then
  echo "Error: KPAttendanceCore library/objects not found under $BIN_DIR"
  exit 1
fi

echo "Assembling $BUNDLE_DIR..."
rm -rf "$BUNDLE_DIR" "$ZIP_PATH" "$ROOT_DIR"/build/KPAttendance*macOS.zip
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR" "$WIDGET_MACOS"

cp "$BIN_PATH" "$MACOS_DIR/KPAttendanceApp"

# Build native macOS Notification Center / Desktop Widget extension (.appex)
echo "Building macOS WidgetKit extension (KPAttendanceMacWidgets.appex)..."
swiftc -O \
  -sdk "$EFFECTIVE_SDK" \
  -target "${ARCH}-apple-macos14.0" \
  -parse-as-library \
  -application-extension \
  -I "$CORE_INC_DIR" \
  "${CORE_LINK_ARGS[@]}" \
  -framework WidgetKit \
  -framework SwiftUI \
  -framework Foundation \
  -framework AppKit \
  -framework Security \
  -framework UserNotifications \
  -framework Network \
  -Xlinker -e -Xlinker _NSExtensionMain \
  "$ROOT_DIR/macOS/Widgets/KPAttendanceMacWidget.swift" \
  -o "$WIDGET_MACOS/KPAttendanceMacWidgets"

sed -e "s/__APP_VERSION__/${APP_VERSION}/g" -e "s/__BUILD_NUMBER__/${BUILD_NUMBER}/g" \
  "$ROOT_DIR/macOS/Widgets/Info.plist" > "$WIDGET_CONTENTS/Info.plist"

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
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key>
            <string>com.angkit.KPAttendance.url</string>
            <key>CFBundleURLSchemes</key>
            <array>
                <string>kpattendance</string>
            </array>
        </dict>
    </array>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

echo "Ad-hoc signing widget extension and app bundle..."
codesign --force --sign - --entitlements "$ROOT_DIR/macOS/Widgets/KPAttendanceMacWidgets.entitlements" "$WIDGET_BUNDLE"
codesign --force --sign - "$BUNDLE_DIR"
codesign --verify --deep --strict "$BUNDLE_DIR"

if command -v ditto >/dev/null 2>&1; then
  ditto -c -k --sequesterRsrc --keepParent "$BUNDLE_DIR" "$ZIP_PATH"
  echo "Packaged: $ZIP_PATH"
fi

echo "Built: $BUNDLE_DIR"
