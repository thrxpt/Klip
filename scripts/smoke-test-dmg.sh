#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<USAGE
Usage: $0 <dmg-path>
USAGE
}

if [[ $# -ne 1 ]]; then
  usage >&2
  exit 1
fi

case "$1" in
  -h|--help)
    usage
    exit 0
    ;;
esac

DMG_PATH="$1"
if [[ ! -f "$DMG_PATH" ]]; then
  echo "Error: DMG not found at $DMG_PATH" >&2
  exit 1
fi

DMG_DIR="$(cd "$(dirname "$DMG_PATH")" && pwd)"
DMG_PATH="${DMG_DIR}/$(basename "$DMG_PATH")"

echo "==> Host environment:"
sw_vers
echo "Architecture: $(uname -m)"

if [[ -f "${DMG_DIR}/SHA256SUMS.txt" ]]; then
  echo "==> Verifying SHA256SUMS.txt..."
  (cd "$DMG_DIR" && shasum -a 256 -c SHA256SUMS.txt)
fi

WORK_DIR="$(mktemp -d)"
MNT="$WORK_DIR/mnt"
mkdir -p "$MNT"
APP_PID=""

cleanup() {
  if [[ -n "$APP_PID" ]] && kill -0 "$APP_PID" 2>/dev/null; then
    kill -TERM "$APP_PID" 2>/dev/null || true
    wait "$APP_PID" 2>/dev/null || true
  fi
  if mount | grep -Fq "on ${MNT} "; then
    hdiutil detach "$MNT" >/dev/null 2>&1 || true
  fi
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

echo "==> Mounting $DMG_PATH..."
hdiutil attach -nobrowse -readonly -mountpoint "$MNT" "$DMG_PATH" >/dev/null
if [[ ! -d "$MNT/Klip.app" ]]; then
  echo "Error: Klip.app not found inside $DMG_PATH" >&2
  exit 1
fi
if [[ ! -L "$MNT/Applications" || "$(readlink "$MNT/Applications")" != "/Applications" ]]; then
  echo "Error: Applications symlink missing or invalid inside $DMG_PATH" >&2
  exit 1
fi
if [[ ! -f "$MNT/.background/background.tiff" ]]; then
  echo "Error: DMG background asset (.background/background.tiff) missing inside $DMG_PATH" >&2
  exit 1
fi

APP_PATH="$WORK_DIR/Klip.app"
APP_BIN="$APP_PATH/Contents/MacOS/Klip"
ditto "$MNT/Klip.app" "$APP_PATH"
hdiutil detach "$MNT" >/dev/null

echo "==> Verifying universal binary, signature, and Info.plist..."
HOST_ARCH="$(uname -m)"
lipo "$APP_BIN" -verify_arch "$HOST_ARCH"
lipo "$APP_BIN" -verify_arch arm64
lipo "$APP_BIN" -verify_arch x86_64

SPARKLE_FW="$APP_PATH/Contents/Frameworks/Sparkle.framework"
if [[ ! -d "$SPARKLE_FW" ]]; then
  echo "Error: Sparkle.framework not found inside $APP_PATH/Contents/Frameworks" >&2
  exit 1
fi
lipo "$SPARKLE_FW/Versions/B/Sparkle" -verify_arch arm64
lipo "$SPARKLE_FW/Versions/B/Sparkle" -verify_arch x86_64

codesign --verify --deep --strict "$APP_PATH"

BUNDLE_ID="$(plutil -extract CFBundleIdentifier raw "$APP_PATH/Contents/Info.plist")"
if [[ "$BUNDLE_ID" != "thrxpt.Klip" ]]; then
  echo "Error: expected CFBundleIdentifier=thrxpt.Klip, got '$BUNDLE_ID'" >&2
  exit 1
fi

MIN_OS="$(plutil -extract LSMinimumSystemVersion raw "$APP_PATH/Contents/Info.plist")"
if [[ "$MIN_OS" != "14.0" ]]; then
  echo "Error: expected LSMinimumSystemVersion=14.0, got '$MIN_OS'" >&2
  exit 1
fi

FEED_URL="$(plutil -extract SUFeedURL raw "$APP_PATH/Contents/Info.plist" 2>/dev/null || true)"
if [[ "$FEED_URL" != https://* ]]; then
  echo "Error: expected SUFeedURL starting with https://, got '$FEED_URL'" >&2
  exit 1
fi

DIAG_DIR="$HOME/Library/Logs/DiagnosticReports"
BEFORE_CRASHES="$WORK_DIR/crashes-before.txt"
AFTER_CRASHES="$WORK_DIR/crashes-after.txt"
find "$DIAG_DIR" -maxdepth 1 -name 'Klip*' 2>/dev/null | sort > "$BEFORE_CRASHES" || true

STDOUT_LOG="$WORK_DIR/stdout.log"
STDERR_LOG="$WORK_DIR/stderr.log"

echo "==> Launching Klip.app smoke test..."
"$APP_BIN" >"$STDOUT_LOG" 2>"$STDERR_LOG" &
APP_PID=$!

sleep 5

if ! kill -0 "$APP_PID" 2>/dev/null; then
  EXIT_CODE=0
  wait "$APP_PID" || EXIT_CODE=$?
  APP_PID=""
  echo "Error: Klip exited early with code $EXIT_CODE" >&2
  echo "--- stdout ---" >&2
  cat "$STDOUT_LOG" >&2 || true
  echo "--- stderr ---" >&2
  cat "$STDERR_LOG" >&2 || true
  find "$DIAG_DIR" -maxdepth 1 -name 'Klip*' 2>/dev/null | sort > "$AFTER_CRASHES" || true
  NEW_CRASHES="$(comm -13 "$BEFORE_CRASHES" "$AFTER_CRASHES" || true)"
  if [[ -n "$NEW_CRASHES" ]]; then
    echo "--- new crash reports ---" >&2
    echo "$NEW_CRASHES" >&2
    while IFS= read -r report; do
      [[ -n "$report" ]] && head -n 60 "$report" >&2 || true
    done <<< "$NEW_CRASHES"
  fi
  exit 1
fi

kill -TERM "$APP_PID"
EXITED=0
for _ in $(seq 1 25); do
  if ! kill -0 "$APP_PID" 2>/dev/null; then
    EXITED=1
    break
  fi
  sleep 0.2
done

if [[ "$EXITED" -eq 0 ]]; then
  kill -KILL "$APP_PID" 2>/dev/null || true
  wait "$APP_PID" 2>/dev/null || true
  APP_PID=""
  echo "Error: Klip did not respond to SIGTERM within 5 seconds" >&2
  exit 1
fi

wait "$APP_PID" 2>/dev/null || true
APP_PID=""

find "$DIAG_DIR" -maxdepth 1 -name 'Klip*' 2>/dev/null | sort > "$AFTER_CRASHES" || true
NEW_CRASHES="$(comm -13 "$BEFORE_CRASHES" "$AFTER_CRASHES" || true)"
if [[ -n "$NEW_CRASHES" ]]; then
  echo "Error: new crash reports found after Klip smoke run:" >&2
  echo "$NEW_CRASHES" >&2
  while IFS= read -r report; do
    [[ -n "$report" ]] && head -n 60 "$report" >&2 || true
  done <<< "$NEW_CRASHES"
  exit 1
fi

OS_VER="$(sw_vers -productVersion)"
echo "==> SMOKE TEST PASSED (macOS ${OS_VER}, ${HOST_ARCH})"
