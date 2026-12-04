#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
output="${OUTPUT_DIR:-$root/dist}"
mkdir -p "$output"
output="$(cd "$output" && pwd)"
app="$output/Distil.app"
version="${APP_VERSION:-0.6.0}"
build="${APP_BUILD:-10}"
identifier="${APP_IDENTIFIER:-local.svgoptimiser}"
identity="${DEVELOPER_ID:--}"
source_repo="${PROJECT_REPOSITORY_URL:-$(git remote get-url origin 2>/dev/null || true)}"
source_repo="${source_repo%.git}"
sdk="${SDK_PATH:-}"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
stage="$tmp/Distil.app"
mkdir -p "$stage/Contents/"{MacOS,Resources,Frameworks}

if xcodebuild -version >/dev/null 2>&1 && [ "${USE_SWIFTPM:-0}" != 1 ]; then
    xcodebuild -project Distil.xcodeproj -scheme 'Distil' -configuration Release \
        -destination 'generic/platform=macOS' -derivedDataPath "$root/build/Xcode" \
        ARCHS='arm64 x86_64' ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO \
        PRODUCT_BUNDLE_IDENTIFIER="$identifier" MARKETING_VERSION="$version" CURRENT_PROJECT_VERSION="$build" build
    ditto "$root/build/Xcode/Build/Products/Release/Distil.app" "$stage"
else
    # Prefer the installed macOS 26 SDK for Command Line Tools builds.
    if [ -z "$sdk" ]; then
        fallback="$(xcode-select -p)/SDKs/MacOSX26.sdk"
        if [ -d "$fallback" ]; then sdk="$fallback"; fi
    fi
    flags=(--disable-sandbox --cache-path "$root/.build/cache" --config-path "$root/.build/config" --security-path "$root/.build/security")
    [ -z "$sdk" ] || flags+=(--sdk "$sdk")
    export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$root/.build/clang-cache}"
    export SWIFTPM_MODULECACHE_OVERRIDE="${SWIFTPM_MODULECACHE_OVERRIDE:-$CLANG_MODULE_CACHE_PATH}"
    for arch in arm64 x86_64; do
        products="$root/.build/universal-$arch"
        swift build "${flags[@]}" --scratch-path "$products" --arch "$arch" -c release --product SVGOptimiser \
            -Xlinker -rpath -Xlinker '@executable_path/../Frameworks'
        directory="$(swift build "${flags[@]}" --scratch-path "$products" --arch "$arch" -c release --show-bin-path)"
        if [ "$arch" = arm64 ]; then
            arm="$directory/SVGOptimiser"
            ditto "$directory/SVGOptimiser_OptimiserCore.bundle" "$stage/Contents/Resources/SVGOptimiser_OptimiserCore.bundle"
            ditto "$directory/Sparkle.framework" "$stage/Contents/Frameworks/Sparkle.framework"
        else
            lipo -create "$arm" "$directory/SVGOptimiser" -output "$stage/Contents/MacOS/Distil"
        fi
    done
    cp Configuration/Info.plist "$stage/Contents/Info.plist"
    cp Configuration/AppIcon.icns Configuration/Sparkle-LICENSE.txt "$stage/Contents/Resources/"
fi

plist="$stage/Contents/Info.plist"
set_string() { /usr/libexec/PlistBuddy -c "Set :$1 $2" "$plist" 2>/dev/null || /usr/libexec/PlistBuddy -c "Add :$1 string $2" "$plist"; }
set_bool() { /usr/libexec/PlistBuddy -c "Set :$1 $2" "$plist" 2>/dev/null || /usr/libexec/PlistBuddy -c "Add :$1 bool $2" "$plist"; }
set_string CFBundleShortVersionString "$version"
set_string CFBundleVersion "$build"
set_string CFBundleIdentifier "$identifier"
if [[ "$source_repo" == https://* ]]; then set_string ProjectRepositoryURL "$source_repo"; fi
if [[ -n "${SPARKLE_PUBLIC_KEY:-}" || -n "${SPARKLE_FEED:-}" ]]; then
    [[ "${SPARKLE_FEED:-}" == https://* ]] || { echo "Provide an HTTPS SPARKLE_FEED." >&2; exit 1; }
    [[ "$(printf '%s' "${SPARKLE_PUBLIC_KEY:-}" | base64 -D | wc -c | tr -d ' ')" == 32 ]] || { echo "Supply Sparkle’s 32-byte EdDSA public key." >&2; exit 1; }
    set_string SUFeedURL "$SPARKLE_FEED"
    set_string SUPublicEDKey "$SPARKLE_PUBLIC_KEY"
    set_bool SUVerifyUpdateBeforeExtraction true
    set_bool SURequireSignedFeed true
    /usr/libexec/PlistBuddy -c "Add :SUSignedFeedFailureExpirationInterval integer 0" "$plist"
    set_bool SUEnableAutomaticChecks true
fi
cp LICENSE "$stage/Contents/Resources/LICENSE.txt"
plutil -lint "$plist"

sign() {
    if [ "$identity" = "-" ]; then
        codesign --force --sign - "$1"
    else
        codesign --force --timestamp --options runtime --sign "$identity" "$1"
    fi
}

framework="$stage/Contents/Frameworks/Sparkle.framework"
# Sign executable code from the innermost items up.
while IFS= read -r -d '' bundle; do sign "$bundle"; done < <(
    find "$framework/Versions" -depth -type d \( -name '*.xpc' -o -name '*.app' \) -print0
)
for binary in "$framework"/Versions/*/Autoupdate; do
    if [[ "$binary" != */Current/* && -f "$binary" ]]; then sign "$binary"; fi
done
sign "$framework"
sign "$stage"
for arch in arm64 x86_64; do
    lipo "$stage/Contents/MacOS/Distil" -verify_arch "$arch"
    lipo "$framework/Sparkle" -verify_arch "$arch"
done
codesign --verify --deep --strict "$stage"
if [ -n "${NOTARY_PROFILE:-}" ]; then
    ditto -c -k --keepParent "$stage" "$tmp/notarise.zip"
    notary_args=(--keychain-profile "$NOTARY_PROFILE")
    if [ -n "${NOTARY_KEYCHAIN:-}" ]; then notary_args+=(--keychain "$NOTARY_KEYCHAIN"); fi
    xcrun notarytool submit "$tmp/notarise.zip" "${notary_args[@]}" --wait
    xcrun stapler staple "$stage"
    xcrun stapler validate "$stage"
fi
# The output location is build-owned. Stage the new app before replacing the previous build.
if [ -e "$app" ]; then
    mv "$app" "$tmp/Previous.app"
    if ! ditto "$stage" "$app"; then
        rm -rf "$app"
        mv "$tmp/Previous.app" "$app"
        exit 1
    fi
else
    ditto "$stage" "$app"
fi
echo "$app"
