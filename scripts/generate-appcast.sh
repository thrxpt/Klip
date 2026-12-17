#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<USAGE
Usage: $0 <dmg-path> --version <version> --tag <tag> --output <appcast-path> [options]

Options:
  --repo <owner/repo>           GitHub repository (default: thrxpt/Klip)
  --notes-file <md-path>        Optional Markdown release notes file to embed
  --previous-appcast-url <url>  Optional existing appcast.xml URL to merge history from
  --sparkle-bin <dir>           Optional directory containing Sparkle's generate_appcast binary
USAGE
}

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DMG_PATH=""
VERSION=""
TAG=""
OUTPUT_PATH=""
REPO="thrxpt/Klip"
NOTES_FILE=""
PREVIOUS_APPCAST_URL=""
SPARKLE_BIN=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help)
      usage
      exit 0
      ;;
    --version)
      [[ $# -ge 2 && -n "$2" ]] || { echo "Error: --version requires a value" >&2; exit 1; }
      VERSION="$2"
      shift 2
      ;;
    --tag)
      [[ $# -ge 2 && -n "$2" ]] || { echo "Error: --tag requires a value" >&2; exit 1; }
      TAG="$2"
      shift 2
      ;;
    --output)
      [[ $# -ge 2 && -n "$2" ]] || { echo "Error: --output requires a value" >&2; exit 1; }
      OUTPUT_PATH="$2"
      shift 2
      ;;
    --repo)
      [[ $# -ge 2 && -n "$2" ]] || { echo "Error: --repo requires a value" >&2; exit 1; }
      REPO="$2"
      shift 2
      ;;
    --notes-file)
      [[ $# -ge 2 && -n "$2" ]] || { echo "Error: --notes-file requires a value" >&2; exit 1; }
      NOTES_FILE="$2"
      shift 2
      ;;
    --previous-appcast-url)
      [[ $# -ge 2 && -n "$2" ]] || { echo "Error: --previous-appcast-url requires a value" >&2; exit 1; }
      PREVIOUS_APPCAST_URL="$2"
      shift 2
      ;;
    --sparkle-bin)
      [[ $# -ge 2 && -n "$2" ]] || { echo "Error: --sparkle-bin requires a value" >&2; exit 1; }
      SPARKLE_BIN="$2"
      shift 2
      ;;
    -*)
      echo "Error: unknown argument '$1'" >&2
      usage >&2
      exit 1
      ;;
    *)
      if [[ -n "$DMG_PATH" ]]; then
        echo "Error: unexpected extra argument '$1'" >&2
        usage >&2
        exit 1
      fi
      DMG_PATH="$1"
      shift
      ;;
  esac
done

if [[ -z "$DMG_PATH" || -z "$VERSION" || -z "$TAG" || -z "$OUTPUT_PATH" ]]; then
  usage >&2
  exit 1
fi

if [[ ! -f "$DMG_PATH" ]]; then
  echo "Error: DMG not found at $DMG_PATH" >&2
  exit 1
fi

if [[ -n "$NOTES_FILE" ]]; then
  if [[ ! -f "$NOTES_FILE" ]]; then
    echo "Error: notes file not found at $NOTES_FILE" >&2
    exit 1
  fi
  if [[ ! -s "$NOTES_FILE" ]]; then
    echo "Error: notes file is empty at $NOTES_FILE" >&2
    exit 1
  fi
fi

PACKAGE_RESOLVED="$ROOT_DIR/Klip.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
SPARKLE_VERSION="$(python3 - "$PACKAGE_RESOLVED" <<'PY'
import json
import sys

path = sys.argv[1]
try:
    with open(path, "r", encoding="utf-8") as fh:
        data = json.load(fh)
    for pin in data.get("pins", []):
        if str(pin.get("identity", "")).lower() == "sparkle":
            version = pin.get("state", {}).get("version")
            if version:
                print(version)
                sys.exit(0)
except Exception:
    pass

print("2.11.0")
PY
)"

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

if [[ -n "$SPARKLE_BIN" ]]; then
  GENERATE_APPCAST_BIN="$SPARKLE_BIN/generate_appcast"
else
  TOOLS_DIR="$WORK_DIR/sparkle-tools"
  mkdir -p "$TOOLS_DIR"
  ARCHIVE_URL="https://github.com/sparkle-project/Sparkle/releases/download/${SPARKLE_VERSION}/Sparkle-${SPARKLE_VERSION}.tar.xz"
  EXPECTED_SHA256="${SPARKLE_ARCHIVE_SHA256:-}"
  if [[ -z "$EXPECTED_SHA256" ]]; then
    case "$SPARKLE_VERSION" in
      2.11.0)
        EXPECTED_SHA256="34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e"
        ;;
      *)
        echo "Error: no pinned SHA-256 for Sparkle ${SPARKLE_VERSION}; update scripts/generate-appcast.sh or set SPARKLE_ARCHIVE_SHA256" >&2
        exit 1
        ;;
    esac
  fi
  echo "==> Downloading Sparkle ${SPARKLE_VERSION} CLI tools..."
  curl -fsSL "$ARCHIVE_URL" -o "$WORK_DIR/Sparkle.tar.xz"
  printf '%s  %s
' "$EXPECTED_SHA256" "$WORK_DIR/Sparkle.tar.xz" | shasum -a 256 -c - >/dev/null
  tar -xf "$WORK_DIR/Sparkle.tar.xz" -C "$TOOLS_DIR"
  GENERATE_APPCAST_BIN="$TOOLS_DIR/bin/generate_appcast"
fi

if [[ ! -x "$GENERATE_APPCAST_BIN" ]]; then
  echo "Error: generate_appcast binary not executable at $GENERATE_APPCAST_BIN" >&2
  exit 1
fi

STAGING_DIR="$WORK_DIR/staging"
mkdir -p "$STAGING_DIR"

DMG_BASENAME="$(basename "$DMG_PATH")"
DMG_STEM="${DMG_BASENAME%.dmg}"
cp "$DMG_PATH" "$STAGING_DIR/$DMG_BASENAME"

HAS_NOTES=0
if [[ -n "$NOTES_FILE" && -s "$NOTES_FILE" ]]; then
  cp "$NOTES_FILE" "$STAGING_DIR/${DMG_STEM}.md"
  HAS_NOTES=1
fi

STAGED_APPCAST="$STAGING_DIR/appcast.xml"
if [[ -n "$PREVIOUS_APPCAST_URL" ]]; then
  echo "==> Fetching previous appcast (best-effort)..."
  if ! curl -fsSL "$PREVIOUS_APPCAST_URL" -o "$STAGED_APPCAST"; then
    rm -f "$STAGED_APPCAST"
    echo "    No previous appcast found; starting fresh."
  fi
fi

mkdir -p "$(dirname "$OUTPUT_PATH")"
OUTPUT_ABS="$(cd "$(dirname "$OUTPUT_PATH")" && pwd)/$(basename "$OUTPUT_PATH")"

ARGS=(
  --download-url-prefix "https://github.com/${REPO}/releases/download/${TAG}/"
  --link "https://github.com/${REPO}"
  --full-release-notes-url "https://github.com/${REPO}/releases/tag/${TAG}"
  --maximum-deltas 0
  --maximum-versions 5
  -o "$STAGED_APPCAST"
)

if [[ "$HAS_NOTES" -eq 1 ]]; then
  ARGS+=(--embed-release-notes)
fi

echo "==> Generating Sparkle appcast for Klip v${VERSION} (${TAG})..."
if [[ -n "${SPARKLE_PRIVATE_KEY:-}" ]]; then
  ARGS+=(--ed-key-file -)
  printf '%s\n' "$SPARKLE_PRIVATE_KEY" | "$GENERATE_APPCAST_BIN" "${ARGS[@]}" "$STAGING_DIR"
else
  "$GENERATE_APPCAST_BIN" "${ARGS[@]}" "$STAGING_DIR"
fi

if [[ ! -f "$STAGED_APPCAST" ]]; then
  echo "Error: generate_appcast did not produce $STAGED_APPCAST" >&2
  exit 1
fi

cp "$STAGED_APPCAST" "$OUTPUT_ABS"

echo "==> Validating generated appcast at $OUTPUT_ABS..."
xmllint --noout "$OUTPUT_ABS"
if ! grep -q 'sparkle:edSignature=' "$OUTPUT_ABS"; then
  echo "Error: generated appcast is missing sparkle:edSignature (check SUPublicEDKey in Config/Info.plist and SPARKLE_PRIVATE_KEY)" >&2
  exit 1
fi
if ! grep -q "$DMG_BASENAME" "$OUTPUT_ABS"; then
  echo "Error: generated appcast does not reference $DMG_BASENAME" >&2
  exit 1
fi
if [[ "$HAS_NOTES" -eq 1 ]]; then
  python3 - "$OUTPUT_ABS" "$DMG_BASENAME" <<'PY'
import sys
import xml.etree.ElementTree as ET

appcast_path, dmg_name = sys.argv[1], sys.argv[2]
root = ET.parse(appcast_path).getroot()
for item in root.findall("./channel/item"):
    enclosure = item.find("enclosure")
    if enclosure is not None and dmg_name in enclosure.attrib.get("url", ""):
        desc = item.find("description")
        if desc is not None and (desc.text or "").strip():
            sys.exit(0)
        print(f"Error: generated appcast item for {dmg_name} is missing non-empty <description> release notes", file=sys.stderr)
        sys.exit(1)
print(f"Error: generated appcast item for {dmg_name} not found", file=sys.stderr)
sys.exit(1)
PY
fi

echo "==> Sparkle appcast ready: $OUTPUT_ABS"
