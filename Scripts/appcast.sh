#!/bin/bash
set -euo pipefail
if [ "$#" -ne 4 ]; then
    echo "Usage: $0 update.zip https://host/path/to/download/tag/ release-notes.md output-directory" >&2
    exit 2
fi
archive="$1"
prefix="$2"
notes="$3"
output="$4"
[[ "$prefix" == https://*/ ]] || { echo "Use an HTTPS download prefix with a trailing slash." >&2; exit 1; }
tools="${SPARKLE_TOOLS:-build/sparkle-tools/bin}"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$output"
zip_name="$(basename "$archive")"
cp "$archive" "$tmp/$zip_name"
cp "$notes" "$tmp/${zip_name%.zip}.md"

run_tool() {
    local tool="$1"
    shift
    if [ -n "${SPARKLE_PRIVATE_KEY:-}" ]; then
        printf '%s\n' "$SPARKLE_PRIVATE_KEY" | "$tools/$tool" --ed-key-file - "$@"
    elif [ -n "${SPARKLE_KEY_ACCOUNT:-}" ]; then
        "$tools/$tool" --account "$SPARKLE_KEY_ACCOUNT" "$@"
    else
        "$tools/$tool" "$@"
    fi
}
run_tool generate_appcast --download-url-prefix "$prefix" --embed-release-notes --maximum-deltas 0 "$tmp"
signature="$(python3 - "$tmp/appcast.xml" "$tmp/$zip_name" "$prefix$zip_name" <<'PY'
from pathlib import Path
import sys
import xml.etree.ElementTree as ET
feed, archive, link = sys.argv[1:]
items = ET.parse(feed).findall("./channel/item")
assert len(items) == 1
enclosure = items[0].find("enclosure")
assert enclosure.get("url") == link
assert int(enclosure.get("length")) == Path(archive).stat().st_size
signature = enclosure.attrib["{http://www.andymatuschak.org/xml-namespaces/sparkle}edSignature"]
print(signature)
PY
)"
run_tool sign_update --verify "$tmp/$zip_name" "$signature"
run_tool sign_update --verify "$tmp/appcast.xml"
cp "$tmp/appcast.xml" "$output/appcast.xml"
