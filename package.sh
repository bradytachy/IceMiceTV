#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

output="${1:-dist}"
mkdir -p "$output"
output="$(cd "$output" && pwd)"
work="$(mktemp -d "$output/.package.XXXXXX")"
trap 'rm -rf "$work"' EXIT
package="$work/IceMiceTV"
./build.sh "$package"
/usr/bin/install -m 755 Install-IceMiceTV.command "$package/Install-IceMiceTV.command"

app="$package/IceMiceTV.app"
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Invalid release version: $version" >&2; exit 1; }
name="IceMiceTV-$version-macOS.zip"
/usr/bin/ditto -c -k --norsrc --noextattr --noacl --keepParent "$package" "$work/$name"

# Verify the app and installer as delivered by the ZIP.
/usr/bin/ditto -x -k "$work/$name" "$work/extracted"
restored="$work/extracted/IceMiceTV"
/usr/bin/codesign --verify --strict "$restored/IceMiceTV.app"
[[ -x "$restored/Install-IceMiceTV.command" ]]
[[ "$("$restored/Install-IceMiceTV.command" --version)" == "IceMiceTV $version" ]]

mv -f "$work/$name" "$output/$name"
echo "Created $output/$name"
