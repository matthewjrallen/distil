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

## Manage optimisation presets

Open **Manage Presets** from the preset selector, the Workspace menu, or the Presets tab in Settings. Select a preset to edit its name, description and optimisation settings. **Save Changes** updates the library. **Revert Changes** restores the saved draft. Distil asks before switching away from or closing an unsaved draft.

Add presets from factory Balanced settings, an existing preset, or the current workspace. Duplicate any preset to make an independent custom copy. Use the sidebar’s context menu to reorder custom presets, choose the application default or restore factory settings for built-ins. If you delete the application default, choose a replacement. The manager imports and exports Distil preset JSON and supports plain SVGO JSON for settings that SVGO can represent.

Existing Distil preset libraries retain their IDs and settings. Distil gives conflicting legacy names unique suffixes and adds standalone defaults to the library. Saved SVGs and projects hold settings snapshots. To use changes from the library, apply the preset again to the selection or use it as the workspace default. Workspace defaults respect existing file overrides. Hover a setting in the inspector or manager for native help about its behavior and risks.

## Remove CSS classes

Under **Styling → CSS Classes**, preserve classes by default, remove unused classes, remove specific names, or remove all classes. Enter space-separated names to protect exceptions. Changes here affect optimised output. In **Edit Paths**, each selected element’s classes can be removed individually or together as an undoable source edit.

Unused-class removal preserves class selectors in parsed embedded CSS, including compound selectors. It keeps all classes when a class-attribute selector, script, external stylesheet reference or ambiguous rule makes the result uncertain. External website CSS and JavaScript can reference even a class with no detectable internal use.

**Inline Styles Before Removing Classes** uses SVGO to inline supported static rules before class removal. Distil keeps the classes and embedded stylesheets when it detects unsupported styling such as media rules, pseudo-classes or CSS variables. Review the output in its intended context, especially when external styles or scripts are involved. Export Distil preset JSON to retain selective removal, preservation lists or this safety check.

## Duplicate SVGs

Select SVGs in Grid or List and press **Command-D**, choose **Edit → Duplicate**, or choose **Duplicate** from a file’s context menu. Distil selects the copies and assigns available names such as `icon-copy.svg` and `icon-copy-2.svg`. Use **Rename** to change them.

Copies retain the original, edited and optimised versions, artwork and canvas edits, file settings and tags. **Reset to Original** restores the originally imported SVG. Copies have their own export history and no linked source file. A batch duplicates in one Undo action. Copies follow the current project autosave and Quick Workspace session settings.

## Edit paths and colours

Open an SVG in Detail and choose **Edit Paths**. Click the artwork or use **Elements** to select a shape or group. Command-click to add or remove elements, click empty space to deselect, or choose **Select All Elements** from the actions menu. Use the zoom control and scroll or Option-drag to pan.

Use the appearance controls to set fill, stroke, stroke width, and opacity. Choose a native colour, enter a hex or RGBA value, or set the paint to none, `currentColor`, or inherited. The inspector shows the source of a paint and indicates mixed values and references. Group paint can be inherited by children, and group opacity affects the full group.

**Document Colours** groups computed paints from editable shapes and lines. Use a swatch’s menu to select matching elements, copy the colour, or replace a solid colour throughout the document or within the selection. Replacements write overrides on the matching shapes and retain the source stylesheet. Gradients and patterns appear as references. Edit Paths preserves definitions, symbols, and referenced artwork and leaves their internal geometry outside the editable hierarchy.

Distil edits the working SVG and automatically updates its optimised version when automatic optimisation is enabled. Use **Undo** and **Redo**, or reset selected appearance edits or all Path Editor edits from the actions menu. Projects save the edits and their reset values. Replacing the markup through the Source editor starts a new appearance-edit history for that SVG.

## Edit canvas and artwork

Open **Canvas** in Detail, or select files in Grid or List and choose **Edit Canvas and Artwork…** from the context menu. Changes appear in the **After** preview as you type. Select **Apply Edits** to save them as one Undo action.

- **Canvas** changes the viewBox and, depending on the output option, the root width and height attributes. Choose an aspect ratio preset or enter a width or height directly. The canvas is resized around the selected canvas alignment in **Advanced Canvas**. If the new viewport clips the artwork, use **Fit Artwork to Canvas** or confirm the clipping when applying.
- **Artwork** measures the painted bounds in SVG user units. Enter width, height, or scale, or enter the horizontal and vertical distance from the canvas origin. Sizing starts at the artwork centre. Choose another point in the alignment grid to position the artwork and use that point as the resize anchor.
- **Maintain aspect ratio** starts on independently for canvas and artwork. Turning a lock on captures the current ratio. With several files selected, each file uses its own captured ratio. Turn the appropriate lock off to enter both dimensions independently. Unlocked artwork dimensions can distort its proportions.
- **Quick Actions** can centre the artwork, fit it inside the padded canvas, fill the padded canvas proportionally, or make the canvas square or tight around the artwork. Fill can clip artwork. **Scale Artwork by Percentage** scales each file relative to its current artwork size.
- **Advanced Canvas** retains padding, alignment offsets, custom viewBox origins and root dimension attributes. Choose **Responsive** to omit fixed width and height. Use **Canvas Presets** to save settings or set a project default.

The preview can show canvas and artwork bounds, centre lines, transparent padding, and position and alignment. Its guides and handles stay in the editor. The artwork measurements can include a conservative margin for strokes, rotations, clipping and masking. Distil explains when it cannot safely size artwork, such as some reference instances, filters, markers, text, animations, CSS transforms, viewport-relative geometry, or blocked resources. Manual canvas edits remain available with a review warning when Distil cannot verify containment.

### Restore an SVG

Choose **Reset to Original** in an editing toolbar or the file’s context menu to restore the exact imported bytes. Distil then re-optimises with the current options, even in Manual mode. The file retains its name, tags and preset.

**Reset Edits** can restore canvas attributes and padding, artwork scale, artwork placement, or colours independently. **Reset Colours** restores tracked fill and stroke edits from Edit Paths and Edit SVG Properties. Use **Reset All Edits** to restore changes made directly in Source. **Reset Optimisation Settings** clears the targeted files’ overrides so they inherit workspace settings. To reset all files, use **Reset Across Workspace** in Workspace Actions. Bulk resets and full restoration ask for confirmation.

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
