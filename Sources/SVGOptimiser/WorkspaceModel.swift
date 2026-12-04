import AppKit
import Foundation
import Observation
import OptimiserCore
import UniformTypeIdentifiers

@MainActor @Observable
final class WorkspaceModel {
    enum Filter: String, CaseIterable, Identifiable {
        case all = "All files", warnings = "Warnings", failed = "Failed", pending = "Pending", overrides = "Overrides"
        var id: Self { self }
    }

    enum SaveState: String { case saved = "Saved", pending = "Unsaved changes", saving = "Saving…", failed = "Save failed" }

    struct Message: Identifiable {
        let id = UUID()
        let title: String
        let detail: String
    }

    let preferences: Preferences
    let store: ProjectStore
    let undo = UndoManager()
    @ObservationIgnored lazy var presetManager = PresetManagerController(model: self)
    var workspace: Workspace
    var projects: [ProjectStore.Summary] = []
    var selection: Set<UUID> = []
    var focusID: UUID?
    var anchor: UUID?
    private(set) var revealAssetID: UUID?
    var query = ""
    var filter = Filter.all
    var layout: Layout
    var showingDetailEditor = false
    var previewVersion: SVGVersion = .optimised
    var previewOverrides: [UUID: SVGVersion] = [:]
    var saveState = SaveState.saved
    var message: Message?
    var status = ""
    var lastExport: URL?
    var processing: Set<UUID> = []
    var completed = 0
    var batchTotal = 0
    var importing = false
    var exporting = false
    var transitioning = false
    var searchRequested = 0
    var showExport = false
    var exportScope = ExportScope.selection
    var showingRename = false
    var showingProperties = false
    var showingCanvas = false
    var projectDraft: ProjectDraft?
    var maximisePreview = false

    private var quick: Workspace
    private var engines: [any SVGOptimising]
    private var revisions: [UUID: UUID] = [:]
    private var processingTask: Task<Void, Never>?
    private var saveTask: Task<Void, Never>?
    private var initialisation: Task<Void, Never>?
    private var initialised = false

    init(preferences: Preferences = Preferences(), store: ProjectStore? = nil,
         engines: [any SVGOptimising] = (0..<4).map { _ in SVGOEngine() }) {
        self.preferences = preferences
        self.store = store ?? ProjectStore(directory: ProjectStore.applicationDirectory().appending(path: "Projects"))
        let last = preferences.rememberQuickConfiguration ? preferences.lastQuickConfiguration : nil
        let snapshot = Workspace(preset: last ?? preferences.defaultPreset)
        workspace = snapshot
        quick = snapshot
        layout = preferences.defaultLayout
        self.engines = engines
        undo.levelsOfUndo = 20
        undo.groupsByEvent = false
    }

    var visible: [SVGAsset] { workspace.assets.filter { matchesSearch($0) && matchesFilter($0) } }

    private func matchesSearch(_ asset: SVGAsset) -> Bool {
        query.isEmpty || ([asset.name] + asset.tags).contains { $0.localizedCaseInsensitiveContains(query) }
    }

    private func matchesFilter(_ asset: SVGAsset) -> Bool {
        switch filter {
        case .all: true
        case .warnings: hasWarning(asset)
        case .failed: asset.error != nil
        case .pending: asset.needsOptimisation
        case .overrides: !asset.overrides.isEmpty
        }
    }

    var selected: [SVGAsset] { workspace.assets.filter { selection.contains($0.id) } }
    var focused: SVGAsset? {
        workspace.assets.first { $0.id == focusID && selection.contains($0.id) } ?? selected.first ?? visible.first
    }
    var stats: ByteStatistics { ByteStatistics(workspace.assets) }
    var selectedStats: ByteStatistics { ByteStatistics(selected) }
    var configurations: [Optimisation] {
        selection.isEmpty ? [workspace.configuration] : selected.map { $0.configuration(in: workspace) }
    }

    func hasWarning(_ asset: SVGAsset) -> Bool {
        !asset.inspection.references.isEmpty || asset.inspection.hasActiveContent ||
        (asset.optimised?.warnings?.isEmpty == false && !asset.needsOptimisation) ||
        (asset.savings.map { $0 < 0 } ?? false)
    }

    func initialise() async {
        guard !initialised else { return }
        if let initialisation { await initialisation.value; return }
        let task = Task { await restoreWorkspace() }
        initialisation = task
        await task.value
        initialised = true
        initialisation = nil
    }

    private func restoreWorkspace() async {
        do {
            if preferences.restoreSession, let previous = try await store.loadSession() {
                quick = previous
                workspace = previous
                layout = previous.layout.flatMap(Layout.init(rawValue:)) ?? preferences.defaultLayout
            }
            await reloadProjects()
            if preferences.reopenProject,
               let id = preferences.recent.first(where: { id in projects.contains { $0.id == id } }) {
                await openProject(id)
            } else { queuePending() }
        } catch { report("Workspace restoration failed", error) }
    }

    func choose(_ asset: SVGAsset, double: Bool = false, modifiers: NSEvent.ModifierFlags = NSEvent.modifierFlags) {
        if double {
            focus(asset.id)
            setLayout(.detail)
            return
        }
        let extending = modifiers.contains(.shift)
        selection = Selection.clicking(asset.id, ordered: extending ? visible.map(\.id) : [], current: selection,
                                       anchor: anchor, extending: extending, toggling: modifiers.contains(.command))
        if !extending { anchor = asset.id }
        focusID = asset.id
    }

    func focus(_ id: UUID) { selection = [id]; focusID = id; anchor = id }

    func step(_ offset: Int) {
        let collection = selection.count > 1 ? visible.filter { selection.contains($0.id) } : visible
        guard !collection.isEmpty else { return }
        let current = collection.firstIndex { $0.id == focused?.id } ?? 0
        let next = collection[min(max(current + offset, 0), collection.count - 1)].id
        if selection.count > 1 { focusID = next } else { focus(next) }
    }

    func setPreview(_ version: SVGVersion, selectedOnly: Bool) {
        if selectedOnly {
            for id in selection { previewOverrides[id] = version }
        } else {
            previewVersion = version
            previewOverrides.removeAll()
        }
    }

    func setLayout(_ value: Layout) {
        layout = value
        workspace.layout = value.rawValue
        if value != .detail { preferences.defaultLayout = value }
        scheduleSave()
    }

    func addFiles() {
        let panel = NSOpenPanel()
        panel.title = "Import SVG Files"
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.svg]
        if panel.runModal() == .OK { importFiles(panel.urls) }
    }

    func importFiles(_ urls: [URL], externally: Bool = false) {
        guard !urls.isEmpty, !transitioning else { return }
        Task {
            let packages = urls.filter { $0.pathExtension.lowercased() == ProjectStore.extensionName }
            let files = urls.filter { $0.pathExtension.lowercased() != ProjectStore.extensionName }
            if !packages.isEmpty { await importProjects(packages) }
            guard !files.isEmpty else { return }
            if externally && workspace.isProject { await openQuick() }
            guard !externally || !workspace.isProject else { return }
            guard !importing else {
                message = .init(title: "Import in progress", detail: "Wait for the current import to finish and try again.")
                return
            }
            importing = true
            let id = workspace.id
            let recursive = preferences.recursive
            let limit = preferences.limitMiB * 1024 * 1024
            let result = await Task.detached(priority: .userInitiated) {
                AssetImport.load(files, recursive: recursive, limit: limit)
            }.value
            importing = false
            guard workspace.id == id else {
                message = .init(title: "Workspace changed", detail: "The import was stopped. Choose the destination workspace and try again.")
                return
            }
            add(result.assets)
            if !result.issues.isEmpty {
                message = .init(title: "Some files could not be imported", detail: result.issues.prefix(12).joined(separator: "\n"))
            }
        }
    }

    func paste() {
        guard let source = NSPasteboard.general.string(forType: .string) else { return }
        let data = Data(source.utf8)
        guard data.count <= preferences.limitMiB * 1024 * 1024 else {
            report("Paste failed", SVGError.message("The SVG exceeds the processing limit."))
            return
        }
        let asset = AssetImport.make(name: "Pasted SVG.svg", data: data)
        if let error = asset.error {
            report("Clipboard does not contain valid SVG", SVGError.message(error))
        } else { add([asset]) }
    }

    private func add(_ incoming: [SVGAsset]) {
        var hashes = Set(workspace.assets.map(\.fingerprint))
        var names = Set(workspace.assets.map { FileNames.folded($0.name) })
        var accepted: [SVGAsset] = []
        for var asset in incoming {
            let unique = hashes.insert(asset.fingerprint).inserted
            guard unique || preferences.keepDuplicateImports else { continue }
            asset.name = FileNames.unique(asset.name, excluding: &names)
            accepted.append(asset)
        }
        let duplicates = incoming.count - accepted.count
        if !accepted.isEmpty {
            change("Import SVGs") { $0.assets.append(contentsOf: accepted) }
            selection = Set(accepted.map(\.id))
            focusID = accepted.first?.id
            if preferences.automatic {
                enqueue(Set(accepted.filter { $0.error == nil }.map(\.id)), debounce: false)
            }
        }
        status = "Imported \(accepted.count) · \(duplicates) duplicate\(duplicates == 1 ? "" : "s") skipped"
    }

    struct AssetSelection {
        let ids: Set<UUID>
        let focus: UUID?
        let anchor: UUID?
    }

    private var assetSelection: AssetSelection { .init(ids: selection, focus: focusID, anchor: anchor) }

    private func applyAssetSelection(_ state: AssetSelection) {
        let selected = workspace.assets.filter { state.ids.contains($0.id) }
        if selected.contains(where: { !matchesSearch($0) }) { query = "" }
        if selected.contains(where: { !matchesFilter($0) }) { filter = .all }
        selection = state.ids
        focusID = state.focus
        anchor = state.anchor
        revealAssetID = state.focus.flatMap { state.ids.contains($0) ? $0 : nil } ?? selected.first?.id
    }

    func change(_ title: String, optimiseOnRedo: Set<UUID> = [], selecting newSelection: AssetSelection? = nil,
                _ edit: (inout Workspace) throws -> Void) rethrows {
        let old = workspace
        var updated = workspace
        try edit(&updated)
        guard updated != old else { return }
        let selectionChange = newSelection.map { (restoring: assetSelection, inverse: $0) }
        recordUndo(old, title: title, optimiseOnInverse: optimiseOnRedo, selectionChange: selectionChange)
        workspace = updated
        workspace.modifiedAt = .now
        if let newSelection { applyAssetSelection(newSelection) }
        scheduleSave()
    }

    private func recordUndo(_ snapshot: Workspace, title: String, optimiseWhenRestored: Set<UUID> = [],
                            optimiseOnInverse: Set<UUID> = [],
                            selectionChange: (restoring: AssetSelection, inverse: AssetSelection)? = nil) {
        let group = !undo.isUndoing && !undo.isRedoing
        if group { undo.beginUndoGrouping() }
        undo.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated {
                target.restore(snapshot, title: title, optimiseWhenRestored: optimiseWhenRestored,
                               optimiseOnInverse: optimiseOnInverse, selectionChange: selectionChange)
            }
        }
        undo.setActionName(title)
        if group { undo.endUndoGrouping() }
    }

    private func restore(_ snapshot: Workspace, title: String, optimiseWhenRestored: Set<UUID>,
                         optimiseOnInverse: Set<UUID>,
                         selectionChange: (restoring: AssetSelection, inverse: AssetSelection)?) {
        recordUndo(workspace, title: title, optimiseWhenRestored: optimiseOnInverse,
                   optimiseOnInverse: optimiseWhenRestored,
                   selectionChange: selectionChange.map { (restoring: $0.inverse, inverse: $0.restoring) })
        cancelProcessing()
        workspace = snapshot
        if let selectionChange {
            applyAssetSelection(selectionChange.restoring)
        } else {
            selection.formIntersection(workspace.assets.map(\.id))
        }
        scheduleSave()
        if preferences.automatic {
            queuePending()
        } else if !optimiseWhenRestored.isEmpty {
            let pending = workspace.assets.filter { optimiseWhenRestored.contains($0.id) && $0.needsOptimisation }
            enqueue(Set(pending.map(\.id)), debounce: false)
        }
    }

    func duplicateAssets(_ ids: Set<UUID>) {
        guard !ids.isEmpty, !transitioning else { return }
        let originals = workspace.assets.filter { ids.contains($0.id) }
        guard !originals.isEmpty else { return }
        guard workspace.assets.count + originals.count <= ProjectStore.maximumAssets else {
            let limit = ProjectStore.maximumAssets.formatted()
            report("SVGs could not be duplicated", SVGError.message("This workspace would exceed its \(limit)-file limit."))
            return
        }

        var names = Set(workspace.assets.map { FileNames.folded($0.name) })
        let date = Date.now
        let copies = originals.map { $0.duplicated(named: FileNames.duplicate($0.name, excluding: &names), at: date) }
        let selection = AssetSelection(ids: Set(copies.map(\.id)), focus: copies.first?.id, anchor: copies.first?.id)
        change(copies.count == 1 ? "Duplicate SVG" : "Duplicate SVGs", selecting: selection) {
            $0.assets.append(contentsOf: copies)
        }
        let pending = copies.filter { $0.needsOptimisation && $0.error == nil }
        refreshProcessing(Set(pending.map(\.id)))
        status = copies.count == 1 ? "Duplicated 1 SVG" : "Duplicated \(copies.count) SVGs"
    }

    func removeSelection() {
        let ids = selection
        guard !ids.isEmpty, confirm("Remove \(ids.count) selected file\(ids.count == 1 ? "" : "s")?",
                                    "You can undo this change.", action: "Remove") else { return }
        change("Remove SVGs") { $0.assets.removeAll { ids.contains($0.id) } }
        invalidate(ids)
        selection.removeAll()
    }

    enum Reset: String, CaseIterable {
        case allEdits = "Reset All Edits"
        case canvas = "Reset Canvas"
        case artworkSize = "Reset Artwork Size"
        case artworkPosition = "Reset Artwork Position"
        case colours = "Reset Colours"
        case optimisation = "Reset Optimisation Settings"

        func applies(to asset: SVGAsset) -> Bool {
            switch self {
            case .allEdits: asset.hasManualEdits
            case .canvas:
                asset.canvasEdit != nil || asset.inspection.canvasAttributes != asset.originalInspection.canvasAttributes ||
                    asset.inspection.preserveAspectRatio != asset.originalInspection.preserveAspectRatio
            case .artworkSize: asset.artworkEdit?.hasSizeEdit == true
            case .artworkPosition: asset.artworkEdit?.hasPositionEdit == true
            case .colours: asset.elementEdits.hasColourEdits
            case .optimisation: !asset.overrides.isEmpty
            }
        }
    }

    func canReset(_ kind: Reset, in assets: [SVGAsset]) -> Bool {
        assets.contains { kind.applies(to: $0) }
    }

    func requestReset(_ kind: Reset, for assets: [SVGAsset], onApplied: (() -> Void)? = nil) {
        let targets = assets.filter { kind.applies(to: $0) }
        guard !targets.isEmpty else { return }
        let count = targets.count
        let title = kind == .allEdits ? "Reset to Original" : kind.rawValue
        let substantial = kind == .allEdits
        if count > 1 || substantial {
            let detail = kind == .allEdits
                ? "Restore the imported SVG markup and optimise it using the current settings. You can undo this change."
                : "Reset this property on the affected SVGs. You can undo this change."
            let suffix = count == 1 ? " for this SVG?" : " for \(count) SVGs?"
            guard confirm(title + suffix, detail, action: title) else { return }
        }
        let workspaceID = workspace.id
        Task {
            guard workspace.id == workspaceID else { return }
            do {
                try await reset(kind, in: targets)
                onApplied?()
            } catch is CancellationError {}
            catch { report(title + " could not be applied", error) }
        }
    }

    func reset(_ kind: Reset, in assets: [SVGAsset]) async throws {
        let workspaceID = workspace.id
        let targets = try await Task.detached(priority: .userInitiated) {
            try Dictionary(uniqueKeysWithValues: assets.filter { kind.applies(to: $0) }.map { asset in
                try Task.checkCancellation()
                return (asset.id, try Self.resetAsset(asset, kind: kind))
            })
        }.value
        guard !targets.isEmpty else { return }
        let before = Dictionary(uniqueKeysWithValues: assets.map { ($0.id, $0) })
        let matching = workspace.assets.filter { targets[$0.id] != nil }
        guard workspace.id == workspaceID, matching.count == targets.count,
              matching.allSatisfy({ current in
                  guard let previous = before[current.id] else { return false }
                  return current.working == previous.working && current.elementEdits == previous.elementEdits &&
                      current.canvasEdit == previous.canvasEdit && current.artworkEdit == previous.artworkEdit &&
                      current.sizing == previous.sizing && (kind != .optimisation || current.overrides == previous.overrides)
              }) else { throw SVGError.message("The selected SVGs changed before reset. Try again.") }
        try Task.checkCancellation()
        let ids = Set(targets.keys)
        change(kind.rawValue, optimiseOnRedo: kind == .allEdits ? ids : []) { snapshot in
            for index in snapshot.assets.indices {
                guard let result = targets[snapshot.assets[index].id] else { continue }
                snapshot.assets[index].edited = result.edited
                snapshot.assets[index].inspection = result.inspection
                snapshot.assets[index].elementEdits = result.elementEdits
                snapshot.assets[index].canvasEdit = result.canvasEdit
                snapshot.assets[index].artworkEdit = result.artworkEdit
                snapshot.assets[index].sizing = result.sizing
                if kind == .optimisation { snapshot.assets[index].overrides = .init() }
                markPending(&snapshot.assets[index])
            }
        }
        if kind == .allEdits { enqueue(ids, debounce: false) }
        else { refreshProcessing(ids) }
    }

    private nonisolated static func resetAsset(_ asset: SVGAsset, kind: Reset) throws -> SVGAsset {
        var result = asset
        var data = asset.working
        switch kind {
        case .allEdits:
            data = asset.original
            result.elementEdits = .init()
            result.canvasEdit = nil
            result.artworkEdit = nil
            result.sizing?.canvas.ratio = nil
            result.sizing?.artwork.ratio = nil
        case .canvas:
            data = try SVGCanvas.restoringViewport(asset.originalInspection, in: data)
            result.canvasEdit = nil
            result.sizing?.canvas.ratio = nil
        case .artworkSize, .artworkPosition:
            if let previous = asset.artworkEdit {
                var next = previous
                if kind == .artworkSize {
                    next.resetSize()
                    result.sizing?.artwork.ratio = nil
                } else { next.resetPosition() }
                data = try SVGArtwork.replacing(previous, with: next, in: data)
                result.artworkEdit = next.isIdentity ? nil : next
            }
        case .colours:
            let colours = try SVGElementEditing.applying(.resetColours, to: data, history: result.elementEdits)
            data = colours.data
            result.elementEdits = colours.history
        case .optimisation:
            result.overrides = .init()
        }
        if data != asset.working { result.inspection = try SVGDocument.inspect(data) }
        result.edited = data == asset.original ? nil : data
        if result.sizing == .init() { result.sizing = nil }
        return result
    }

    func markPending(_ asset: inout SVGAsset) {
        asset.modifiedAt = .now
        asset.error = nil
        asset.needsOptimisation = true
    }

    func editSettings(_ body: (inout Optimisation) -> Void,
                      override changeOverride: (inout Overrides, Optimisation) -> Void) {
        let ids = selection
        var affected = Set<UUID>()
        do {
            try change("Change Optimisation Settings") { snapshot in
                if ids.isEmpty {
                    body(&snapshot.configuration)
                    try snapshot.configuration.validate()
                    for index in snapshot.assets.indices {
                        let old = snapshot.assets[index].configuration(in: workspace)
                        let new = snapshot.assets[index].configuration(in: snapshot)
                        try new.validate()
                        if old != new {
                            affected.insert(snapshot.assets[index].id)
                            markPending(&snapshot.assets[index])
                        }
                    }
                } else {
                    for index in snapshot.assets.indices where ids.contains(snapshot.assets[index].id) {
                        let old = snapshot.assets[index].configuration(in: snapshot)
                        changeOverride(&snapshot.assets[index].overrides, old)
                        let new = snapshot.assets[index].configuration(in: snapshot)
                        try new.validate()
                        if old != new {
                            affected.insert(snapshot.assets[index].id)
                            markPending(&snapshot.assets[index])
                        }
                    }
                }
            }
            refreshProcessing(affected)
        } catch { report("Settings could not be applied", error) }
    }

    func applyPreset(_ preset: Preset, toAll: Bool = false, workspaceDefault: Bool = false) {
        let ids = toAll ? Set(workspace.assets.map(\.id)) : workspaceDefault ? [] : selection
        let changesDefaults = toAll || workspaceDefault || selection.isEmpty
        if !ids.isEmpty,
           workspace.assets.contains(where: { ids.contains($0.id) && !$0.overrides.isEmpty }),
           !confirm("Replace file overrides?", "Applying \(preset.name) will replace all settings on the affected files.", action: "Apply Preset") { return }
        if preset.id == Preset.builtIn[2].id,
           !confirm("Apply Maximum Compression?", "Review appearance, IDs and references after optimising.", action: "Apply Preset") { return }
        let before = workspace
        var affected = Set<UUID>()
        do {
            try change("Apply Preset") { snapshot in
                if changesDefaults {
                    snapshot.configuration = preset.configuration
                    snapshot.presetName = preset.name
                    snapshot.presetID = preset.id
                }
                for index in snapshot.assets.indices where ids.contains(snapshot.assets[index].id) || changesDefaults {
                    let old = snapshot.assets[index].configuration(in: before)
                    if ids.contains(snapshot.assets[index].id) {
                        snapshot.assets[index].overrides = changesDefaults ? Overrides()
                            : Overrides(replacingWith: preset.configuration, presetName: preset.name, presetID: preset.id)
                    }
                    let updated = snapshot.assets[index].configuration(in: snapshot)
                    try updated.validate()
                    if old != updated {
                        affected.insert(snapshot.assets[index].id)
                        markPending(&snapshot.assets[index])
                    }
                }
            }
            refreshProcessing(affected)
        } catch { report("Preset conflicts with file settings", error) }
    }

    func clearOverrides() {
        if selection.isEmpty { applyPreset(preferences.defaultPreset); return }
        let ids = selection
        change("Reset File Settings") { snapshot in
            for index in snapshot.assets.indices where ids.contains(snapshot.assets[index].id) {
                snapshot.assets[index].overrides = Overrides()
                markPending(&snapshot.assets[index])
            }
        }
        refreshProcessing(ids)
    }

    func setSource(_ data: Data, id: UUID) {
        do {
            let metadata = try SVGDocument.inspect(data)
            change("Edit SVG Source") { snapshot in
                guard let index = snapshot.assets.firstIndex(where: { $0.id == id }) else { return }
                if data != snapshot.assets[index].working {
                    snapshot.assets[index].elementEdits = .init()
                    if let transform = snapshot.assets[index].artworkEdit,
                       (try? SVGArtwork.replacing(transform, with: .init(), in: data)) == nil {
                        snapshot.assets[index].artworkEdit = nil
                        snapshot.assets[index].sizing?.artwork.ratio = nil
                    }
                }
                Self.discardCanvasHistoryIfReplaced(&snapshot.assets[index], by: data)
                snapshot.assets[index].edited = data == snapshot.assets[index].original ? nil : data
                snapshot.assets[index].inspection = metadata
                markPending(&snapshot.assets[index])
            }
            refreshProcessing([id])
        } catch { report("SVG source is invalid", error) }
    }

    func editElements(_ edit: SVGElementEditing.Edit, in asset: SVGAsset) async throws {
        let workspaceID = workspace.id
        let result = try await Task.detached(priority: .userInitiated) {
            try SVGElementEditing.applying(edit, to: asset.working, history: asset.elementEdits)
        }.value
        try Task.checkCancellation()
        guard workspace.id == workspaceID,
              let index = workspace.assets.firstIndex(where: { $0.id == asset.id }),
              workspace.assets[index].working == asset.working,
              workspace.assets[index].elementEdits == asset.elementEdits else {
            throw SVGError.message("The SVG changed. Select the elements again.")
        }
        guard result.data != asset.working || result.history != asset.elementEdits else { return }
        change("Edit SVG Appearance") { snapshot in
            snapshot.assets[index].edited = result.data == asset.original ? nil : result.data
            snapshot.assets[index].inspection = result.inspection
            snapshot.assets[index].elementEdits = result.history
            markPending(&snapshot.assets[index])
        }
        refreshProcessing([asset.id])
    }

    func prepareEdit(_ edit: SVGDocument.Edit, for assets: [SVGAsset]) async throws -> [UUID: Data] {
        try await Task.detached(priority: .userInitiated) {
            try Dictionary(uniqueKeysWithValues: assets.map { ($0.id, try SVGDocument.editing($0.working, with: edit)) })
        }.value
    }

    func applyEdits(_ data: [UUID: Data], originals: [SVGAsset], edit: SVGDocument.Edit? = nil) {
        guard originals.allSatisfy({ before in workspace.assets.contains { $0.id == before.id && $0.working == before.working } }) else {
            report("Files changed", SVGError.message("Refresh the edit preview before applying it."))
            return
        }
        do {
            try change("Edit SVG Properties") { snapshot in
                for index in snapshot.assets.indices {
                    guard let value = data[snapshot.assets[index].id], value != snapshot.assets[index].working else { continue }
                    switch edit {
                    case .replacePaint, .attribute(name: "fill", value: _), .attribute(name: "stroke", value: _):
                        let asset = snapshot.assets[index]
                        snapshot.assets[index].elementEdits = try SVGElementEditing.trackingPaint(
                            from: asset.working, to: value, history: asset.elementEdits)
                    default: break
                    }
                    Self.discardCanvasHistoryIfReplaced(&snapshot.assets[index], by: value)
                    snapshot.assets[index].edited = value == snapshot.assets[index].original ? nil : value
                    snapshot.assets[index].inspection = try SVGDocument.inspect(value)
                    markPending(&snapshot.assets[index])
                }
            }
            refreshProcessing(Set(data.keys))
        } catch { report("SVG properties could not be edited", error) }
    }

    private static func discardCanvasHistoryIfReplaced(_ asset: inout SVGAsset, by data: Data) {
        guard asset.canvasEdit != nil else { return }
        if (try? SVGCanvas.inspect(asset.working).attributes) != (try? SVGCanvas.inspect(data).attributes) {
            asset.canvasEdit = nil
        }
    }

    func applyCanvas(_ edits: [CanvasFileChange], workspaceID: UUID) throws {
        guard !edits.isEmpty else { return }
        let targets = Dictionary(uniqueKeysWithValues: edits.map { ($0.asset.id, $0) })
        let matching = workspace.assets.filter { targets[$0.id] != nil }
        guard workspace.id == workspaceID, matching.count == targets.count,
              matching.allSatisfy({ current in
                  targets[current.id].map {
                      current.working == $0.asset.working && current.canvasEdit == $0.asset.canvasEdit &&
                          current.artworkEdit == $0.asset.artworkEdit && current.sizing == $0.asset.sizing
                  } == true
              }) else { throw SVGError.message("The selected SVGs changed. Review the canvas preview again.") }
        var affected = Set<UUID>()
        change("Edit Canvas and Artwork") { snapshot in
            for index in snapshot.assets.indices {
                guard let edit = targets[snapshot.assets[index].id] else { continue }
                let previous = snapshot.assets[index]
                snapshot.assets[index].edited = edit.data == previous.original ? nil : edit.data
                snapshot.assets[index].inspection = edit.inspection
                snapshot.assets[index].canvasEdit = edit.state
                snapshot.assets[index].artworkEdit = edit.artworkEdit
                snapshot.assets[index].sizing = edit.sizing
                if previous.working != edit.data || previous.canvasEdit != edit.state || previous.artworkEdit != edit.artworkEdit {
                    affected.insert(previous.id)
                    markPending(&snapshot.assets[index])
                }
            }
        }
        refreshProcessing(affected)
    }

    func canvasOptimisationConflict(for asset: SVGAsset, attributes: SVGCanvas.Attributes? = nil) -> String? {
        guard attributes != nil || asset.canvasEdit != nil else { return nil }
        let plugins = asset.configuration(in: workspace).plugins
        if plugins["removeViewBox"] != nil {
            return "Turn off Remove ViewBox before optimising this canvas."
        }
        let fixed = attributes.map { $0.width != nil || $0.height != nil }
            ?? (asset.inspection.width != nil || asset.inspection.height != nil)
        if fixed && plugins["removeDimensions"] != nil {
            return "Turn off Remove Fixed Dimensions or choose Responsive in the Canvas Editor before optimising."
        }
        return nil
    }

    func rename(_ names: [UUID: String]) {
        var known = Set<String>()
        for asset in workspace.assets {
            let name = names[asset.id] ?? asset.name
            guard FileNames.valid(name), known.insert(FileNames.folded(name)).inserted else {
                report("Names conflict", SVGError.message("Enter valid, unique SVG filenames."))
                return
            }
        }
        change("Rename SVGs") { snapshot in
            for index in snapshot.assets.indices {
                if let name = names[snapshot.assets[index].id], name != snapshot.assets[index].name {
                    snapshot.assets[index].name = name
                    snapshot.assets[index].modifiedAt = .now
                }
            }
        }
    }

    func assignTags(_ tags: String) {
        let values = tags.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let ids = selection
        change("Edit Tags") { snapshot in
            for index in snapshot.assets.indices where ids.contains(snapshot.assets[index].id) {
                snapshot.assets[index].tags = Array(Set(values)).sorted()
                snapshot.assets[index].modifiedAt = .now
            }
        }
    }

    func report(_ title: String, _ error: Error) {
        message = Message(title: title, detail: error.localizedDescription)
    }

    func confirm(_ title: String, _ detail: String, action: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: action)
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    func cancelProcessing() {
        processingTask?.cancel()
        processingTask = nil
        revisions.removeAll()
        processing.removeAll()
        completed = 0
        batchTotal = 0
    }

    private func invalidate(_ ids: Set<UUID>) {
        for id in ids { revisions[id] = nil }
        processing.subtract(ids)
    }

    private func refreshProcessing(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        invalidate(ids)
        if preferences.automatic { enqueue(ids, debounce: true) }
    }

    func queuePending() {
        if preferences.automatic {
            enqueue(Set(workspace.assets.filter { $0.needsOptimisation && $0.error == nil }.map(\.id)), debounce: false)
        }
    }

    func optimise(_ assets: [SVGAsset]) { enqueue(Set(assets.map(\.id)), debounce: false) }

    private struct Job: Sendable {
        let id: UUID
        let revision: UUID
        let source: Data
        let configuration: Optimisation
        let canvas: SVGCanvas.Attributes?
        let artwork: SVGArtwork.Transform?
    }

    private struct Outcome: Sendable {
        let job: Job
        var value: OptimisedSVG?
        var error: String?
    }

    private func enqueue(_ ids: Set<UUID>, debounce: Bool) {
        let ids = ids.union(processing)
        guard !ids.isEmpty, !engines.isEmpty else { return }
        var conflicts: [UUID: String] = [:]
        let jobs = workspace.assets.compactMap { asset -> Job? in
            guard ids.contains(asset.id) else { return nil }
            if let message = canvasOptimisationConflict(for: asset) {
                conflicts[asset.id] = message
                return nil
            }
            let revision = UUID()
            revisions[asset.id] = revision
            let canvas = asset.canvasEdit.map { _ in
                SVGCanvas.Attributes(viewBox: asset.inspection.viewBox, width: asset.inspection.width, height: asset.inspection.height)
            }
            return Job(id: asset.id, revision: revision, source: asset.working,
                       configuration: asset.configuration(in: workspace), canvas: canvas, artwork: asset.artworkEdit)
        }
        if !conflicts.isEmpty {
            invalidate(Set(conflicts.keys))
            for index in workspace.assets.indices {
                guard let error = conflicts[workspace.assets[index].id] else { continue }
                workspace.assets[index].error = error
                workspace.assets[index].needsOptimisation = true
            }
            status = "Canvas settings conflict with optimisation"
            scheduleSave()
        }
        guard !jobs.isEmpty else { return }
        processingTask?.cancel()
        let workers = Array(engines.prefix(preferences.workers))
        processing = Set(jobs.map(\.id))
        completed = 0
        batchTotal = jobs.count
        let batchID = UUID()
        activeBatch = batchID
        processingTask = Task {
            if debounce { try? await Task.sleep(for: .milliseconds(220)) }
            guard !Task.isCancelled else { return }
            await withTaskGroup(of: Void.self) { group in
                for (slot, engine) in workers.enumerated() {
                    group.addTask {
                        for index in stride(from: slot, to: jobs.count, by: workers.count) {
                            guard !Task.isCancelled else { return }
                            let job = jobs[index]
                            let outcome: Outcome
                            do {
                                let transform = job.artwork ?? .init()
                                let source = try SVGArtwork.replacing(transform, with: .init(), in: job.source)
                                let value = try await engine.optimise(source, configuration: job.configuration, assetID: job.id)
                                var data = try SVGArtwork.replacing(.init(), with: transform, in: value.data)
                                if let canvas = job.canvas { data = try SVGCanvas.preserving(canvas, in: data) }
                                outcome = Outcome(job: job, value: .init(data: data, configuration: value.configuration,
                                                                        engineVersion: value.engineVersion, warnings: value.warnings))
                            } catch is CancellationError { return }
                            catch { outcome = Outcome(job: job, error: error.localizedDescription) }
                            guard !Task.isCancelled else { return }
                            await self.receive(outcome)
                        }
                    }
                }
            }
            guard !Task.isCancelled, activeBatch == batchID else { return }
            let finished = workspace.assets.filter { ids.contains($0.id) }
            let failed = finished.filter { $0.error != nil }.count
            let unchanged = finished.filter { $0.data(for: .optimised) == $0.working }.count
            if preferences.showBatchSummaries {
                status = "\(finished.count - failed) optimised · \(failed) failed · \(unchanged) unchanged"
            }
            scheduleSave()
        }
    }

    private var activeBatch: UUID?

    private func receive(_ outcome: Outcome) {
        let id = outcome.job.id
        guard revisions[id] == outcome.job.revision,
              let index = workspace.assets.firstIndex(where: { $0.id == id }) else { return }
        revisions[id] = nil
        processing.remove(id)
        completed += 1
        if let value = outcome.value {
            workspace.assets[index].optimised = value
            workspace.assets[index].needsOptimisation = false
            workspace.assets[index].error = nil
        } else {
            workspace.assets[index].needsOptimisation = true
            workspace.assets[index].error = outcome.error
        }
        workspace.assets[index].modifiedAt = .now
        workspace.modifiedAt = .now
        scheduleSave(coalescingBatchResults: true)
    }

    func scheduleSave(coalescingBatchResults: Bool = false) {
        let isProject = workspace.isProject
        if isProject { saveState = .pending }
        if coalescingBatchResults, let saveTask, !saveTask.isCancelled { return }
        saveTask?.cancel()
        saveTask = nil
        if isProject {
            guard preferences.autosaveProjects else { return }
        } else {
            if preferences.rememberQuickConfiguration {
                let settings = Preset(id: workspace.presetID ?? UUID(), name: workspace.presetName, configuration: workspace.configuration)
                let previous = preferences.lastQuickConfiguration
                if settings.name != previous?.name || settings.configuration != previous?.configuration {
                    preferences.lastQuickConfiguration = settings
                }
            }
            guard preferences.restoreSession else { return }
        }
        let id = workspace.id
        saveTask = Task {
            do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
            guard workspace.id == id else { return }
            saveTask = nil
            await persist(workspace, quiet: true)
        }
    }

    @discardableResult
    private func persist(_ snapshot: Workspace, quiet: Bool) async -> Bool {
        guard !Task.isCancelled else { return false }
        if snapshot.isProject { saveState = .saving }
        do {
            if snapshot.isProject { try await store.save(snapshot) }
            else if preferences.restoreSession { try await store.saveSession(snapshot) }
            if workspace == snapshot, snapshot.isProject { saveState = .saved }
            return true
        } catch {
            if workspace.id == snapshot.id && snapshot.isProject { saveState = .failed }
            if !quiet { report("Save failed", error) }
            else { status = error.localizedDescription }
            return false
        }
    }
}

extension WorkspaceModel {
    struct ProjectDraft: Identifiable {
        let id = UUID()
        var existing: UUID?
        var name: String
        var notes = ""
        var icon = "folder"
        var colour: String?
        var assets: [SVGAsset]
        var inheritWorkspace = false
    }

    func reloadProjects() async {
        do { projects = try await store.list() }
        catch { report("Projects could not be listed", error) }
    }

    private func beforeSwitch() async -> Bool {
        cancelProcessing()
        saveTask?.cancel()
        if workspace.isProject {
            if !preferences.autosaveProjects && saveState != .saved &&
                !confirm("Save project before leaving?", "The project has changes waiting to be saved.", action: "Save and Continue") {
                queuePending()
                return false
            }
            if !(await persist(workspace, quiet: true)) {
                let leaving = confirm("Leave project with unsaved changes?", "The latest changes could not be saved.", action: "Leave Project")
                if !leaving { queuePending() }
                return leaving
            }
        } else {
            quick = workspace
            _ = await persist(quick, quiet: true)
        }
        return true
    }

    private func activate(_ snapshot: Workspace) {
        workspace = snapshot
        previewOverrides.removeAll()
        cancelProcessing()
        undo.removeAllActions()
        selection = []
        focusID = nil
        anchor = nil
        revealAssetID = nil
        query = ""
        filter = .all
        layout = snapshot.layout.flatMap(Layout.init(rawValue:)) ?? preferences.defaultLayout
        saveState = .saved
        if snapshot.isProject {
            preferences.recent = Array(([snapshot.id] + preferences.recent.filter { $0 != snapshot.id }).prefix(10))
        }
        queuePending()
    }

    func openQuick() async {
        guard workspace.isProject, !transitioning else { return }
        transitioning = true
        defer { transitioning = false }
        if await beforeSwitch() { activate(quick) }
    }

    func openProject(_ id: UUID) async {
        guard workspace.id != id, !transitioning else { return }
        transitioning = true
        defer { transitioning = false }
        do {
            let snapshot = try await store.load(id)
            if await beforeSwitch() { activate(snapshot) }
        } catch { report("Project could not be opened", error) }
    }

    func clearQuick() {
        Task {
            guard !transitioning else { return }
            if workspace.isProject { await openQuick() }
            guard !workspace.isProject else { return }
            if workspace.assets.contains(where: \.hasUnexportedChanges),
               !confirm("Clear Quick Workspace?", "Unexported SVGs and edits will be discarded.", action: "Clear Workspace") { return }
            saveTask?.cancel()
            let snapshot = Workspace(preset: preferences.defaultPreset)
            quick = snapshot
            activate(snapshot)
            do {
                try await store.clearSession()
            } catch { report("Quick session could not be cleared", error) }
        }
    }

    func clearStoredSession() {
        saveTask?.cancel()
        Task {
            do { try await store.clearSession() }
            catch { report("Quick session could not be cleared", error) }
        }
    }

    func save() {
        if workspace.isProject {
            saveTask?.cancel()
            Task { if await persist(workspace, quiet: false) { await reloadProjects() } }
        } else { startProject(from: workspace.assets, inherit: true) }
    }

    func startProject(from assets: [SVGAsset] = [], inherit: Bool = false) {
        projectDraft = ProjectDraft(name: "", assets: assets, inheritWorkspace: inherit)
    }

    func editProject(_ id: UUID) {
        Task {
            do {
                let snapshot = id == workspace.id ? workspace : try await store.load(id)
                projectDraft = ProjectDraft(existing: id, name: snapshot.name, notes: snapshot.notes, icon: snapshot.icon,
                                            colour: snapshot.colour, assets: [])
            } catch { report("Project could not be edited", error) }
        }
    }

    func finishProject(_ draft: ProjectDraft) async {
        guard !transitioning else { return }
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        transitioning = true
        defer { transitioning = false }
        do {
            if let id = draft.existing {
                if id == workspace.id {
                    change("Edit Project") { snapshot in
                        snapshot.name = name
                        snapshot.notes = draft.notes
                        snapshot.icon = draft.icon
                        snapshot.colour = draft.colour
                    }
                    saveTask?.cancel()
                    _ = await persist(workspace, quiet: false)
                } else {
                    var snapshot = try await store.load(id)
                    snapshot.name = name
                    snapshot.notes = draft.notes
                    snapshot.icon = draft.icon
                    snapshot.colour = draft.colour
                    snapshot.modifiedAt = .now
                    try await store.save(snapshot)
                }
            } else {
                guard await beforeSwitch() else { return }
                let preset = draft.inheritWorkspace
                    ? Preset(id: workspace.presetID ?? UUID(), name: workspace.presetName, configuration: workspace.configuration) : preferences.projectPreset
                var snapshot = Workspace(name: name, isProject: true, preset: preset)
                snapshot.notes = draft.notes
                snapshot.icon = draft.icon
                snapshot.colour = draft.colour
                snapshot.assets = draft.assets
                try await store.save(snapshot)
                activate(snapshot)
            }
            await reloadProjects()
        } catch { report("Project could not be saved", error) }
    }

    func duplicateProject(_ id: UUID) {
        Task {
            do {
                let snapshot = id == workspace.id ? workspace : try await store.load(id)
                let new = try await store.duplicate(snapshot, name: snapshot.name + " Copy")
                await reloadProjects()
                await openProject(new.id)
            } catch { report("Project could not be duplicated", error) }
        }
    }

    func deleteProject(_ id: UUID) {
        guard confirm("Move project to the Trash?", "The managed project package will move to the Trash.", action: "Move to Trash") else { return }
        Task {
            if workspace.id == id { await openQuick() }
            guard workspace.id != id else { return }
            do {
                try await store.trash(id)
                preferences.recent.removeAll { $0 == id }
                await reloadProjects()
            } catch { report("Project could not be deleted", error) }
        }
    }

    func selectProjectPackages() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: ProjectStore.extensionName) ?? .package]
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK { Task { await importProjects(panel.urls) } }
    }

    private func importProjects(_ urls: [URL]) async {
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let imported = try await store.importPackage(url)
                await reloadProjects()
                await openProject(imported.id)
            } catch { report("Project could not be imported", error) }
        }
    }

    func exportProject(_ id: UUID) {
        Task {
            do {
                let snapshot = id == workspace.id ? workspace : try await store.load(id)
                let panel = NSSavePanel()
                panel.allowedContentTypes = [UTType(filenameExtension: ProjectStore.extensionName) ?? .package]
                panel.nameFieldStringValue = snapshot.name + ".svgproject"
                guard panel.runModal() == .OK, let url = panel.url else { return }
                try await store.exportPackage(snapshot, to: url)
                lastExport = url
                status = "Exported project package"
            } catch { report("Project could not be exported", error) }
        }
    }

    func exportAllProjects() {
        let panel = NSOpenPanel()
        panel.title = "Choose a Folder for Project Backups"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        Task {
            let scoped = folder.startAccessingSecurityScopedResource()
            defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
            var failures: [String] = []
            var exported = 0
            for project in projects {
                do {
                    let snapshot = project.id == workspace.id ? workspace : try await store.load(project.id)
                    let base = FileNames.validComponent("\(snapshot.name) - 00000000.svgproject") ? snapshot.name : "Project"
                    let name = "\(base) - \(project.id.uuidString.prefix(8)).svgproject"
                    try await store.exportPackage(snapshot, to: folder.appending(path: name))
                    exported += 1
                } catch {
                    failures.append(project.name + " · " + error.localizedDescription)
                }
            }
            lastExport = folder
            status = "Exported \(exported) project packages"
            if !failures.isEmpty {
                message = .init(title: "Some projects could not be exported", detail: failures.prefix(12).joined(separator: "\n"))
            }
        }
    }

    func transfer(_ assets: [SVGAsset], to destination: UUID?, moving: Bool) {
        guard !assets.isEmpty, destination != workspace.id, !transitioning else { return }
        Task {
            transitioning = true
            defer { transitioning = false }
            let source = workspace
            do {
                var target = if let destination { try await store.load(destination) } else { quick }
                var used = Set(target.assets.map { FileNames.folded($0.name) })
                for var asset in assets {
                    let effective = asset.configuration(in: source)
                    if effective.plugins["prefixIds"] != nil {
                        // A duplicated UUID changes generated prefixes. Freeze the original prefix.
                        var frozen = effective
                        if frozen.plugins["prefixIds"]?["prefix"] == nil {
                            frozen.plugins["prefixIds"]?["prefix"] = .string("svg-" + asset.id.uuidString.lowercased())
                        }
                        asset.overrides = Overrides(replacingWith: frozen, presetName: asset.overrides.presetName ?? source.presetName,
                                                         presetID: asset.overrides.presetID ?? source.presetID)
                    } else {
                        asset.overrides = Overrides(replacingWith: effective, presetName: asset.overrides.presetName ?? source.presetName,
                                                         presetID: asset.overrides.presetID ?? source.presetID)
                    }
                    asset.id = UUID()
                    asset.name = FileNames.unique(asset.name, excluding: &used)
                    target.assets.append(asset)
                }
                target.modifiedAt = .now
                if target.isProject { try await store.save(target) }
                else {
                    if preferences.restoreSession { try await store.saveSession(target) }
                    quick = target
                }
                if moving {
                    let ids = Set(assets.map(\.id))
                    change("Move SVGs") { $0.assets.removeAll { ids.contains($0.id) } }
                    invalidate(ids)
                    selection.subtract(ids)
                    saveTask?.cancel()
                    _ = await persist(workspace, quiet: false)
                }
                await reloadProjects()
                status = "\(moving ? "Moved" : "Copied") \(assets.count) SVGs to \(target.name)"
            } catch { report("Assets could not be transferred", error) }
        }
    }

    func shouldQuit() async -> Bool {
        guard presetManager.resolveDraft() else { return false }
        let active = workspace
        let temp = active.isProject ? quick : active
        guard preferences.restoreSession ||
              !temp.assets.contains(where: \.hasUnexportedChanges) ||
              confirm("Quit with unexported SVGs?", "Quick Workspace changes will be discarded when the app quits.", action: "Quit")
        else { return false }
        if active.isProject && !preferences.autosaveProjects && saveState != .saved &&
            !confirm("Save project before quitting?", "The project has changes waiting to be saved.", action: "Save and Quit") {
            return false
        }
        cancelProcessing()
        saveTask?.cancel()
        if active.isProject, !(await persist(active, quiet: true)) {
            guard confirm("Quit with unsaved project changes?", "The latest project changes could not be saved.", action: "Quit") else {
                queuePending()
                return false
            }
        }
        if preferences.restoreSession, !(await persist(temp, quiet: true)) {
            return confirm("Quit without restoring the Quick Workspace?", "The temporary session could not be saved.", action: "Quit")
        }
        return true
    }
}
