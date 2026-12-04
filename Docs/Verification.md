# Verification

## Distil 0.7.0

- All 79 Swift tests passed on the Apple Silicon development Mac. The new cases cover preset drafts and factory restoration, default migration and deletion, project snapshots, native tooltip text and interaction, bulk class policy, and manual class removal with Undo, Redo and reset.
- WebKit rendered the original and the optimised class-dependent fixture pixel for pixel after static styles were inlined and class attributes were removed. Separate tests checked that dynamic CSS stays intact when inlining is declined.
- The 15 engine parity cases exercised the pinned SVGO version, the bundled browser engine and JavaScriptCore. Invalid SVG input was rejected.

## Distil 0.6.0

- All 64 Swift tests passed on the Apple Silicon development Mac. The new cases cover single and bulk duplication, filename conflicts, retained edit and optimisation state, independent reset, project and Quick Workspace reopen, shared storage after removing the source, and native Grid and List scrolling.
- In a 10,000-asset workspace, duplication and subsequent selection changes completed synchronously in the workflow test. The existing Grid and List selection tests also passed.
- SVGO 4.1.0 matched across the 12 engine parity cases and rejected invalid input.

## Distil 0.5.0

- All 56 Swift tests passed on the Apple Silicon development Mac. The added cases cover per-file aspect ratio locks, fractional sizes, alignment and placement, independent resets, clipping and padding, bulk Undo and Redo, legacy project manifests, Quick Workspace and project reopen, and rendered SVGO export bounds.
- SVGO 4.1.0 matched across Node.js, the browser bundle and JavaScriptCore on 12 fixture/configuration combinations and rejected invalid input.
- The Universal personal prerelease uses build 9 and the established prerelease Sparkle feed. Use the release assets and SHA-256 checksums together.

## Run on the development Mac

- Swift Package Manager compiled the app for a macOS 15 deployment target using the macOS 26.5 SDK. The host was Apple Silicon with macOS 27.0.1 and Command Line Tools.
- All 22 Swift tests passed. The automated suite covers optimisation and every exposed plugin, legacy preset migration, setting mapping, cancellation, SVG parsing and XML changes, selection and mixed settings, Undo and Redo, stale-job rejection, Safe and Balanced document semantics and pixel comparisons of two fixtures, project creation and autosave, portable projects, interrupted saves, validation of a 512-asset project, ZIP archives and export conflicts.
- SVGO's pinned Node build, browser bundle and JavaScriptCore matched on twelve fixture/configuration combinations and rejected malformed markup. The JavaScriptCore comparison also succeeded with an ad hoc Hardened Runtime signature.
- The Universal build contained both arm64 and x86_64 slices in the app and Sparkle. Deep code-sign verification, DMG mounting, the Applications shortcut, ZIP integrity and both SHA-256 sums were checked.
- Launch Services opened the app and delivered fixture file URLs. The native workspace window remained open.
- The pinned Sparkle tools generated and verified a signed ZIP enclosure and appcast using a disposable EdDSA key. The test used a local app copy and a deliberately invalid network destination.
- Sparkle validated a signed feed and ZIP, installed an ad hoc–signed update, and relaunched the second build in an isolated two-build smoke test using a loopback server and a disposable signing key.

## Release checks still required

- Run the checked-in Xcode scheme and GitHub Actions on a host with full Xcode.
- Install the app from the DMG on clean Apple Silicon and Intel Macs with no development tools. Cover macOS 15 with the material fallback and macOS 26 or later with Liquid Glass.
- Exercise Finder and Dock import, keyboard navigation, VoiceOver, Reduce Motion and Reduce Transparency, resizing, light and dark appearances, visual SVG comparisons, and grid responsiveness on a large project.
- Validate complex artwork and accessibility after applying Safe and Balanced. The automated checks cover two rendered fixtures, representative document features and engine parity. Broader fidelity across renderers remains a manual release check.
- Configure production signing and Pages. Test installation and a real Developer ID–signed update between two consecutive builds as described in [Release](Release.md). Verify that settings, presets, project manifests and original SVGs survive the update.
