#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<USAGE
Usage: $0 --app <path-to-Klip.app> --output <path-to-dmg> --version <version> [--background <path-to-tiff>] [--fast] [--require-layout]
USAGE
}

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_PATH=""
DMG_PATH=""
VERSION=""
BACKGROUND_TIFF=""
FAST_MODE=0
REQUIRE_LAYOUT=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --app)
      APP_PATH="${2:-}"
      shift 2
      ;;
    --output)
      DMG_PATH="${2:-}"
      shift 2
      ;;
    --version)
      VERSION="${2:-}"
      shift 2
      ;;
    --background)
      BACKGROUND_TIFF="${2:-}"
      shift 2
      ;;
    --fast)
      FAST_MODE=1
      shift
      ;;
    --require-layout)
      REQUIRE_LAYOUT=1
      shift
      ;;
    *)
      echo "Error: unknown argument '$1'" >&2
      usage >&2
      exit 1
      ;;
  esac
done

if [[ -z "$APP_PATH" || -z "$DMG_PATH" || -z "$VERSION" ]]; then
  usage >&2
  exit 1
fi

if [[ ! -d "$APP_PATH" ]]; then
  echo "Error: app bundle not found at $APP_PATH" >&2
  exit 1
fi

if [[ "$FAST_MODE" -eq 1 && "$REQUIRE_LAYOUT" -eq 1 ]]; then
  echo "Error: --fast cannot be combined with --require-layout" >&2
  exit 1
fi

if [[ -n "$BACKGROUND_TIFF" && ! -f "$BACKGROUND_TIFF" ]]; then
  echo "Error: background TIFF not found at $BACKGROUND_TIFF" >&2
  exit 1
fi

APP_NAME="$(basename "$APP_PATH")"
VOL_NAME="Klip ${VERSION}"

WORK_DIR="$(mktemp -d)"
STAGING_DIR="$WORK_DIR/staging"
ASSETS_DIR="$WORK_DIR/assets"
RW_DMG="$WORK_DIR/rw.dmg"
ATTACH_DEV=""
MOUNT_POINT=""

cleanup() {
  if [[ -n "$ATTACH_DEV" ]]; then
    hdiutil detach "$ATTACH_DEV" -quiet 2>/dev/null || hdiutil detach "$ATTACH_DEV" -force -quiet 2>/dev/null || true
  elif [[ -n "$MOUNT_POINT" && -d "$MOUNT_POINT" ]]; then
    hdiutil detach "$MOUNT_POINT" -quiet 2>/dev/null || hdiutil detach "$MOUNT_POINT" -force -quiet 2>/dev/null || true
  fi
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

mkdir -p "$STAGING_DIR/.background" "$ASSETS_DIR"

if [[ -n "$BACKGROUND_TIFF" ]]; then
  echo "==> Using pre-generated Retina DMG background asset..."
  cp "$BACKGROUND_TIFF" "$STAGING_DIR/.background/background.tiff"
else
  echo "==> Generating Retina DMG background assets..."
  swift "$SCRIPT_DIR/generate-dmg-assets.swift" --output-dir "$ASSETS_DIR" --version "$VERSION"
  cp "$ASSETS_DIR/background.tiff" "$STAGING_DIR/.background/background.tiff"
fi

ditto "$APP_PATH" "$STAGING_DIR/$APP_NAME"
ln -s /Applications "$STAGING_DIR/Applications"

VOLUME_ICON_SRC="$APP_PATH/Contents/Resources/AppIcon.icns"
if [[ -f "$VOLUME_ICON_SRC" ]]; then
  cp "$VOLUME_ICON_SRC" "$STAGING_DIR/.VolumeIcon.icns"
fi

if [[ "$FAST_MODE" -eq 1 ]]; then
  mkdir -p "$(dirname "$DMG_PATH")"
  rm -f "$DMG_PATH"
  echo "==> Creating fast read-only DMG ($DMG_PATH)..."
  HAS_DISKUTIL_IMAGE=0
  if diskutil image create from --help >/dev/null 2>&1; then
    HAS_DISKUTIL_IMAGE=1
  fi
  for attempt in 1 2 3; do
    rm -f "$DMG_PATH"
    if [[ "$HAS_DISKUTIL_IMAGE" -eq 1 ]]; then
      if diskutil image create from \
        --format UDZO \
        --volumeName "$VOL_NAME" \
        "$STAGING_DIR" \
        "$DMG_PATH" >/dev/null 2>&1 \
        && hdiutil verify "$DMG_PATH" >/dev/null 2>&1; then
        break
      fi
    else
      if hdiutil create \
        -volname "$VOL_NAME" \
        -srcfolder "$STAGING_DIR" \
        -fs HFS+ \
        -format UDZO \
        -imagekey zlib-level=1 \
        -ov \
        "$DMG_PATH" >/dev/null \
        && hdiutil verify "$DMG_PATH" >/dev/null 2>&1; then
        break
      fi
    fi
    if [[ "$attempt" -eq 3 ]]; then
      echo "Error: fast DMG creation failed after 3 attempts" >&2
      exit 1
    fi
    echo "Warning: fast DMG creation failed verification (attempt ${attempt}/3); retrying in 2s..." >&2
    sleep 2
  done
  echo "==> Created fast DMG: $DMG_PATH (finder_layout=0)"
  exit 0
fi

APP_SIZE_KB="$(du -sk "$STAGING_DIR" | awk '{print $1}')"
DMG_SIZE_MB="$(( (APP_SIZE_KB / 1024) + 32 ))"

echo "==> Creating staging read-write DMG (${DMG_SIZE_MB}MB)..."
for attempt in 1 2 3; do
  if hdiutil create \
    -volname "$VOL_NAME" \
    -srcfolder "$STAGING_DIR" \
    -fs HFS+ \
    -fsargs "-c c=64,a=16,e=16" \
    -format UDRW \
    -size "${DMG_SIZE_MB}m" \
    -ov \
    "$RW_DMG" >/dev/null; then
    break
  fi
  if [[ "$attempt" -eq 3 ]]; then
    echo "Error: hdiutil create (UDRW) failed after 3 attempts" >&2
    exit 1
  fi
  echo "Warning: hdiutil create failed (attempt ${attempt}/3); retrying in 2s..." >&2
  sleep 2
done

echo "==> Mounting staging DMG to apply Finder layout..."
ATTACH_PLIST="$WORK_DIR/attach.plist"
hdiutil attach -readwrite -noverify -noautoopen -plist "$RW_DMG" > "$ATTACH_PLIST"

ATTACH_INFO="$(python3 - "$ATTACH_PLIST" <<'PY'
import plistlib, sys
with open(sys.argv[1], 'rb') as fh:
    data = plistlib.load(fh)
for ent in data.get('system-entities', []):
    mp = ent.get('mount-point')
    if mp:
        print(ent.get('dev-entry', ''))
        print(mp)
        break
PY
)"

ATTACH_DEV="$(printf '%s
' "$ATTACH_INFO" | sed -n '1p')"
MOUNT_POINT="$(printf '%s
' "$ATTACH_INFO" | sed -n '2p')"

if [[ -z "$MOUNT_POINT" || ! -d "$MOUNT_POINT" ]]; then
  echo "Error: failed to determine mount point for $RW_DMG" >&2
  exit 1
fi

SETFILE_BIN="$(xcrun --find SetFile 2>/dev/null || command -v SetFile || true)"
if [[ -n "$SETFILE_BIN" ]]; then
  if [[ -f "$MOUNT_POINT/.VolumeIcon.icns" ]]; then
    "$SETFILE_BIN" -a C "$MOUNT_POINT" || true
  fi
  "$SETFILE_BIN" -a V "$MOUNT_POINT/.background" || true
fi

# 360pt canvas plus 28pt macOS titlebar.
MOUNT_VOL_NAME="$(basename "$MOUNT_POINT")"
rm -f "$MOUNT_POINT/.DS_Store"
LAYOUT_APPLIED=0
if osascript - "$MOUNT_VOL_NAME" "$MOUNT_POINT" "$APP_NAME" <<'APPLESCRIPT'
on run argv
  set volName to item 1 of argv
  set mntPath to item 2 of argv
  set appName to item 3 of argv
  set bgAlias to (POSIX file (mntPath & "/.background/background.tiff")) as alias
  with timeout of 45 seconds
    tell application "Finder"
      tell disk volName
        open
        delay 0.5
        set cw to container window
        set current view of cw to icon view
        set toolbar visible of cw to false
        set statusbar visible of cw to false
        set the bounds of cw to {200, 120, 800, 508}
        close
        delay 0.5
        open
        delay 0.5
        set cw to container window
        set viewOptions to the icon view options of cw
        set arrangement of viewOptions to not arranged
        set icon size of viewOptions to 112
        set text size of viewOptions to 13
        set background picture of viewOptions to bgAlias
        try
          set position of item ".background" of cw to {100, 520}
        end try
        try
          set position of item ".fseventsd" of cw to {260, 520}
        end try
        try
          set position of item ".VolumeIcon.icns" of cw to {420, 520}
        end try
        try
          set position of item ".Trashes" of cw to {100, 660}
        end try
        set hiddenX to 100
        set hiddenY to 520
        try
          repeat with anItem in (every item)
            set itemName to name of anItem
            if itemName is not appName and itemName is not "Applications" then
              try
                set position of item itemName of cw to {hiddenX, hiddenY}
                set hiddenX to hiddenX + 160
                if hiddenX > 480 then
                  set hiddenX to 100
                  set hiddenY to hiddenY + 140
                end if
              end try
            end if
          end repeat
        end try
        set position of item appName of cw to {172, 160}
        set position of item "Applications" of cw to {428, 160}
        update without registering applications
        delay 1
        close
      end tell
    end tell
  end timeout
end run
APPLESCRIPT
then
  LAYOUT_APPLIED=1
else
  if [[ "$REQUIRE_LAYOUT" -eq 1 ]]; then
    echo "Error: Finder AppleScript layout failed and --require-layout was set" >&2
    exit 1
  fi
  echo "Warning: Finder AppleScript layout failed (headless environment?); continuing without custom .DS_Store" >&2
fi

if [[ "$LAYOUT_APPLIED" -eq 1 ]]; then
  # Wait for Finder to flush icon view options to .DS_Store.
  DS_FLUSHED=0
  for _ in $(seq 1 20); do
    if [[ -f "$MOUNT_POINT/.DS_Store" ]] && python3 -c 'import sys; d = open(sys.argv[1], "rb").read(); sys.exit(0 if b"backgroundImageAlias" in d else 1)' "$MOUNT_POINT/.DS_Store"; then
      DS_FLUSHED=1
      break
    fi
    sleep 0.5
  done
  if [[ "$DS_FLUSHED" -eq 0 ]]; then
    echo "Warning: .DS_Store did not record backgroundImageAlias within 10s" >&2
    if [[ "$REQUIRE_LAYOUT" -eq 1 ]]; then
      exit 1
    fi
  fi
fi

chmod -Rf go-w "$MOUNT_POINT" 2>/dev/null || true
sync

echo "==> Detaching staging DMG..."
for attempt in 1 2 3 4 5; do
  if hdiutil detach "$ATTACH_DEV" -quiet; then
    ATTACH_DEV=""
    MOUNT_POINT=""
    break
  fi
  if [[ "$attempt" -eq 5 ]]; then
    hdiutil detach "$ATTACH_DEV" -force -quiet
    ATTACH_DEV=""
    MOUNT_POINT=""
    break
  fi
  sleep 1
done

mkdir -p "$(dirname "$DMG_PATH")"
rm -f "$DMG_PATH"

echo "==> Converting to compressed read-only DMG ($DMG_PATH)..."
for attempt in 1 2 3; do
  if hdiutil convert "$RW_DMG" \
    -format UDZO \
    -imagekey zlib-level=9 \
    -ov \
    -o "$DMG_PATH" >/dev/null; then
    break
  fi
  if [[ "$attempt" -eq 3 ]]; then
    echo "Error: hdiutil convert failed after 3 attempts" >&2
    exit 1
  fi
  echo "Warning: hdiutil convert failed (attempt ${attempt}/3); retrying in 2s..." >&2
  sleep 2
done

echo "==> Created styled DMG: $DMG_PATH (finder_layout=${LAYOUT_APPLIED})"
