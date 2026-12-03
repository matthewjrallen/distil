#!/bin/bash
# Exercise the pinned Sparkle tools with a temporary key and a local copy of an app.
set -euo pipefail
cd "$(dirname "$0")/.."
tools="${SPARKLE_TOOLS:-$PWD/build/sparkle-tools/bin}"
app="${1:-$PWD/dist/SVG Optimiser.app}"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
umask 077
cat > "$tmp/TestKey.swift" <<'SWIFT'
import CryptoKit
import Foundation

let key = Curve25519.Signing.PrivateKey()
try (key.rawRepresentation.base64EncodedString() + "\n" + key.publicKey.rawRepresentation.base64EncodedString())
    .write(toFile: CommandLine.arguments[1], atomically: true, encoding: .utf8)
SWIFT
swift -module-cache-path "${CLANG_MODULE_CACHE_PATH:-$tmp/cache}" "$tmp/TestKey.swift" "$tmp/signing"
SPARKLE_PRIVATE_KEY="$(sed -n '1p' "$tmp/signing")"
export SPARKLE_PRIVATE_KEY
public_key="$(sed -n '2p' "$tmp/signing")"
export SPARKLE_TOOLS="$tools"
rm "$tmp/signing"
stage="$tmp/SVG Optimiser.app"
ditto "$app" "$stage"
plist="$stage/Contents/Info.plist"
for key in SUFeedURL SUPublicEDKey SUVerifyUpdateBeforeExtraction SURequireSignedFeed; do
    /usr/libexec/PlistBuddy -c "Delete :$key" "$plist" >/dev/null 2>&1 || true
done
/usr/libexec/PlistBuddy -c "Add :SUFeedURL string https://updates.example.invalid/appcast.xml" "$plist"
/usr/libexec/PlistBuddy -c "Add :SUPublicEDKey string $public_key" "$plist"
/usr/libexec/PlistBuddy -c "Add :SUVerifyUpdateBeforeExtraction bool true" "$plist"
/usr/libexec/PlistBuddy -c "Add :SURequireSignedFeed bool true" "$plist"
codesign --force --sign - "$stage"
ditto -c -k --keepParent "$stage" "$tmp/Smoke.zip"
printf '%s\n' '# Local signature smoke test' 'This release archive is used to verify the signed appcast tooling.' > "$tmp/Notes.md"
Scripts/appcast.sh "$tmp/Smoke.zip" 'https://updates.example.invalid/download/' "$tmp/Notes.md" "$tmp/site"
test -s "$tmp/site/appcast.xml"
echo "Verified signed Sparkle appcast and archive with an ephemeral key."
