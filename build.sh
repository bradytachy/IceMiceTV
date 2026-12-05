#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
source_root="$PWD"
output="${1:-$source_root/build}"
mkdir -p "$output"
output="$(cd "$output" && pwd)"
work="$(mktemp -d "$output/.build-ice.XXXXXX")"
trap 'rm -rf "$work"' EXIT
bundle="$work/IceMiceTV.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources" "$work/modules"
umask 022
xcrun swiftc -swift-version 5 -O -target arm64-apple-macos12.0 -module-name IceMiceTV \
  -file-prefix-map "$source_root=." \
  -module-cache-path "$work/modules" Sources/*.swift -framework AppKit -framework WebKit \
  -o "$bundle/Contents/MacOS/IceMiceTV"
python3 - "$source_root" "$bundle" <<'PY'
import hashlib
import plistlib
import shutil
import sys
from pathlib import Path
source, app = map(Path, sys.argv[1:])
contents = app / "Contents"
res = contents / "Resources"
shutil.copyfile(source / "LICENSE", res / "LICENSE")
# Only these checked-in runtime assets belong in a distributable app.
runtime_files = (
    "IceMiceTV.icns", "dashboard.py", "gamesheet.js", "player.js", "surfaces.json", "update.py",
    "data/catalog.js", "data/gamesheet-teams.json",
    "web/app.js", "web/index.html", "web/mascot.png", "web/scores-results.js", "web/style.css",
)
for name in runtime_files:
    target = res / name
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(source / "Resources" / name, target)
shutil.copyfile(res / "data/catalog.js", res / "web/catalog.js")
with (source / "Info.plist").open("rb") as f:
    info = plistlib.load(f)
# WebKit locates its macOS master key by bundle identifier. A different ad hoc
# signature must not address the previous app's key. Identical distributed
# builds keep their namespace, and the installer always preserves the signature.
digest = hashlib.sha256(plistlib.dumps(info))
for path in sorted(contents.rglob("*")):
    if path.is_file():
        digest.update(str(path.relative_to(contents)).encode() + b"\0")
        digest.update(hashlib.sha256(path.read_bytes()).digest())
info["CFBundleIdentifier"] += ".build-" + digest.hexdigest()[:24]
with (contents / "Info.plist").open("wb") as f:
    plistlib.dump(info, f)
PY
/usr/bin/xattr -dr com.apple.FinderInfo "$bundle"
/usr/bin/xattr -dr com.apple.ResourceFork "$bundle"
codesign --force --sign - --timestamp=none "$bundle"
codesign --verify --strict "$bundle"
if [[ -e "$output/IceMiceTV.app" ]]; then
  old_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$output/IceMiceTV.app/Contents/Info.plist")"
  [[ "$old_id" =~ ^org\.icemicetv\.viewer\.build-[0-9a-f]{24}$ ]] || { echo 'Build output already contains another app.' >&2; exit 1; }
  mv "$output/IceMiceTV.app" "$work/old.app"
fi
if ! mv "$bundle" "$output/IceMiceTV.app"; then
  [[ ! -d "$work/old.app" ]] || mv "$work/old.app" "$output/IceMiceTV.app"
  exit 1
fi
/usr/bin/xattr -dr com.apple.FinderInfo "$output/IceMiceTV.app"
/usr/bin/xattr -dr com.apple.ResourceFork "$output/IceMiceTV.app"
codesign --verify --strict "$output/IceMiceTV.app"
otool -l "$output/IceMiceTV.app/Contents/MacOS/IceMiceTV" | awk '/cmd LC_UUID/ {found=1} END {exit !found}'
echo "Built $output/IceMiceTV.app"
