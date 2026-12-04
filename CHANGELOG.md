# Changelog

## 0.7.0

- Manage presets in a dedicated window. Edit settings in a draft, duplicate presets, reorder custom presets, and restore factory settings for built-ins.
- Native help describes optimisation settings and plugin parameters in the workspace inspector and Preset Manager.
- Keep classes, remove detectably unused classes, remove specific names, or remove all classes. Optional style inlining protects stylesheets and classes when Distil detects unsupported CSS.
- View and remove class names in Edit Paths. Manual edits support Undo, Redo and Reset to Original.

## 0.6.0

- Duplicate one or more SVGs in Grid or List with Command-D, the Edit menu, or the asset menu. Distil assigns unique filenames, selects the copies and scrolls them into view.
- Copies retain the imported, edited and optimised SVGs, along with colour history, canvas and artwork edits, optimisation overrides and tags. Undo and Redo work on the whole selection.

## 0.5.0

- Edit canvas and artwork dimensions independently in SVG user units. Each aspect ratio lock captures the current ratio and works per file in a selection.
- Centre, align, scale, fit or fill artwork, and fit or square the canvas. The live preview shows original and current dimensions, optional guides and clipping warnings.
- Reset to the exact imported SVG and re-optimise with current settings. Reset the canvas, artwork size, artwork position, colours or file optimisation settings individually.
- Bulk sizing and resets are undoable as one action. Saved projects and restored Quick Workspaces retain sizing preferences and artwork transforms.

## 0.4.0

- Added **Canvas** in Detail and **Edit Canvas…** for bulk editing. Extend, fit, align, pad, or explicitly crop the viewBox independently of the artwork.
- Added aspect ratio and Canvas presets, responsive or custom dimension attributes, and guided before-and-after previews with zoom and edge handles.
- Canvas edits support Undo and Redo, independent reset, and project defaults. Optimisation preserves edited canvas geometry and warns about conflicting SVGO settings.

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
