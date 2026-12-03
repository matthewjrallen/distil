#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
profile=Configuration/PrereleaseUpdates.plist
export APP_IDENTIFIER=local.svgoptimiser
SPARKLE_FEED="$(plutil -extract FeedURL raw "$profile")"
SPARKLE_PUBLIC_KEY="$(plutil -extract PublicKey raw "$profile")"
export SPARKLE_FEED SPARKLE_PUBLIC_KEY
Scripts/build.sh
Scripts/package.sh
