#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
ANDROID_DIR="$ROOT_DIR/Android"

APP_VERSION="${APP_VERSION:-$(tr -d '[:space:]' < "$ROOT_DIR/VERSION" 2>/dev/null || echo "1.1.10")}"
APP_VERSION="${APP_VERSION#v}"
if [[ -z "${BUILD_NUMBER:-}" ]]; then
  COMMIT_COUNT="$(git -C "$ROOT_DIR" rev-list --count HEAD 2>/dev/null || echo "1")"
  if [[ -n "$(git -C "$ROOT_DIR" status --porcelain 2>/dev/null || true)" ]]; then
    BUILD_NUMBER=$((COMMIT_COUNT + 1))
  else
    BUILD_NUMBER="$COMMIT_COUNT"
  fi
fi

mkdir -p "$ROOT_DIR/build"
APK_NAME="KPAttendance-v${APP_VERSION}.apk"
APK_OUT="$ROOT_DIR/build/$APK_NAME"

# Ensure a stable local signing keystore outside git when CI secrets aren't provided.
if [[ -z "${ANDROID_KEYSTORE_PATH:-}" ]]; then
  LOCAL_KEYSTORE="$HOME/.android/kpattendance-release.jks"
  if [[ -f "$LOCAL_KEYSTORE" ]] || [[ -n "${ANDROID_GENERATE_LOCAL_KEYSTORE:-}" ]]; then
    export ANDROID_KEYSTORE_PATH="$LOCAL_KEYSTORE"
    export ANDROID_KEYSTORE_PASSWORD="${ANDROID_KEYSTORE_PASSWORD:-kpattendance}"
    export ANDROID_KEY_ALIAS="${ANDROID_KEY_ALIAS:-kpattendance}"
    export ANDROID_KEY_PASSWORD="${ANDROID_KEY_PASSWORD:-kpattendance}"
  fi
fi

echo "Running Android JVM unit tests and building $APK_NAME (build $BUILD_NUMBER)..."
(
  cd "$ANDROID_DIR"
  ./gradlew --no-daemon \
    -PkpVersionName="$APP_VERSION" \
    -PkpVersionCode="$BUILD_NUMBER" \
    testDebugUnitTest \
    assembleRelease
)

BUILT_APK="$(find "$ANDROID_DIR/app/build/outputs/apk/release" -maxdepth 1 -name '*.apk' | head -n 1 || true)"
if [[ -z "$BUILT_APK" || ! -f "$BUILT_APK" ]]; then
  echo "Error: Release APK not found under Android/app/build/outputs/apk/release"
  exit 1
fi

rm -f "$ROOT_DIR"/build/KPAttendance*.apk
cp "$BUILT_APK" "$APK_OUT"
echo "Built Android APK: $APK_OUT"
