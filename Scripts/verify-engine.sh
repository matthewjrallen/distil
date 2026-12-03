#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
(cd Engine && npm ci --ignore-scripts && node build.mjs --verify)
swiftc -module-cache-path "$tmp/cache" Engine/Parity.swift -o "$tmp/parity"
node Engine/parity.mjs "$tmp/parity"
