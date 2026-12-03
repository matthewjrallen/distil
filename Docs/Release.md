# Release

## Personal builds

Run `Scripts/build.sh && Scripts/package.sh` on macOS with Xcode 26 or newer. Outputs are under `dist/`. The build uses `local.svgoptimiser` and ad hoc signing by default. The app can be used on the build Mac. Gatekeeper can restrict a downloaded ad hoc build. Public distribution requires a separately signed and notarised build.

### Signed personal updates

1. Run `Scripts/build-prerelease.sh` to build the Universal DMG and ZIP in `dist/` with the pinned HTTPS feed and public key in `Configuration/PrereleaseUpdates.plist`. Sparkle verifies the feed and archive before installing updates. The app continues to use the `local.svgoptimiser` identifier and ad hoc signing by default.
2. Publish the verified DMG, ZIP and checksums on GitHub and identify the ad hoc signing in the release notes. Use a strictly increasing build number and add a matching changelog entry.
3. Run `Scripts/fetch-sparkle-tools.sh` once, then run `Scripts/publish-prerelease-feed.sh vVERSION` with the published tag. Keep the locally built ZIP in `dist/`. The script checks that the public ZIP matches the local ZIP, verifies its embedded update settings, then signs the appcast with the `distil-prerelease` login Keychain key and pushes it to `gh-pages`. GitHub Pages serves the feed over HTTPS at [the prerelease appcast](https://matthewallen.me/distil/prerelease/appcast.xml). Wait for the Pages deployment before testing the public feed.

The private prerelease key stays in Keychain. Keep a protected backup of this key so subsequent builds can continue updating over the same feed. Users on 0.2.1 or earlier install 0.2.2 or later from the DMG once to establish the trust key and feed.

## Official builds

1. Choose the final `APP_IDENTIFIER` and keep it stable. Keep `APP_VERSION` semantic and `APP_BUILD` strictly increasing.
2. Install the Developer ID Application certificate. Set `DEVELOPER_ID` to the Keychain identity. Store notarisation credentials with `xcrun notarytool store-credentials` and set `NOTARY_PROFILE`.
3. Run `Scripts/fetch-sparkle-tools.sh` and use Sparkle’s `build/sparkle-tools/bin/generate_keys`. Supply the generated public EdDSA key via `SPARKLE_PUBLIC_KEY` and the HTTPS GitHub Pages appcast URL via `SPARKLE_FEED`. Use a private Keychain entry or protected CI secret for the EdDSA private key.
4. Run `Scripts/build.sh && Scripts/package.sh` with these variables. The scripts sign the framework and nested components, enable the Hardened Runtime, notarise and staple the app and DMG, and create the Sparkle ZIP and checksums. Sparkle's EdDSA key protects the update feed and archive. Developer ID establishes application identity with macOS.
5. Run `Scripts/appcast.sh dist/Distil-VERSION.zip https://HOST/PATH/ release-notes.md site` after substituting your version and actual download prefix. The script generates and verifies the signed feed and the archive signature with the pinned tools. Signed builds enable pre-extraction verification and signed feeds. Release notes are embedded so the feed signature protects them.

[Publishing updates](https://sparkle-project.org/documentation/publishing/) · [Sparkle customisation](https://sparkle-project.org/documentation/customization/)

## GitHub Actions

For official releases, configure a **GitHub Actions** Pages deployment that also preserves the existing `prerelease/appcast.xml` URL before changing the Pages source from the `gh-pages` branch. The stable workflow currently prepares the stable `appcast.xml`. Configure a `production` environment with required reviewers and protect stable version tags. Leave `ENABLE_STABLE_RELEASES` disabled until the official two-build test succeeds and publishing is authorised.

Set repository or environment variables `APP_IDENTIFIER`, `DEVELOPER_ID`, `SPARKLE_PUBLIC_KEY`, `SPARKLE_FEED`, `NOTARY_KEY_ID` and `NOTARY_ISSUER`. Configure secrets `DEVELOPER_CERTIFICATE` (base64 PKCS#12), `DEVELOPER_CERTIFICATE_PASSWORD`, `NOTARY_API_KEY` (base64 .p8) and `SPARKLE_PRIVATE_KEY` (exported EdDSA key). Keep all private keys outside the repository.

Add a matching version section to the changelog, then push an authorised stable tag such as `v1.0.0`. Release automation runs tests, verifies the engine, builds the app, prepares the signed feed, uploads a draft Release, and publishes it. After confirming each public asset is retrievable and matches the release checksums, it deploys the Pages artifact. If upload or verification fails, check the release and Pages deployment before retrying. If an incomplete draft exists, complete it or remove it in GitHub before rerunning. Use protected environments for review and avoid retroactively publishing older stable tags to the live feed.

## Required update verification

Build A and Build B with the same release identity, developer certificate and Sparkle key. B must have a greater build number. Install A from its DMG on a clean Mac. Add assets, save a project, change a preference and create a custom preset. Host B's ZIP and signed test feed over HTTPS and use **Check for Updates** in A. Verify the release notes, update, relaunch and compare settings, preset data, project manifests and SVG hashes. Repeat on the required OS and processor combinations and exercise cancellation and a tampered archive. Use the production feed only after this succeeds.
