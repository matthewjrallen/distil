# Distil — Agent instructions

Native SwiftUI SVG optimisation, editing and organisation app for macOS 15+, Universal. The pinned SVGO bundle runs locally inside JavaScriptCore; installed builds must not require Node, npm or Homebrew.

## Agent workflow

- Read this file, applicable nested instructions, README, roadmap and relevant architecture/build/release documentation before editing. Inspect the implementation rather than guessing paths or APIs.
- Keep changes scoped to the requested issue or milestone. Preserve user edits; never silently stash, reset, discard or overwrite unrelated work.
- Start from the latest origin/main in a separate task branch or worktree. Reuse existing task branches where appropriate. Use `release/<version>` for planned version updates, `hotfix/<version>` for hotfix releases, and `feature/<name>`, `fix/<name>` or `docs/<name>` otherwise. Avoid overlapping worktrees and coordinate concurrent agents.
- Review the diff, run relevant checks, update documentation and changelog as appropriate, and commit only task-related changes. Push the branch and open a PR to main with a summary, tests, limitations and relevant issue links. Leave it open for Matthew to review and merge unless explicitly instructed otherwise. Never push directly to main, bypass protection, force-push or rewrite published history. If blocked, report the blocker.
- Keep native macOS UI conventions, keyboard navigation, accessibility, responsive layout and light/dark appearance. Prefer existing services, Apple frameworks and pinned dependencies; avoid unrelated rewrites or new dependencies. Preserve settings, data and bundle identity. Do not add telemetry, mandatory accounts or change licensing without approval.
- Use isolated fixtures and temporary directories for tests. Do not report unperformed checks as passed. Report the branch, PR URL, tests actually run and remaining manual checks.

## Release gate

- Documentation-only and non-versioned work must not bump versions, tag builds or publish releases. For requested version updates, inspect existing versions, milestones and tags; keep marketing version, increasing build number, tag, assets and update metadata consistent.
- Before merge, build/test and stage local artifacts only. Publish only from the reviewed release commit on main after the PR is merged and validation succeeds, following the project-specific release policy below. Older instructions to commit directly to main are superseded by this PR-first gate. Report any conflicting release automation; do not bypass the gate.
- Preserve published tags/assets, bundle ID, signing identity, public key and feed URL. Never expose private keys, credentials or signing secrets, generate replacement keys for existing installations, or claim signing/notarisation that did not occur. If credentials, toolchain or hardware are unavailable, report the blocker rather than invent results.
- For Sparkle releases, sign the exact final ZIP and feed using the established tooling; verify archive signature, version/build, checksum, download URL and deployed HTTPS feed. Keep previous entries intact. Distinguish ad hoc macOS signing from Sparkle signing and Apple notarisation.

## Project-specific requirements

- Read [README.md](README.md), [Docs/Development.md](Docs/Development.md), [Docs/Release.md](Docs/Release.md) and existing tests before work. Preserve the Xcode project and supported CLT/SPM packaging fallback. Keep SVGO pinned unless an engine update is requested; verify generated bundle and notices when changing it.
- Preserve exact original imported bytes, edited and optimised versions, undo/redo, independent copies, project autosave and backwards-compatible .svgproject manifests/settings. Keep the established SVG Optimiser project storage path.
- Keep path editing, inherited paint, references, CSS, gradients, masks, symbols and multi-selection semantics intact. Treat uncertain CSS/class removal conservatively. Do not fetch external preview resources or execute untrusted SVG content outside the established restricted engine.
- Distinguish canvas/viewBox dimensions from painted artwork bounds; preserve independent aspect-ratio locks, alignment anchors and per-file ratios. Require review for clipping or unsafe geometry. Keep reset-to-original exact and targeted resets undoable.
- Maintain responsive grid/list selection and background optimisation; do not block UI on bulk processing. Preserve presets, IDs, snapshots and user overrides; explain destructive settings with native help. Never silently overwrite source files; use explicit replace with backup, conflict handling and export preview.
- Run `xcodebuild -project Distil.xcodeproj -scheme 'Distil' -destination 'platform=macOS' test` on full Xcode where available, plus `Scripts/build.sh` and `Scripts/package.sh` for packaging changes. Follow Docs/Development.md for engine and manual regression checks. Test representative SVG fixtures, round trips, undo, presets and exports.

## Distil release policy

- Follow Docs/Release.md: personal pre-releases use `Scripts/build-prerelease.sh`, verified GitHub DMG/ZIP/checksums and `Scripts/publish-prerelease-feed.sh vVERSION` after merge. Retain local.svgoptimiser, the distil-prerelease Keychain identity and https://matthewallen.me/distil/prerelease/appcast.xml on gh-pages.
- Keep the stable workflow disabled until the documented official two-build verification and explicit approval. Developer ID distribution needs valid signing/notarisation credentials; do not change Pages source or signing identity as part of routine work.
