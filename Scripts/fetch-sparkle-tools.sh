#!/bin/bash
set -euo pipefail
version=2.10.1
checksum=1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27
destination="${1:-build/sparkle-tools}"
mkdir -p "$destination"
archive="$destination/Sparkle-$version.tar.xz"
curl --fail --silent --show-error --location --retry 3 \
    "https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-$version.tar.xz" -o "$archive"
printf '%s  %s\n' "$checksum" "$archive" | shasum -a 256 -c
tar -xJf "$archive" -C "$destination"
