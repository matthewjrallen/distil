# SVG Optimiser implementation plan

1. Pin SVGO and Sparkle. Test the official browser entry in JavaScriptCore before adopting it. Set up macOS 15 targets and shared model tests.
2. Implement import, Quick Workspace, bounded background processing, Grid, List and Detail, and restricted previews.
3. Implement typed plugin options, presets, per-setting overrides, bulk XML edits, rename previews, and undo.
4. Implement optional project packages, atomic autosave, portability, and asset transfer.
5. Implement original, edited, and optimised comparison, source editing, and conflict-aware export.
6. Refine native controls, accessibility, Liquid Glass and fallback materials, and branding.
7. Add Sparkle, universal builds, DMG and ZIP packaging, and gated release automation.
8. Verify workflows and document release gates.

## Technical decisions

- Shared value types represent workspaces, assets, configurations, and overrides. Optimisation snapshots capture original or edited bytes and effective settings. Result revisions prevent superseded work from updating the interface.
- Use versioned project packages with SHA-256-addressed SVG blobs and an atomic manifest. An interrupted save leaves the preceding manifest readable. The package reader validates schema, file kind, bounds, and content hashes.
- Use a dedicated JavaScriptCore context per worker. SVG inputs are data. JavaScript is supplied by the bundled engine. An input-size limit and cooperative cancellation bound queued work. JavaScriptCore calls already in progress can finish before cancellation takes effect.
- Use a restricted image document for rendering. Original bytes continue to serve as the immutable source.


## Implementation status

- Native app, official JavaScriptCore bridge, core models and test targets implemented.
- Quick Workspace, file and folder import, Grid, List and Detail, and bounded processing implemented.
- Built-in and custom presets, mixed-state optimisation controls, file overrides, XML property edits, rename previews, and Undo and Redo implemented.
- Managed projects, atomic autosave, package validation, transfer, portable backups and optional Quick Workspace restoration implemented for schema 1. Future migrations require a version-specific conversion and a backup.
- Original, edited and optimised previews, source editing and diff, conflict-aware folder export and ZIP export implemented. Pixel-difference overlays are deferred.
- App branding, Liquid Glass, fallback materials and accessible controls implemented. Full interaction, appearance and assistive-technology review is pending.
- Sparkle, the Universal app and DMG build, appcast scripts and gated GitHub Actions implemented. Local package verification and signed appcast smoke verification ran. Developer ID notarisation, GitHub deployment and a real two-build update remain release gates.
- See [Verification](Docs/Verification.md) for tests run and the remaining manual matrix.
