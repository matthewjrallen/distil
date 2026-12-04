# Changelog

## 0.3.0

- Added **Edit Paths** with direct element selection, a collapsible hierarchy, and native fill, stroke, and opacity controls.
- Added **Document Colours** for finding, copying, and replacing matching paints, including conversion to `currentColor`.
- Path edits are undoable and saved with projects. Reset selected elements or all appearance edits from the element actions menu.
- Grid selection responds to the first click while preserving double-click to open Detail, modifier selection, and keyboard navigation.

## 0.2.4

- Source now opens on Optimised, so inspector changes are visible without switching versions. Choose Edited to edit the SVG source.

## 0.2.3

- Fixed horizontal scrolling for long SVG source lines.
- The Optimised source view now refreshes when an inspector change finishes processing.
- Remove Style Elements now applies matching static stylesheet rules to SVG elements before deleting the stylesheet.

## 0.2.2

- Enabled automatic updates for GitHub prereleases using a signed Sparkle feed and signed update archives.
- Added a link to GitHub Releases for builds that use manual updates.

## 0.2.1

- Fixed a Swift compiler crash when building the workspace view picker with Xcode 26.6.
- Fixed Sparkle framework embedding in Xcode builds so GitHub Actions can package the Universal app.

## 0.2.0

- Renamed the app to Distil.
- Added SVGO’s Remove Style Elements option under Styling and enabled it in built-in and existing custom presets. Disable it for SVGs that rely on embedded stylesheets.

## 0.1.0

- Native macOS Quick Workspace with SVG and folder imports, Grid, List and Detail.
- Bundled SVGO 4.1.0, configurable optimisation, presets, bulk XML edits and undo.
- Optional local projects with portable packages and atomic autosave.
- Preview and compare versions, edit source and export SVGs or ZIPs.
- Sparkle 2.10.1 integration and Universal DMG build tooling.
