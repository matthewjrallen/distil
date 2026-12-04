# Development

## Structure

`OptimiserCore` owns typed settings and overrides, SVGO, SVG parsing and property edits, project storage, imports, exports and selection. `SVGOptimiser` owns the SwiftUI and AppKit interface, task and workspace coordination, previews, preferences and Sparkle. Both build through the checked-in Xcode project and Swift Package Manager. After adding or renaming an app or test source file, run `Scripts/generate-xcode-project.py` and include the resulting project diff.

Imports keep the raw bytes, including UTF-8 or UTF-16 originals. Engine and editing operations work on UTF-8 strings and produce UTF-8 output. The optimised version references the configuration and SVGO version that produced it. Workspace settings and file overrides are value snapshots, independent from the global preset library.

## Verify the SVGO engine

Run `Scripts/verify-engine.sh` with Node.js 20 or later and the macOS developer tools. The script runs `npm ci`, reconstructs the pinned engine in memory, checks it against the committed bytes and compares the official Node package with both the bundled browser entry and JavaScriptCore on shared fixtures.

To upgrade SVGO, update the exact version in `Engine/package.json`, refresh the lockfile with `npm install --ignore-scripts`, and review upstream migrations and the plugin names, order and parameters. Update `SVGOEngine.version`, regenerate with `npm run build` from `Engine`, update third-party notices as needed, and run engine and app tests. Ensure that previously stored results still reopen byte-for-byte. Run rendering comparisons for Safe and Balanced before releasing.

## Processing and previews

Each bounded worker owns a JavaScriptCore context. The bundle is evaluated once per worker. SVG and typed JSON are passed as arguments. The importer checks input size, skips symbolic links and detects duplicate bytes. The engine receives a configuration snapshot for each job. Cancellation and revision checks prevent superseded results from updating the workspace. A JavaScriptCore call already underway can finish before cancellation takes effect. Results produced after the 20-second per-file budget are rejected. A hard deadline would require process isolation with a killable worker, adding an executable to sign and distribute.

The interface is native. Detailed rasterisation uses WebKit's SVG image mode with JavaScript disabled, an ephemeral data store, restricted navigation and a Content Security Policy. The rendering copy uses a data image and has no file base URL. Simple thumbnails use AppKit and a disposable, bounded memory cache. The app reports recognised external references and active content. Preview restrictions can affect the display of dependent or interactive SVGs. The exported SVG uses the chosen data version.

XML edits use Foundation XML with external entity loading disabled. Documents with custom DTD entities or internal subsets are rejected. Exact-paint edits affect explicitly matching fill or stroke attributes and preserve embedded style rules and gradients. Built-in Safe and Balanced settings preserve IDs, namespaces, viewBox, titles and descriptions. Rendering and accessibility still require representative review for a release.

## Canvas and artwork editing

Canvas changes write the root viewport attributes. Artwork changes compose a matrix on each outermost drawing branch, preserving drawing order and keeping definitions, CSS hierarchy, and path data in place. Scale offsets and explicit placement are tracked independently. WebKit measures the unscaled artwork, and the proposed bounds are calculated from that measurement. When a reliable measurement or transform is unavailable, the editor shows the reason.

The optimisation job removes Distil’s artwork matrix before running SVGO, then reapplies it at full precision to the optimised drawing branches. The existing canvas attribute checks still apply, and edited canvas attributes are restored to the output where compatible. The project manifest stores the artwork transform, axis locks, captured ratios and alignment using optional keys for schema-1 compatibility. Undo and Redo continue to use in-memory workspace snapshots.

## Distribution boundaries

Developer ID builds use the Hardened Runtime and bundled Sparkle helpers. App Sandbox is disabled in this configuration. A sandboxed edition would need persistent security-scoped bookmarks for the optional exports back to source folders and a separate evaluation of Sparkle’s sandboxed installer services. The app requests file access through native panels and uses local files and app-specific Application Support storage. The preview renderer and optimiser do not use external services.

## Storage and recovery

Schema 1 is a JSON manifest and a directory of SHA-256-addressed files. Saves write new blobs before atomically replacing the manifest. Existing hashes are shared across original, edited and optimised representations. A crash before commit leaves the previous manifest valid. A crash can leave an unreferenced blob, which can be removed by exporting a fresh package. Reopening validates file kinds, hashes and format version.

Back up a project's package before moving it or testing a newer build. If opening fails, keep the original package, restore a known-good copy or open a copy with a compatible version. When adding the first schema migration, stage a new package, validate it fully, back up the old package and atomically commit. Keep a checked-in fixture for each previous schema. The schema-1 reader rejects future formats gracefully.

## Testing

Run the Xcode scheme tests from the project navigator or use `swift test` with full Xcode selected. On a Command Line Tools installation whose default SDK requires Xcode-only SwiftUI macros, select an installed macOS 26 SDK. Some Command Line Tools configurations require passing the Testing macro library explicitly.

```sh
swift test --sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk \
  -Xswiftc -load-plugin-library \
  -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib
```

See [Verification](Verification.md) for coverage and outstanding manual checks.
