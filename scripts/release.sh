#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<USAGE
Usage: $0 <version> [--build-number <n>] [--output-dir <dir>] [--skip-tests] [--fast-dmg] [--derived-data-path <dir>] [--cloned-source-packages-path <dir>]

Examples:
  $0 1.0.0
  $0 v1.0.0 --build-number 42 --output-dir build/release
USAGE
}

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RAW_VERSION=""
BUILD_NUMBER=""
OUTPUT_DIR_ARG=""
DERIVED_DATA_ARG=""
SOURCE_PACKAGES_ARG=""
SKIP_TESTS=0
FAST_DMG=0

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
    --fast-dmg)
      FAST_DMG=1
      shift
      ;;
    --derived-data-path)
      if [[ $# -lt 2 || -z "$2" ]]; then
        echo "Error: --derived-data-path requires a value" >&2
        exit 1
      fi
      DERIVED_DATA_ARG="$2"
      shift 2
      ;;
    --cloned-source-packages-path)
      if [[ $# -lt 2 || -z "$2" ]]; then
        echo "Error: --cloned-source-packages-path requires a value" >&2
        exit 1
      fi
      SOURCE_PACKAGES_ARG="$2"
      shift 2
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
DMG_ASSETS_PID=""
cleanup() {
  if [[ -n "$DMG_ASSETS_PID" ]] && kill -0 "$DMG_ASSETS_PID" 2>/dev/null; then
    kill "$DMG_ASSETS_PID" 2>/dev/null || true
    wait "$DMG_ASSETS_PID" 2>/dev/null || true
  fi
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

if [[ -n "$DERIVED_DATA_ARG" ]]; then
  mkdir -p "$DERIVED_DATA_ARG"
  DERIVED_DATA_DIR="$(cd "$DERIVED_DATA_ARG" && pwd)"
else
  DERIVED_DATA_DIR="$WORK_DIR/DerivedData"
fi

SPM_ARGS=()
if [[ -n "$SOURCE_PACKAGES_ARG" ]]; then
  mkdir -p "$SOURCE_PACKAGES_ARG"
  SOURCE_PACKAGES_DIR="$(cd "$SOURCE_PACKAGES_ARG" && pwd)"
  SPM_ARGS=(
    -clonedSourcePackagesDirPath "$SOURCE_PACKAGES_DIR"
    -onlyUsePackageVersionsFromResolvedFile
  )
fi

ARCHIVE_PATH="$WORK_DIR/Klip.xcarchive"
STAGING_DIR="$WORK_DIR/dmg-staging"
DMG_ASSETS_DIR="$WORK_DIR/dmg-assets"
mkdir -p "$STAGING_DIR" "$DMG_ASSETS_DIR"

if [[ "$SKIP_TESTS" -eq 0 ]]; then
  echo "==> Running unit tests (KlipTests)..."
  xcodebuild test \
    -project Klip.xcodeproj \
    -scheme Klip \
    -destination 'platform=macOS' \
    -only-testing:KlipTests \
    -derivedDataPath "$DERIVED_DATA_DIR" \
    ${SPM_ARGS[@]+"${SPM_ARGS[@]}"} \
    CODE_SIGN_STYLE=Manual \
    CODE_SIGN_IDENTITY="-" \
    CODE_SIGNING_REQUIRED=NO \
    DEVELOPMENT_TEAM="" \
    ENABLE_PREVIEWS=NO
fi

SIGNING_MODE="ad-hoc"
ARCHIVE_SIGN_ARGS=(
  CODE_SIGN_STYLE=Manual
  CODE_SIGN_IDENTITY="-"
  CODE_SIGNING_REQUIRED=NO
  DEVELOPMENT_TEAM=""
  ENABLE_HARDENED_RUNTIME=NO
)
CODESIGN_KEYCHAIN_ARGS=()

if [[ -n "${CODE_SIGN_KEYCHAIN:-}" ]]; then
  if [[ ! -f "$CODE_SIGN_KEYCHAIN" ]]; then
    echo "Error: CODE_SIGN_KEYCHAIN not found at '$CODE_SIGN_KEYCHAIN'" >&2
    exit 1
  fi
  CODESIGN_KEYCHAIN_ARGS=(--keychain "$CODE_SIGN_KEYCHAIN")
fi

if [[ -n "${DEVELOPER_ID_APP:-}" ]]; then
  SIGNING_MODE="developer-id"
  ARCHIVE_SIGN_ARGS=(
    CODE_SIGN_STYLE=Manual
    CODE_SIGN_IDENTITY="$DEVELOPER_ID_APP"
    DEVELOPMENT_TEAM="${DEVELOPMENT_TEAM:-${APPLE_TEAM_ID:-}}"
    OTHER_CODE_SIGN_FLAGS="--timestamp"
  )
elif [[ -n "${SELF_SIGNED_CERT_IDENTITY:-}" ]]; then
  SIGNING_MODE="self-signed"
fi

sign_app_bundle() {
  local app_bundle="$1"
  local sparkle_fw="$2"
  local identity="$3"
  shift 3
  local extra_flags=("$@")

  local target
  for target in \
    "$sparkle_fw/Versions/B/XPCServices/Installer.xpc" \
    "$sparkle_fw/Versions/B/XPCServices/Downloader.xpc" \
    "$sparkle_fw/Versions/B/Autoupdate" \
    "$sparkle_fw/Versions/B/Updater.app" \
    "$sparkle_fw"
  do
    codesign --force ${extra_flags[@]+"${extra_flags[@]}"} ${CODESIGN_KEYCHAIN_ARGS[@]+"${CODESIGN_KEYCHAIN_ARGS[@]}"} \
      --sign "$identity" "$target"
  done

  codesign --force ${extra_flags[@]+"${extra_flags[@]}"} ${CODESIGN_KEYCHAIN_ARGS[@]+"${CODESIGN_KEYCHAIN_ARGS[@]}"} \
    --preserve-metadata=entitlements --sign "$identity" "$app_bundle"
}

echo "==> Generating Retina DMG background assets in parallel with archive..."
swift "$ROOT_DIR/scripts/generate-dmg-assets.swift" \
  --output-dir "$DMG_ASSETS_DIR" \
  --version "$VERSION" > "$WORK_DIR/dmg-assets.log" 2>&1 &
DMG_ASSETS_PID=$!

echo "==> Archiving Klip v${VERSION} (build ${BUILD_NUMBER}, signing: ${SIGNING_MODE})..."
xcodebuild archive \
  -project Klip.xcodeproj \
  -scheme Klip \
  -configuration Release \
  -destination 'generic/platform=macOS' \
  -archivePath "$ARCHIVE_PATH" \
  -derivedDataPath "$DERIVED_DATA_DIR" \
  ${SPM_ARGS[@]+"${SPM_ARGS[@]}"} \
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
  sign_app_bundle "$STAGING_DIR/Klip.app" "$SPARKLE_FW" "$DEVELOPER_ID_APP" --options runtime --timestamp
elif [[ "$SIGNING_MODE" == "self-signed" ]]; then
  sign_app_bundle "$STAGING_DIR/Klip.app" "$SPARKLE_FW" "$SELF_SIGNED_CERT_IDENTITY"
fi

codesign --verify --deep --strict "$STAGING_DIR/Klip.app"

DESIGNATED_REQ="$(codesign -d -r - "$STAGING_DIR/Klip.app" 2>&1)"
DESIGNATED_LINE="$(printf '%s\n' "$DESIGNATED_REQ" | grep -E '^#? ?designated =>' | head -n 1 || true)"
echo "==> Signing summary (${SIGNING_MODE}): ${DESIGNATED_LINE:-$DESIGNATED_REQ}"

if [[ "$SIGNING_MODE" == "self-signed" ]]; then
  if ! grep -Fq 'identifier "thrxpt.Klip"' <<< "$DESIGNATED_REQ" \
    || ! grep -Fq 'certificate leaf = H"' <<< "$DESIGNATED_REQ" \
    || grep -Fq 'cdhash' <<< "$DESIGNATED_REQ"; then
    echo "Error: unexpected designated requirement for self-signed build:" >&2
    echo "$DESIGNATED_REQ" >&2
    exit 1
  fi
elif [[ "$SIGNING_MODE" == "developer-id" ]]; then
  if ! grep -Fq 'identifier "thrxpt.Klip"' <<< "$DESIGNATED_REQ" \
    || ! grep -Fq 'anchor apple generic' <<< "$DESIGNATED_REQ" \
    || grep -Fq 'cdhash' <<< "$DESIGNATED_REQ"; then
    echo "Error: unexpected designated requirement for developer-id build:" >&2
    echo "$DESIGNATED_REQ" >&2
    exit 1
  fi
fi

DMG_NAME="Klip-${VERSION}.dmg"
DMG_PATH="$OUTPUT_DIR/$DMG_NAME"
rm -f "$DMG_PATH"

if [[ -n "$DMG_ASSETS_PID" ]]; then
  if ! wait "$DMG_ASSETS_PID"; then
    cat "$WORK_DIR/dmg-assets.log" >&2 || true
    echo "Error: parallel DMG background asset generation failed" >&2
    exit 1
  fi
  DMG_ASSETS_PID=""
  cat "$WORK_DIR/dmg-assets.log"
fi

CREATE_DMG_ARGS=(
  --app "$STAGING_DIR/Klip.app"
  --output "$DMG_PATH"
  --version "$VERSION"
  --background "$DMG_ASSETS_DIR/background.tiff"
)
if [[ "$FAST_DMG" -eq 1 ]]; then
  CREATE_DMG_ARGS+=(--fast)
fi

echo "==> Creating $DMG_PATH..."
"$ROOT_DIR/scripts/create-dmg.sh" "${CREATE_DMG_ARGS[@]}"

if [[ "$SIGNING_MODE" == "developer-id" ]]; then
  codesign --force --timestamp ${CODESIGN_KEYCHAIN_ARGS[@]+"${CODESIGN_KEYCHAIN_ARGS[@]}"} \
    --sign "$DEVELOPER_ID_APP" "$DMG_PATH"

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
