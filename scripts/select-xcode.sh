#!/usr/bin/env bash
set -euo pipefail

DRY_RUN=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    -h|--help)
      echo "Usage: $0 [--dry-run]"
      exit 0
      ;;
    *)
      echo "Error: unknown argument '$1'" >&2
      exit 1
      ;;
  esac
done

XCODE_INFO="$(python3 - <<'PY'
import glob, os, plistlib, sys

candidates = []
seen = set()
for app in glob.glob("/Applications/Xcode*.app"):
    real_app = os.path.realpath(app)
    if real_app in seen:
        continue
    seen.add(real_app)
    plist_path = os.path.join(real_app, "Contents", "Info.plist")
    if not os.path.isfile(plist_path):
        continue
    with open(plist_path, "rb") as fh:
        info = plistlib.load(fh)
    raw = str(info.get("CFBundleShortVersionString", "")).strip()
    if not raw:
        continue
    try:
        parts = tuple(int(p) for p in raw.split("."))
    except ValueError:
        continue
    padded = parts + (0,) * max(0, 3 - len(parts))
    if padded >= (27, 2, 0):
        candidates.append((padded, real_app, raw))

if not candidates:
    sys.exit(1)
candidates.sort()
_, best_app, version = candidates[-1]

build_version = ""
version_plist = os.path.join(best_app, "Contents", "version.plist")
if os.path.isfile(version_plist):
    with open(version_plist, "rb") as fh:
        build_version = str(plistlib.load(fh).get("ProductBuildVersion", "")).strip()

sdk_version = ""
sdk_plist = os.path.join(
    best_app,
    "Contents",
    "Developer",
    "Platforms",
    "MacOSX.platform",
    "Developer",
    "SDKs",
    "MacOSX.sdk",
    "SDKSettings.plist",
)
if os.path.isfile(sdk_plist):
    with open(sdk_plist, "rb") as fh:
        sdk_version = str(plistlib.load(fh).get("Version", "")).strip()

print(best_app)
print(version)
print(build_version)
print(sdk_version)
PY
)" || {
  echo "Error: Xcode >= 27.2 not found under /Applications" >&2
  ls -la /Applications/Xcode*.app 2>&1 || true
  exit 1
}

XCODE_APP="$(printf '%s\n' "$XCODE_INFO" | sed -n '1p')"
XCODE_VERSION="$(printf '%s\n' "$XCODE_INFO" | sed -n '2p')"
XCODE_BUILD="$(printf '%s\n' "$XCODE_INFO" | sed -n '3p')"
SDK_VERSION="$(printf '%s\n' "$XCODE_INFO" | sed -n '4p')"
TARGET_DEV_DIR="${XCODE_APP}/Contents/Developer"

echo "Selected Xcode: ${XCODE_APP}"
if [[ "$DRY_RUN" -eq 0 ]]; then
  CURRENT_DEV_DIR="$(xcode-select -p 2>/dev/null || true)"
  if [[ -n "$CURRENT_DEV_DIR" ]]; then
    CURRENT_DEV_DIR="$(cd "$CURRENT_DEV_DIR" 2>/dev/null && pwd -P || printf '%s' "$CURRENT_DEV_DIR")"
  fi
  if [[ "$CURRENT_DEV_DIR" != "$TARGET_DEV_DIR" ]]; then
    sudo xcode-select -s "$TARGET_DEV_DIR"
  fi
fi

if [[ -n "$XCODE_VERSION" && -n "$XCODE_BUILD" ]]; then
  echo "Xcode ${XCODE_VERSION}"
  echo "Build version ${XCODE_BUILD}"
else
  xcodebuild -version
fi

if [[ -n "$SDK_VERSION" ]]; then
  echo "${SDK_VERSION}"
else
  xcrun --show-sdk-version
fi
