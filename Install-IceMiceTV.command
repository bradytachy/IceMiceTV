#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
case "${1:-}" in
  ""|--version) ;;
  *) echo "Usage: $0 [--version]" >&2; exit 2 ;;
esac
temp="$(mktemp -d "${TMPDIR:-/tmp}/IceMiceTV-install.XXXXXX")"
trap 'rm -rf "$temp"' EXIT

if [[ -x "$PWD/IceMiceTV.app/Contents/MacOS/IceMiceTV" ]]; then
  app="$temp/IceMiceTV.app"
  /usr/bin/ditto "$PWD/IceMiceTV.app" "$app"
else
  # A release is available as soon as its finished archive appears here.
  archive="$(/usr/bin/python3 - <<'PY'
from pathlib import Path
import re
packages = []
for path in Path.cwd().glob('IceMiceTV-*-macOS.zip'):
    match = re.fullmatch(r'IceMiceTV-([0-9]+(?:\.[0-9]+)+)-macOS\.zip', path.name)
    if match and path.is_file():
        packages.append((tuple(map(int, match[1].split('.'))), path.name))
if packages:
    print(max(packages)[1])
PY
)"
  if [[ -z "$archive" ]]; then
    echo "No IceMiceTV release found in $PWD. Place the release ZIP or its extracted IceMiceTV.app beside this launcher." >&2
    exit 1
  fi
  /usr/bin/ditto -x -k "$PWD/$archive" "$temp"
  app="$temp/IceMiceTV/IceMiceTV.app"
fi

if [[ ! -x "$app/Contents/MacOS/IceMiceTV" ]]; then
  echo "The selected release is missing its IceMiceTV executable." >&2
  exit 1
fi
/usr/bin/xattr -dr com.apple.FinderInfo "$app"
/usr/bin/xattr -dr com.apple.ResourceFork "$app"
/usr/bin/codesign --verify --strict "$app"
bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist")"
if [[ ! "$bundle_id" =~ ^org\.icemicetv\.viewer\.build-[0-9a-f]{24}$ ]]; then
  echo "This package does not contain a public IceMiceTV release." >&2
  exit 1
fi
if [[ "${1:-}" == "--version" ]]; then
  "$app/Contents/MacOS/IceMiceTV" --version
else
  /usr/bin/python3 -I -B "$app/Contents/Resources/update.py"
fi
