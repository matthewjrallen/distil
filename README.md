# Distil

Distil is a native SwiftUI app for compressing, editing and organising SVGs on macOS 15 or later. It bundles SVGO 4.1.0 and runs optimisation locally in JavaScriptCore. Install the Universal app on Apple Silicon or Intel Macs. The app uses Liquid Glass on macOS 26 and material styling on macOS 15.

## Install

1. Download the DMG and SHA-256 sums from [GitHub Releases](https://github.com/matthewjrallen/distil/releases).
2. Open the DMG and drag **Distil** into **Applications**.
3. Open the app from Applications. Node.js, npm, Homebrew and the SVGO CLI are only relevant to development. The installed app needs none of them.

The personal build is ad hoc signed. Gatekeeper may reject a downloaded copy of a personal build. Use a Developer ID–signed, notarised release for public distribution. See [Release instructions](Docs/Release.md).

## Quick Workspace

Drop SVGs or folders into the window, choose **Add Files**, or use **Paste SVG** to import markup. The Balanced preset runs automatically by default. Use the inspector to change workspace defaults with an empty selection, or select assets to edit individual settings or apply a complete preset. The properties and rename sheets show a preview before applying bulk changes. Presets enable **Remove Style Elements**, which applies matching static CSS rules before removing their stylesheet. Turn it off under **Styling** for artwork that depends on dynamic selectors, media queries or other stylesheet-only rules.

Use Grid or List to review the collection. Double-click an asset to open original, edited and optimised previews, a comparison, an editable SVG source and a line diff. Export a version to an individual file, a folder or a ZIP. The export sheet previews filenames and exposes conflict handling. You can also save alongside the source or explicitly replace it with a backup.

Quick Workspace data lives in memory unless **Restore the Quick Workspace** is enabled or you save the workspace as a project.

## Edit paths and colours

Open an SVG in Detail and choose **Edit Paths**. Click the artwork or use **Elements** to select a shape or group. Command-click to add or remove elements, click empty space to deselect, or choose **Select All Elements** from the actions menu. Use the zoom control and scroll or Option-drag to pan.

Use the appearance controls to set fill, stroke, stroke width, and opacity. Choose a native colour, enter a hex or RGBA value, or set the paint to none, `currentColor`, or inherited. The inspector shows the source of a paint and indicates mixed values and references. Group paint can be inherited by children, and group opacity affects the full group.

**Document Colours** groups computed paints from editable shapes and lines. Use a swatch’s menu to select matching elements, copy the colour, or replace a solid colour throughout the document or within the selection. Replacements write overrides on the matching shapes and retain the source stylesheet. Gradients and patterns appear as references. Edit Paths preserves definitions, symbols, and referenced artwork and leaves their internal geometry outside the editable hierarchy.

Distil edits the working SVG and automatically updates its optimised version when automatic optimisation is enabled. Use **Undo** and **Redo**, or reset selected appearance edits or all Path Editor edits from the actions menu. Projects save the edits and their reset values. Replacing the markup through the Source editor starts a new appearance-edit history for that SVG.

## Edit the canvas

Open **Canvas** in Detail, or select files in Grid or List and choose **Edit Canvas…** from the context menu. Review the **Before** and **After** previews and inspect the viewBox, outer width and height attributes, and measured artwork bounds. Use the Guides menu, Fit, zoom, and drag to inspect the proposed viewport. In Custom or Crop mode, drag an edge handle or enter the dimensions and origin directly.

- **Square an icon.** Choose **Extend Canvas**, **1:1 · Square**, and **Centre**. A `0 0 240 120` viewBox becomes `0 -60 240 240`. On a batch, **Individual Proportions** extends each SVG from its own starting canvas.
- **Add space around artwork.** Choose **Fit to Artwork** and set padding, or use **Square with 10% padding** to pad each existing canvas and extend it to a square. Percentage padding uses the reference width for left and right and its height for top and bottom.
- **Centre uneven artwork.** Choose **Centre Artwork** from Quick Actions to recalculate the origin and keep the current canvas dimensions. Fit to Artwork can provide a larger canvas if the geometry extends beyond the current one.
- **Set a shared size.** Choose **Common Dimensions**, enter a width and height, and review each file’s proposed canvas. Increase the size if a file cannot fit. **Crop Canvas** explicitly changes what is visible and keeps the SVG elements.
- **Keep an SVG responsive.** Choose **Responsive** to keep the viewBox and omit fixed width and height. **Match Canvas**, **Preserve Existing**, and **Custom** control the root attributes. If SVGO has a conflicting dimension setting, the edited file is available immediately and optimisation can resume after you resolve the warning.

Each file keeps the canvas that was present before its first Canvas edit. Reapplying padding or a ratio uses that starting canvas. **Reset Canvas** restores it, and **Restore Imported Canvas** restores the imported root viewport attributes. Both preserve path and colour edits. Use **Canvas Presets** to save reusable settings or set a default for the current project.

Artwork bounds include transformed shapes and stroke extents. Clipping, masking, stroke joins, and transformed envelopes can leave conservative margins. Filters, markers, reference instances, text, animations, relative geometry, and blocked external resources can make automatic fitting unavailable. In those cases, use the starting canvas or review an explicit viewBox manually. Preview guides and handles are editor overlays.

## Projects

Use **New Project** for an empty collection or **Save as Project** to retain a Quick Workspace. The sidebar opens, duplicates, renames and exports projects. Asset context menus let you copy or move files between collections. Projects autosave their imported bytes, edits, optimised output, settings and engine version.

Use **Export Project Package** for portable backups, or copy the packages from **Settings › Projects › Reveal Project Storage**. Managed packages live in `~/Library/Application Support/SVG Optimiser/Projects`. Distil uses the same storage location as version 0.1.0. Each `.svgproject` includes the SVG versions and a versioned manifest. Portable exports omit machine-specific source and destination paths. SVGs can still contain external references. The preview reports recognised references and renders without fetching resources. Back up or transfer referenced resources separately when applicable.

## Build from source

Use Xcode 26 or later with the macOS 26 SDK or newer. Open `Distil.xcodeproj`, pick the **Distil** scheme and choose **Run**. Xcode resolves the pinned Sparkle package. The pinned SVGO bundle is checked in so an app build can use it without Node.js.

```sh
xcodebuild -project Distil.xcodeproj -scheme 'Distil' -destination 'platform=macOS' test
Scripts/build.sh
Scripts/package.sh
```

The build and packaging scripts produce the Universal app, DMG, Sparkle ZIP and SHA-256 sums under `dist/`. On a Command Line Tools host with compatible SDKs, the build script can assemble the app using Swift Package Manager. See [Developer notes](Docs/Development.md) for tests, engine updates and manual verification gates.

## Updates and support

GitHub downloads starting with 0.2.2 use [Sparkle](https://sparkle-project.org/documentation/) for signed updates. If you have 0.2.1 or earlier, install the newer DMG from GitHub once. After that, choose **Distil › Check for Updates…** or manage automatic checks in **Settings › Updates**. The app’s About panel shows the bundled SVGO version. See [Release instructions](Docs/Release.md) for the signed update workflow.

Report reproducible problems via [GitHub Issues](https://github.com/matthewjrallen/distil/issues). Include the app and macOS versions, the preset or configuration and a minimal SVG that you have permission to share. See [Security](SECURITY.md) for private reports and [Third-party notices](THIRD_PARTY_NOTICES.md) for bundled dependencies.
