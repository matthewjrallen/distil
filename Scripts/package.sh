#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
output="${OUTPUT_DIR:-$PWD/dist}"
app="$output/SVG Optimiser.app"
plist="$app/Contents/Info.plist"
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist")"
name="SVG-Optimiser-$version"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/Install"
codesign --verify --deep --strict "$app"
ditto "$app" "$tmp/Install/SVG Optimiser.app"
ln -s /Applications "$tmp/Install/Applications"
hdiutil create -quiet -format UDZO -fs HFS+ -volname "SVG Optimiser" -srcfolder "$tmp/Install" "$tmp/$name.dmg"
if [ -n "${DEVELOPER_ID:-}" ]; then
    codesign --force --timestamp --sign "$DEVELOPER_ID" "$tmp/$name.dmg"
fi
if [ -n "${NOTARY_PROFILE:-}" ]; then
    notary_args=(--keychain-profile "$NOTARY_PROFILE")
    if [ -n "${NOTARY_KEYCHAIN:-}" ]; then notary_args+=(--keychain "$NOTARY_KEYCHAIN"); fi
    xcrun notarytool submit "$tmp/$name.dmg" "${notary_args[@]}" --wait
    xcrun stapler staple "$tmp/$name.dmg"
    xcrun stapler validate "$tmp/$name.dmg"
fi
ditto -c -k --sequesterRsrc --keepParent "$app" "$tmp/$name.zip"
hdiutil verify -quiet "$tmp/$name.dmg"
(cd "$tmp" && shasum -a 256 "$name.dmg" "$name.zip" > "$name-SHA256SUMS.txt")
mv "$tmp/$name.dmg" "$tmp/$name.zip" "$tmp/$name-SHA256SUMS.txt" "$output"
