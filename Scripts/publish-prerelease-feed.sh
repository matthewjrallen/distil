#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

tag="${1:-}"
if [[ ! "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "Usage: $0 vMAJOR.MINOR.PATCH" >&2
    exit 2
fi
version="${tag#v}"
root="$PWD"
profile=Configuration/PrereleaseUpdates.plist
repo="$(plutil -extract RepositoryURL raw "$profile")"
feed="$(plutil -extract FeedURL raw "$profile")"
public_key="$(plutil -extract PublicKey raw "$profile")"
SPARKLE_KEY_ACCOUNT="$(plutil -extract SigningAccount raw "$profile")"
SPARKLE_TOOLS="${SPARKLE_TOOLS:-$root/build/sparkle-tools/bin}"
export SPARKLE_KEY_ACCOUNT SPARKLE_TOOLS
unset SPARKLE_PRIVATE_KEY

if [ "$("$SPARKLE_TOOLS/generate_keys" --account "$SPARKLE_KEY_ACCOUNT" -p)" != "$public_key" ]; then
    echo "The prerelease signing key in Keychain does not match the published public key." >&2
    exit 1
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
name="Distil-$version.zip"
local_archive="${OUTPUT_DIR:-$root/dist}/$name"
archive="$tmp/$name"
download_prefix="$repo/releases/download/$tag/"
if [ ! -f "$local_archive" ]; then
    echo "Keep the locally built $name available to verify the public archive before signing." >&2
    exit 1
fi
curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' --retry 3 \
    "$download_prefix$name" -o "$archive"
if ! cmp -s "$local_archive" "$archive"; then
    echo "The downloaded archive differs from the locally built ZIP." >&2
    exit 1
fi
unzip -p "$archive" Distil.app/Contents/Info.plist > "$tmp/Info.plist"
for pair in "CFBundleIdentifier:local.svgoptimiser" "CFBundleShortVersionString:$version" \
    "SUPublicEDKey:$public_key" "SUFeedURL:$feed" \
    "SUVerifyUpdateBeforeExtraction:true" "SURequireSignedFeed:true" "SUSignedFeedFailureExpirationInterval:0"; do
    if [ "$(plutil -extract "${pair%%:*}" raw "$tmp/Info.plist")" != "${pair#*:}" ]; then
        echo "The published archive has an unexpected ${pair%%:*} value." >&2
        exit 1
    fi
done

awk -v version="$version" '
    /^## / && keep { exit }
    /^## / && ($2 == version || $2 == "[" version "]") { keep=1; next }
    keep { print }
' CHANGELOG.md > "$tmp/notes.md"
grep -q '[[:alnum:]]' "$tmp/notes.md"
Scripts/appcast.sh "$archive" "$download_prefix" "$tmp/notes.md" "$tmp/signed"

git clone --quiet --depth 1 --branch gh-pages "$repo.git" "$tmp/pages"
current="$tmp/pages/prerelease/appcast.xml"
candidate="$tmp/signed/appcast.xml"
"$SPARKLE_TOOLS/sign_update" --account "$SPARKLE_KEY_ACCOUNT" --verify "$current"
python3 - "$current" "$candidate" "$version" <<'PY'
import sys
import xml.etree.ElementTree as ET

current, candidate, version = sys.argv[1:]
sparkle = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
item = ET.parse(candidate).find("./channel/item")
if item is None or item.findtext(sparkle + "shortVersionString") != version:
    raise SystemExit("The candidate appcast does not match the requested release.")
new_build = int(item.findtext(sparkle + "version") or "0")
if not new_build:
    raise SystemExit("The candidate appcast has no valid build number.")
for item in ET.parse(current).findall("./channel/item"):
    old_build = int(item.findtext(sparkle + "version") or "0")
    if new_build <= old_build:
        raise SystemExit("The build number must increase for every prerelease.")
PY

cp "$candidate" "$current"
git -C "$tmp/pages" add prerelease/appcast.xml
git -C "$tmp/pages" commit -m "Publish Distil $version prerelease appcast"
git -C "$tmp/pages" push origin gh-pages
echo "GitHub Pages will deploy the signed appcast at $feed"
