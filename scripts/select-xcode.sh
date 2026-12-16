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

XCODE_APP="$(python3 - <<'PY'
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
        candidates.append((padded, real_app))

if not candidates:
    sys.exit(1)
candidates.sort()
print(candidates[-1][1])
PY
)" || {
  echo "Error: Xcode >= 27.2 not found under /Applications" >&2
  ls -la /Applications/Xcode*.app 2>&1 || true
  exit 1
}

echo "Selected Xcode: ${XCODE_APP}"
if [[ "$DRY_RUN" -eq 0 ]]; then
  sudo xcode-select -s "${XCODE_APP}/Contents/Developer"
fi
xcodebuild -version
xcrun --show-sdk-version
