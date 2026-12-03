#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
swift -module-cache-path "$tmp/cache" Scripts/render-icon.swift Branding/AppIcon.svg "$tmp/AppIcon.iconset"
# Pack the normal and Retina representations as PNG-backed ICNS elements.
python3 - "$tmp/AppIcon.iconset" <<'PY'
from pathlib import Path
from struct import pack
import sys

icons = Path(sys.argv[1])
representations = {
    "icp4": "16x16", "ic11": "16x16@2x",
    "icp5": "32x32", "ic12": "32x32@2x",
    "ic07": "128x128", "ic13": "128x128@2x",
    "ic08": "256x256", "ic14": "256x256@2x",
    "ic09": "512x512", "ic10": "512x512@2x",
}
parts = []
for code, resolution in representations.items():
    data = (icons / f"icon_{resolution}.png").read_bytes()
    parts.append(pack(">4sI", code.encode("ascii"), len(data) + 8) + data)
result = b"".join(parts)
Path("Configuration/AppIcon.icns").write_bytes(pack(">4sI", b"icns", len(result) + 8) + result)
PY
