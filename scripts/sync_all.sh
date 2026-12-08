#!/usr/bin/env bash
set -euo pipefail

# Keeps BOTH local macOS app (/Applications/KP Attendance.app) AND latest release IPA in ~/Downloads
# synchronized with the latest repo changes via unit tests + local macOS build + GitHub Actions Release.

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

echo "1/4 Running unit tests..."
SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk \
  swift test --build-system native --package-path "$ROOT_DIR" \
  -Xswiftc -F -Xswiftc /Library/Developer/CommandLineTools/Library/Developer/Frameworks \
  -Xlinker -F -Xlinker /Library/Developer/CommandLineTools/Library/Developer/Frameworks \
  -Xlinker -rpath -Xlinker /Library/Developer/CommandLineTools/Library/Developer/Frameworks

echo "2/4 Building and installing /Applications/KP Attendance.app..."
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
"$ROOT_DIR/scripts/build_app.sh"
pkill -x KPAttendanceApp 2>/dev/null || true
pkill -x KPAttendanceMacWidgets 2>/dev/null || true
sleep 0.5
rm -rf "/Applications/KP Attendance.app"
ditto "$ROOT_DIR/build/KP Attendance.app" "/Applications/KP Attendance.app"
"$LSREGISTER" -u "$ROOT_DIR/build/KP Attendance.app" >/dev/null 2>&1 || true
rm -rf "$ROOT_DIR/build/KP Attendance.app"
codesign --verify --deep --strict "/Applications/KP Attendance.app"
"$LSREGISTER" -f -R "/Applications/KP Attendance.app"
pluginkit -a "/Applications/KP Attendance.app/Contents/PlugIns/KPAttendanceMacWidgets.appex" 2>/dev/null || true
pluginkit -e use -p com.apple.widgetkit-extension -i com.angkit.KPAttendance.widgets 2>/dev/null || true
killall chronod 2>/dev/null || true
sleep 1
open -a "/Applications/KP Attendance.app"

echo "3/4 Checking GitHub Release status for latest iOS IPA & Android APK..."
if command -v gh >/dev/null 2>&1; then
  LATEST_TAG="$(gh release list --repo ongkiii/KPAttendance --limit 1 --json tagName --jq '.[0].tagName' 2>/dev/null || true)"
  if [[ -n "$LATEST_TAG" ]]; then
    TMP_DL="$(mktemp -d)"
    if gh release download "$LATEST_TAG" --repo ongkiii/KPAttendance --pattern "*.ipa" --pattern "*.apk" --dir "$TMP_DL" 2>/dev/null; then
      for ASSET_FILE in "$TMP_DL"/*.ipa "$TMP_DL"/*.apk; do
        [[ -f "$ASSET_FILE" ]] || continue
        ASSET_NAME="$(basename "$ASSET_FILE")"
        mv -f "$ASSET_FILE" "$HOME/Downloads/$ASSET_NAME"
        echo "4/4 Downloaded $LATEST_TAG artifact to $HOME/Downloads/$ASSET_NAME"
      done
    else
      LATEST_RUN_ID="$(gh run list --repo ongkiii/KPAttendance --workflow release.yml --status success --limit 1 --json databaseId --jq '.[0].databaseId' 2>/dev/null || true)"
      if [[ -n "$LATEST_RUN_ID" ]] && gh run download "$LATEST_RUN_ID" --repo ongkiii/KPAttendance --name KPAttendance-release-artifacts --dir "$TMP_DL"; then
        while IFS= read -r ASSET_FILE; do
          [[ -f "$ASSET_FILE" ]] || continue
          ASSET_NAME="$(basename "$ASSET_FILE")"
          mv -f "$ASSET_FILE" "$HOME/Downloads/$ASSET_NAME"
          echo "4/4 Downloaded workflow artifact ($LATEST_TAG) to $HOME/Downloads/$ASSET_NAME"
        done < <(find "$TMP_DL" -maxdepth 2 \( -name '*.ipa' -o -name '*.apk' \))
      else
        echo "Could not download latest IPA/APK automatically; see GitHub Releases."
      fi
    fi
    rm -rf "$TMP_DL"
  else
    echo "No GitHub Release found yet. Push changes to main to trigger the automated release workflow."
  fi
fi
