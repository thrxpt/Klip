#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<USAGE
Usage: $0 <version> [--build-number <n>] [--output-dir <dir>] [--skip-tests]

Examples:
  $0 1.0.0
  $0 v1.0.0 --build-number 42 --output-dir build/release
USAGE
}

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RAW_VERSION=""
BUILD_NUMBER=""
OUTPUT_DIR_ARG=""
SKIP_TESTS=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --build-number)
      if [[ $# -lt 2 || -z "$2" ]]; then
        echo "Error: --build-number requires a value" >&2
        exit 1
      fi
      BUILD_NUMBER="$2"
      shift 2
      ;;
    --output-dir)
      if [[ $# -lt 2 || -z "$2" ]]; then
        echo "Error: --output-dir requires a value" >&2
        exit 1
      fi
      OUTPUT_DIR_ARG="$2"
      shift 2
      ;;
    --skip-tests)
      SKIP_TESTS=1
      shift
      ;;
    -*)
      echo "Error: unknown argument '$1'" >&2
      usage >&2
      exit 1
      ;;
    *)
      if [[ -n "$RAW_VERSION" ]]; then
        echo "Error: unexpected extra argument '$1'" >&2
        usage >&2
        exit 1
      fi
      RAW_VERSION="$1"
      shift
      ;;
  esac
done

if [[ -z "$RAW_VERSION" ]]; then
  usage >&2
  exit 1
fi

VERSION="${RAW_VERSION#v}"

if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?(-[0-9A-Za-z.-]+)?$ ]]; then
  echo "Error: invalid version '$RAW_VERSION' (expected semver like 1.0.0 or v1.0.0)" >&2
  exit 1
fi

if [[ -z "$BUILD_NUMBER" ]]; then
  BUILD_NUMBER="${GITHUB_RUN_NUMBER:-$(git -C "$ROOT_DIR" rev-list --count HEAD 2>/dev/null || echo 1)}"
fi

if [[ ! "$BUILD_NUMBER" =~ ^[0-9]+(\.[0-9]+)*$ ]]; then
  echo "Error: invalid build number '$BUILD_NUMBER' (expected numeric or dot-separated digits)" >&2
  exit 1
fi

OUTPUT_DIR="${OUTPUT_DIR_ARG:-$ROOT_DIR/build/release}"
mkdir -p "$OUTPUT_DIR"
OUTPUT_DIR="$(cd "$OUTPUT_DIR" && pwd)"

cd "$ROOT_DIR"

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

DERIVED_DATA_DIR="$WORK_DIR/DerivedData"
ARCHIVE_PATH="$WORK_DIR/Klip.xcarchive"
STAGING_DIR="$WORK_DIR/dmg-staging"
mkdir -p "$STAGING_DIR"

if [[ "$SKIP_TESTS" -eq 0 ]]; then
  echo "==> Running unit tests (KlipTests)..."
  xcodebuild test \
    -project Klip.xcodeproj \
    -scheme Klip \
    -destination 'platform=macOS' \
    -only-testing:KlipTests \
    -derivedDataPath "$DERIVED_DATA_DIR" \
    CODE_SIGN_STYLE=Manual \
    CODE_SIGN_IDENTITY="-" \
    CODE_SIGNING_REQUIRED=NO \
    DEVELOPMENT_TEAM=""
fi

SIGNING_MODE="ad-hoc"
ARCHIVE_SIGN_ARGS=(
  CODE_SIGN_STYLE=Manual
  CODE_SIGN_IDENTITY="-"
  CODE_SIGNING_REQUIRED=NO
  DEVELOPMENT_TEAM=""
  ENABLE_HARDENED_RUNTIME=NO
)

if [[ -n "${DEVELOPER_ID_APP:-}" ]]; then
  SIGNING_MODE="developer-id"
  ARCHIVE_SIGN_ARGS=(
    CODE_SIGN_STYLE=Manual
    CODE_SIGN_IDENTITY="$DEVELOPER_ID_APP"
    DEVELOPMENT_TEAM="${DEVELOPMENT_TEAM:-${APPLE_TEAM_ID:-}}"
    OTHER_CODE_SIGN_FLAGS="--timestamp"
  )
fi

echo "==> Archiving Klip v${VERSION} (build ${BUILD_NUMBER}, signing: ${SIGNING_MODE})..."
xcodebuild archive \
  -project Klip.xcodeproj \
  -scheme Klip \
  -configuration Release \
  -destination 'generic/platform=macOS' \
  -archivePath "$ARCHIVE_PATH" \
  -derivedDataPath "$DERIVED_DATA_DIR" \
  MARKETING_VERSION="$VERSION" \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
  "${ARCHIVE_SIGN_ARGS[@]}"

APP_SRC="$ARCHIVE_PATH/Products/Applications/Klip.app"
if [[ ! -d "$APP_SRC" ]]; then
  echo "Error: archived app not found at $APP_SRC" >&2
  exit 1
fi

ditto "$APP_SRC" "$STAGING_DIR/Klip.app"

lipo "$STAGING_DIR/Klip.app/Contents/MacOS/Klip" -verify_arch arm64
lipo "$STAGING_DIR/Klip.app/Contents/MacOS/Klip" -verify_arch x86_64

SPARKLE_FW="$STAGING_DIR/Klip.app/Contents/Frameworks/Sparkle.framework"
if [[ ! -d "$SPARKLE_FW" ]]; then
  echo "Error: Sparkle.framework not embedded in Klip.app" >&2
  exit 1
fi
lipo "$SPARKLE_FW/Versions/B/Sparkle" -verify_arch arm64
lipo "$SPARKLE_FW/Versions/B/Sparkle" -verify_arch x86_64

if [[ "$SIGNING_MODE" == "developer-id" ]]; then
  codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID_APP" \
    "$SPARKLE_FW/Versions/B/XPCServices/Installer.xpc"
  codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID_APP" \
    "$SPARKLE_FW/Versions/B/XPCServices/Downloader.xpc"
  codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID_APP" \
    "$SPARKLE_FW/Versions/B/Autoupdate"
  codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID_APP" \
    "$SPARKLE_FW/Versions/B/Updater.app"
  codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID_APP" \
    "$SPARKLE_FW"
  codesign --force --options runtime --timestamp --preserve-metadata=entitlements --sign "$DEVELOPER_ID_APP" \
    "$STAGING_DIR/Klip.app"
fi

codesign --verify --deep --strict "$STAGING_DIR/Klip.app"
ln -s /Applications "$STAGING_DIR/Applications"

DMG_NAME="Klip-${VERSION}.dmg"
DMG_PATH="$OUTPUT_DIR/$DMG_NAME"
rm -f "$DMG_PATH"

echo "==> Creating $DMG_PATH..."
for attempt in 1 2 3; do
  if hdiutil create \
    -volname "Klip ${VERSION}" \
    -srcfolder "$STAGING_DIR" \
    -ov \
    -format UDZO \
    "$DMG_PATH"; then
    break
  fi
  if [[ "$attempt" -eq 3 ]]; then
    echo "Error: hdiutil create failed after 3 attempts" >&2
    exit 1
  fi
  echo "Warning: hdiutil create failed (attempt ${attempt}/3); retrying in 2s..." >&2
  sleep 2
done

if [[ "$SIGNING_MODE" == "developer-id" ]]; then
  codesign --force --timestamp --sign "$DEVELOPER_ID_APP" "$DMG_PATH"

  if [[ -n "${NOTARYTOOL_PROFILE:-}" ]]; then
    echo "==> Notarizing with keychain profile ${NOTARYTOOL_PROFILE}..."
    xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARYTOOL_PROFILE" --wait
    xcrun stapler staple "$DMG_PATH"
    xcrun stapler validate "$DMG_PATH"
  elif [[ -n "${APPLE_ID:-}" && -n "${APPLE_TEAM_ID:-}" && -n "${APPLE_APP_SPECIFIC_PASSWORD:-}" ]]; then
    echo "==> Notarizing with Apple ID..."
    xcrun notarytool submit "$DMG_PATH" \
      --apple-id "$APPLE_ID" \
      --team-id "$APPLE_TEAM_ID" \
      --password "$APPLE_APP_SPECIFIC_PASSWORD" \
      --wait
    xcrun stapler staple "$DMG_PATH"
    xcrun stapler validate "$DMG_PATH"
  else
    echo "Warning: DEVELOPER_ID_APP is set, but no notarization credentials (NOTARYTOOL_PROFILE or APPLE_ID/APPLE_TEAM_ID/APPLE_APP_SPECIFIC_PASSWORD) were provided; skipping notarization." >&2
  fi
fi

(cd "$OUTPUT_DIR" && shasum -a 256 "$DMG_NAME" > SHA256SUMS.txt && shasum -a 256 -c SHA256SUMS.txt >/dev/null)

echo "==> Release artifacts ready:"
echo "    DMG:    $DMG_PATH"
echo "    SHA256: $(cat "$OUTPUT_DIR/SHA256SUMS.txt")"
