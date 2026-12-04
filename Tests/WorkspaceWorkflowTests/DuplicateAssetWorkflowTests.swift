import AppKit
import Foundation
import OptimiserCore
import SwiftUI
@testable import SVGOptimiser
import Testing

@Suite(.serialized)
@MainActor
struct DuplicateAssetWorkflowTests {
    private let source = Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="60" height="50" viewBox="-5 -5 60 50"><rect id="mark" x="5" y="8" width="30" height="15" fill="blue"/></svg>"#.utf8)

    @Test func copiesEverySVGVersionAndKeepsEditsAndResetIndependent() async throws {
        let preferences = Preferences(storage: nil)
        preferences.automatic = false
        preferences.restoreSession = false
        let model = WorkspaceModel(preferences: preferences)
        let date = Date(timeIntervalSinceReferenceDate: 10)
        var original = SVGAsset(name: "Icon.svg", data: source, sourcePath: "/tmp/Icon.svg",
                                relativeDirectory: ["Brand"], importedAt: date)
        original.tags = ["Primary"]
        original.lastExported = .now
        original.overrides.precision = 6
        original.overrides.presetName = "Brand"
        original.overrides.plugins["prefixIds"] = .enabled([:])
        model.workspace.assets = [original]
        try await model.editElements(.set(["0": [.fill: "#FF4400"]]), in: original)
        let painted = model.workspace.assets[0]
        let review = try CanvasSizingPlan.prepare(painted, current: SVGCanvas.inspect(painted.working),
                                                  original: SVGCanvas.inspect(painted.original),
                                                  artwork: .init(box: .init(x: 5, y: 8, width: 30, height: 15)),
                                                  request: nil, operations: [
                                                    .canvasDimension(.width, 90, .centre), .artworkLock(false),
                                                    .artworkDimension(.height, 20), .horizontalPosition(15)
                                                  ], responsive: false)
        try model.applyCanvas([try #require(review.change)], workspaceID: model.workspace.id)
        model.optimise(model.workspace.assets)
        try await wait { model.processing.isEmpty }
        let edited = model.workspace.assets[0]
        let optimised = try #require(edited.data(for: .optimised))
        model.duplicateAssets([edited.id])

        let duplicate = try #require(model.focused)
        #expect(duplicate.name == "Icon-copy.svg")
        #expect(duplicate.id != edited.id)
        #expect(duplicate.importedAt > date)
        #expect(duplicate.modifiedAt == duplicate.importedAt)
        #expect(duplicate.original == source && duplicate.fingerprint == edited.fingerprint)
        #expect(duplicate.originalName == edited.originalName)
        #expect(duplicate.working == edited.working)
        #expect(duplicate.data(for: .optimised) == optimised)
        #expect(duplicate.optimised == edited.optimised)
        #expect(duplicate.elementEdits == edited.elementEdits)
        #expect(duplicate.canvasEdit == edited.canvasEdit)
        #expect(duplicate.artworkEdit == edited.artworkEdit)
        #expect(duplicate.sizing == edited.sizing)
        #expect(duplicate.inspection == edited.inspection)
        #expect(duplicate.overrides == edited.overrides)
        #expect(duplicate.configuration(in: model.workspace) == edited.configuration(in: model.workspace))
        #expect(duplicate.tags == edited.tags && duplicate.relativeDirectory == edited.relativeDirectory)
        #expect(duplicate.sourcePath == nil && duplicate.lastExported == nil)
        #expect(model.selection == [duplicate.id] && model.revealAssetID == duplicate.id)
        #expect(model.processing.isEmpty)
        #expect(model.workspace.assets[0] == edited)

        model.rename([duplicate.id: "Variant.svg"])
        try await model.editElements(.set(["0": [.fill: "#33DD00"]]), in: model.workspace.assets[1])
        #expect(try SVGDocument.text(model.workspace.assets[1].working).contains("#33DD00"))
        #expect(model.workspace.assets[0] == edited)
        try await model.reset(.allEdits, in: [model.workspace.assets[1]])
        try await wait { model.processing.isEmpty }
        let reset = model.workspace.assets[1]
        #expect(reset.working == source && reset.edited == nil && !reset.hasManualEdits)
        #expect(reset.canvasEdit == nil && reset.artworkEdit == nil && reset.elementEdits.isEmpty)
        #expect(reset.name == "Variant.svg" && reset.overrides == edited.overrides)
        #expect(reset.data(for: .optimised) != nil)
        #expect(model.workspace.assets[0] == edited)
    }

    @Test func bulkDuplicationReservesNamesAndRestoresSelectionInOneUndo() throws {
        let preferences = Preferences(storage: nil)
        preferences.restoreSession = false
        let model = WorkspaceModel(preferences: preferences, engines: [])
        let originals = ["icon.svg", "ICON-copy.svg", "icon-copy-2.svg", "other.svg"].map {
            SVGAsset(name: $0, data: source)
        }
        model.workspace.assets = originals
        model.focus(originals[0].id)
        model.selection.insert(originals[3].id)
        let previousSelection = model.selection
        model.duplicateAssets(previousSelection)
        let copies = Array(model.workspace.assets.suffix(2))
        #expect(copies.map(\.name) == ["icon-copy-3.svg", "other-copy.svg"])
        #expect(model.selection == Set(copies.map(\.id)))
        #expect(model.revealAssetID == copies[0].id)
        #expect(model.undo.undoActionName == "Duplicate SVGs")
        // An unrelated selection between duplication and Undo should not affect Redo.
        model.focus(originals[1].id)
        model.undo.undo()
        #expect(model.workspace.assets == originals && model.selection == previousSelection)
        model.undo.redo()
        #expect(model.workspace.assets == originals + copies)
        #expect(model.selection == Set(copies.map(\.id)))
        model.duplicateAssets([copies[0].id])
        #expect(model.focused?.name == "icon-copy-4.svg")
    }

    @Test func duplicationClearsOnlySearchTermsThatHideTheCopies() throws {
        let preferences = Preferences(storage: nil)
        preferences.restoreSession = false
        let model = WorkspaceModel(preferences: preferences, engines: [])
        let original = SVGAsset(name: "icon.svg", data: source)
        model.workspace.assets = [original]
        model.query = "icon.svg"
        model.filter = .pending
        model.duplicateAssets([original.id])
        let first = try #require(model.focused)
        #expect(model.visible.contains(first))
        #expect(model.query.isEmpty && model.filter == .pending)
        model.query = "icon"
        model.duplicateAssets([original.id])
        #expect(model.query == "icon" && model.filter == .pending)
    }

    @Test func savedProjectsAndQuickWorkspaceReuseBlobsAfterDuplication() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let external = folder.appending(path: "Icon.svg")
        try source.write(to: external)
        let store = ProjectStore(directory: folder.appending(path: "Projects"))
        let preferences = Preferences(storage: nil)
        preferences.automatic = false
        preferences.reopenProject = false
        preferences.restoreSession = true
        let model = WorkspaceModel(preferences: preferences, store: store, engines: [])
        let original = SVGAsset(name: "Icon.svg", data: source, sourcePath: external.path)
        model.workspace.assets = [original]
        model.duplicateAssets([original.id])
        let quickCopies = model.workspace.assets
        model.startProject(from: [original])
        var draft = try #require(model.projectDraft)
        draft.name = "Brand"
        await model.finishProject(draft)
        try #require(model.workspace.isProject)
        let project = model.workspace.id
        model.duplicateAssets([original.id])
        let projectCopies = model.workspace.assets
        try await wait { model.saveState == .saved }

        let reloaded = WorkspaceModel(preferences: preferences, store: store, engines: [])
        await reloaded.initialise()
        #expect(reloaded.workspace.assets == quickCopies)
        await reloaded.openProject(project)
        #expect(reloaded.workspace.assets == projectCopies)
        let blobs = store.url(for: project).appending(path: "Assets")
        #expect(try FileManager.default.contentsOfDirectory(atPath: blobs.path).count == 1)

        reloaded.change("Remove Source Asset") { $0.assets.removeAll { $0.id == original.id } }
        try await wait { reloaded.saveState == .saved }
        let saved = try await store.load(project)
        #expect(saved.assets == Array(projectCopies.suffix(1)))
        #expect(try FileManager.default.contentsOfDirectory(atPath: blobs.path).count == 1)
        #expect(try Data(contentsOf: external) == source)
    }

    @Test func nativeListSelectsAndRevealsTheDuplicateInSortedOrder() async throws {
        let preferences = Preferences(storage: nil)
        preferences.restoreSession = false
        let model = WorkspaceModel(preferences: preferences, engines: [])
        let original = SVGAsset(name: "ZZZ.svg", data: source)
        model.workspace.assets = [original] + (1...80).map { SVGAsset(name: "Asset \($0).svg", data: source) }
        let hosting = NSHostingView(rootView: AssetTable(model: model))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 850, height: 320),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = hosting
        defer { window.contentView = nil }
        hosting.layoutSubtreeIfNeeded()
        try await wait("List did not lay out the initial rows.") {
            hosting.layoutSubtreeIfNeeded()
            return table(in: hosting)?.numberOfRows == 81
        }
        let list = try #require(table(in: hosting))
        #expect(!list.visibleRect.intersects(list.rect(ofRow: 80)))
        model.duplicateAssets([original.id])
        let name = "ZZZ-copy.svg"
        let names = model.workspace.assets.map(\.name).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let selectedRow = try #require(names.firstIndex(of: name))
        #expect(selectedRow >= 80)
        try await wait("List did not select and reveal the duplicate.") {
            hosting.layoutSubtreeIfNeeded()
            guard let current = table(in: hosting), current.numberOfRows == 82 else { return false }
            return current.selectedRowIndexes == [selectedRow] &&
                current.visibleRect.intersects(current.rect(ofRow: selectedRow))
        }
        #expect(model.focused?.name == "ZZZ-copy.svg")
    }

    @Test func nativeGridScrollsToTheCopyAtTheEndOfTheWorkspace() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let preferences = Preferences(storage: nil)
        preferences.restoreSession = false
        preferences.reopenProject = false
        preferences.sidebar = false
        preferences.inspector = false
        let model = WorkspaceModel(preferences: preferences, store: ProjectStore(directory: root), engines: [])
        let original = SVGAsset(name: "Icon.svg", data: source)
        model.workspace.assets = [original] + (1...70).map { original.duplicated(named: "Asset \($0).svg") }
        model.setLayout(.grid)
        let hosting = NSHostingView(rootView: WorkspaceView(model: model))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 880, height: 560),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = hosting
        defer { window.contentView = nil }
        hosting.layoutSubtreeIfNeeded()
        try await wait("Grid did not lay out its scroll view.") {
            hosting.layoutSubtreeIfNeeded()
            return gridScroll(in: hosting) != nil
        }
        let scroll = try #require(gridScroll(in: hosting))
        let initial = scroll.documentVisibleRect.midY
        model.duplicateAssets([original.id])
        try await wait("Grid did not scroll to the duplicate.") {
            hosting.layoutSubtreeIfNeeded()
            guard let current = gridScroll(in: hosting) else { return false }
            return abs(current.documentVisibleRect.midY - initial) > 500
        }
        #expect(model.focused?.name == "Icon-copy.svg")
    }

    @Test func selectionRemainsSynchronousAfterDuplicationInALargeWorkspace() throws {
        let preferences = Preferences(storage: nil)
        preferences.restoreSession = false
        let model = WorkspaceModel(preferences: preferences, engines: [])
        let seed = SVGAsset(name: "Artwork.svg", data: source)
        let originals = (1...10_000).map { seed.duplicated(named: "Asset \($0).svg") }
        model.workspace.assets = originals
        let clock = ContinuousClock()
        let start = clock.now
        model.duplicateAssets([originals[0].id])
        #expect(model.focused?.name == "Asset 1-copy.svg")
        for asset in originals.prefix(100) {
            model.choose(asset, modifiers: [])
            #expect(model.selection == [asset.id])
        }
        #expect(start.duration(to: clock.now) < .seconds(2))
    }

    private func gridScroll(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView, scroll.documentVisibleRect.width > 500,
           let document = scroll.documentView, document.bounds.height > 1_000 { return scroll }
        return view.subviews.lazy.compactMap { self.gridScroll(in: $0) }.first
    }

    private func table(in view: NSView) -> NSTableView? {
        (view as? NSTableView) ?? view.subviews.lazy.compactMap { self.table(in: $0) }.first
    }

    private func wait(_ message: String = "Timed out waiting for the duplicate workflow.",
                      _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(6)
        while !condition() {
            guard ContinuousClock.now < deadline else { throw SVGError.message(message) }
            try await Task.sleep(for: .milliseconds(15))
        }
    }
}
