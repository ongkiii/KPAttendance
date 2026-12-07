#!/usr/bin/env bash
set -euo pipefail

# Keeps BOTH local macOS app (/Applications/KP Attendance.app) AND iOS IPA (~/Downloads/KPAttendance-unsigned.ipa)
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
"$ROOT_DIR/scripts/build_app.sh"
rm -rf "/Applications/KP Attendance.app"
ditto "$ROOT_DIR/build/KP Attendance.app" "/Applications/KP Attendance.app"
codesign --verify --deep --strict "/Applications/KP Attendance.app"
pkill -x KPAttendanceApp 2>/dev/null || true
open "/Applications/KP Attendance.app"

echo "3/4 Checking GitHub Release status for latest iOS IPA..."
if command -v gh >/dev/null 2>&1; then
  LATEST_TAG="$(gh release list --repo ongkiii/KPAttendance --limit 1 --json tagName --jq '.[0].tagName' 2>/dev/null || true)"
  if [[ -n "$LATEST_TAG" ]]; then
    rm -f "$HOME/Downloads/KPAttendance-unsigned.ipa"
    gh release download "$LATEST_TAG" --repo ongkiii/KPAttendance --pattern "KPAttendance-unsigned.ipa" --dir "$HOME/Downloads"
    echo "4/4 Downloaded $LATEST_TAG IPA to $HOME/Downloads/KPAttendance-unsigned.ipa"
  else
    echo "No GitHub Release found yet. Push changes to main to trigger the automated release workflow."
  fi
fi
