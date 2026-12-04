import AppKit
import OptimiserCore
import SwiftUI
import Testing
import WebKit
@testable import SVGOptimiser

@MainActor
struct CanvasWorkflowTests {
    private func fixture() throws -> Data {
        try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "Fixtures/canvas-editor.svg"))
    }

    @Test func webKitMeasuresTransformedStrokedArtAndFlagsUnsafeExtents() async throws {
        let source = try fixture()
        let reader = CanvasBoundsReader()
        defer { reader.close() }
        let original = SVGAsset(name: "Art.svg", data: source)
        let baseline = try SVGCanvas.inspect(source).attributes
        let result = try await reader.measure(original, baseline: baseline)
        let box = try #require(result.box, Comment(rawValue: result.message ?? "Expected measurable artwork"))
        #expect(abs(box.x - 22) < 0.001)
        #expect(abs(box.y - 24) < 0.001)
        #expect(abs(box.width - 24) < 0.001)
        #expect(abs(box.height - 20) < 0.001)

        let clipped = String(decoding: source, as: UTF8.self)
            .replacingOccurrences(of: "id=\"art\"", with: "id=\"art\" clip-path=\"url(#clip)\" mask=\"url(#mask)\"")
        let clippedBounds = try await reader.measure(.init(name: "Clipped.svg", data: Data(clipped.utf8)), baseline: baseline)
        #expect(clippedBounds.box?.contains(box) == true)
        #expect(clippedBounds.message?.contains("clipping or masking") == true)
        let filtered = clipped.replacingOccurrences(of: "id=\"art\"", with: "id=\"art\" filter=\"url(#blur)\"")
        let filteredBounds = try await reader.measure(.init(name: "Filtered.svg", data: Data(filtered.utf8)), baseline: baseline)
        #expect(filteredBounds.box == nil)
        #expect(filteredBounds.message?.contains("Filter") == true)
        let external = Data(#"<svg xmlns="http://www.w3.org/2000/svg"><image href="https://example.invalid/a.png" width="20" height="20"/></svg>"#.utf8)
        let externalBounds = try await reader.measure(.init(name: "Linked.svg", data: external), baseline: .init())
        #expect(externalBounds.box == nil)
        #expect(externalBounds.message?.contains("External resources") == true)
    }

    @Test func bulkCanvasEditingIsUndoableAndPreservesColourEditsThroughProjectAndExport() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ProjectStore(directory: folder.appending(path: "Projects"))
        let preferences = Preferences(storage: nil)
        preferences.automatic = false
        let model = WorkspaceModel(preferences: preferences, store: store)
        let source = try fixture()
        let first = SVGAsset(name: "Landscape.svg", data: source)
        let second = SVGAsset(name: "Portrait.svg", data: Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="40" height="80"><circle cx="20" cy="20" r="10"/></svg>"#.utf8))
        model.workspace.assets = [first, second]
        try await model.editElements(.set(["0.0": [.fill: "#EE5522"]]), in: first)
        let originalColourEdit = model.workspace.assets[0].elementEdits
        var request = SVGCanvas.Request()
        request.aspect = .square
        request.padding = .init(uniform: 5)
        let session = CanvasEditSession()
        defer { session.close() }
        let review = try await session.review(action: .adjust(request), assets: model.workspace.assets,
                                              focused: first.id, responsive: [])
        #expect(review.compactMap(\.error).isEmpty)
        try model.applyCanvas(review.compactMap(\.change), workspaceID: model.workspace.id)
        let applied = model.workspace.assets
        #expect(try SVGCanvas.inspect(applied[0].working).attributes.box?.ratio == 1)
        #expect(try SVGCanvas.inspect(applied[1].working).attributes.box?.viewBox == "-25 -5 90 90")
        #expect(applied[0].original == source)
        #expect(applied[0].elementEdits == originalColourEdit)
        let same = try await session.review(action: .adjust(request), assets: applied, focused: first.id, responsive: [])
        #expect(same.allSatisfy { $0.change == nil })
        model.undo.undo()
        #expect(model.workspace.assets.allSatisfy { $0.canvasEdit == nil })
        #expect(model.workspace.assets[0].elementEdits == originalColourEdit)
        model.undo.redo()
        #expect(model.workspace.assets.map(\.working) == applied.map(\.working))
        model.optimise(model.workspace.assets)
        try await wait { model.processing.isEmpty }
        let optimised = try #require(model.workspace.assets[0].data(for: .optimised))
        #expect(try SVGCanvas.inspect(optimised).attributes.explicitBox == SVGCanvas.inspect(applied[0].working).attributes.explicitBox)
        let exported = try AssetExport.plan(model.workspace.assets, options: .init())
        #expect(exported.count == 2)
        let text = try SVGDocument.text(try #require(exported.first?.data)).lowercased()
        #expect(text.contains("#e52") || text.contains("#ee5522"))
        #expect(!text.contains("canvas guides"))
        model.startProject(from: model.workspace.assets, inherit: true)
        await model.finishProject(try #require(model.projectDraft))
        model.change("Save Canvas Defaults") { $0.canvasDefaults = request }
        model.save()
        try await wait { model.saveState == .saved }
        let projectID = model.workspace.id
        await model.openQuick()
        await model.openProject(projectID)
        #expect(model.workspace.canvasDefaults == request)
        #expect(model.workspace.assets[0].canvasEdit == applied[0].canvasEdit)
        let reset = try await session.review(action: .reset, assets: model.workspace.assets, focused: first.id, responsive: [])
        try model.applyCanvas(reset.compactMap(\.change), workspaceID: model.workspace.id)
        #expect(model.workspace.assets[0].canvasEdit == nil)
        #expect(model.workspace.assets[0].elementEdits == originalColourEdit)
        #expect(try SVGCanvas.inspect(model.workspace.assets[0].working).attributes == SVGCanvas.inspect(source).attributes)
        #expect(try SVGDocument.text(model.workspace.assets[0].working).contains("#EE5522"))
    }

    @Test func conflictingSVGOOptionsBlockOptimisationButRetainEditedCanvas() async throws {
        let prefs = Preferences(storage: nil)
        prefs.automatic = false
        let model = WorkspaceModel(preferences: prefs)
        let asset = SVGAsset(name: "Art.svg", data: try fixture())
        model.workspace.assets = [asset]
        let info = try SVGCanvas.inspect(asset.working)
        var request = SVGCanvas.Request()
        request.aspect = .square
        let prepared = try CanvasEditSession.prepare(asset, action: .adjust(request), current: info, original: info,
                                                     baseline: info.attributes, artwork: .init(), prefersResponsive: false)
        try model.applyCanvas(try [#require(prepared.change)], workspaceID: model.workspace.id)
        model.editSettings({ $0.plugins["removeViewBox"] = [:] }, override: { _, _ in })
        model.optimise(model.workspace.assets)
        #expect(model.workspace.assets[0].data(for: .optimised) == nil)
        #expect(model.workspace.assets[0].error?.contains("Remove ViewBox") == true)
        model.editSettings({ $0.plugins["removeViewBox"] = nil }, override: { _, _ in })
        model.optimise(model.workspace.assets)
        try await wait { model.processing.isEmpty }
        let output = try #require(model.workspace.assets[0].data(for: .optimised))
        #expect(try SVGCanvas.inspect(output).attributes.explicitBox?.ratio == 1)
    }

    @Test func centreArtworkKeepsTheCurrentCanvasSizeAndRootDimensions() throws {
        let asset = SVGAsset(name: "Art.svg", data: try fixture())
        let info = try SVGCanvas.inspect(asset.working)
        let art = SVGCanvas.Artwork(box: .init(x: 22, y: 24, width: 24, height: 20))
        let result = try CanvasEditSession.prepare(asset, action: .centreArtwork, current: info, original: info,
                                                   baseline: info.attributes, artwork: art, prefersResponsive: false)
        let proposed = try #require(result.proposed)
        #expect(proposed.viewBox == "-26 -6 120 80")
        #expect(proposed.width == info.attributes.width && proposed.height == info.attributes.height)
    }

    @Test func reusablePresetsPersistAndPreviewUsesOneCoordinateScale() throws {
        let suite = "Distil.CanvasTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = Preferences(storage: defaults)
        let preset = SVGCanvas.Preset(name: "Custom canvas", request: .init())
        prefs.canvasPresets.append(preset)
        #expect(Preferences(storage: defaults).canvasPresets == [preset])
        let before = SVGCanvas.Box(x: -20, y: 10, width: 240, height: 120)
        let after = SVGCanvas.Box(x: -20, y: -50, width: 240, height: 240)
        let projection = CanvasComparison.Projection(world: after, size: CGSize(width: 476, height: 476), zoom: 1, pan: .zero)
        #expect(projection.rect(before).width == projection.rect(after).width)
        #expect(projection.rect(before).height * 2 == projection.rect(after).height)
        #expect(projection.rect(before).midY == projection.rect(after).midY)
    }

    @Test func detailEditorRendersBeforeAndAfterWithOnlyViewportChanges() async throws {
        let source = try fixture()
        let model = WorkspaceModel(preferences: Preferences(storage: nil))
        let asset = SVGAsset(name: "Art.svg", data: source)
        model.workspace.assets = [asset]
        var request = SVGCanvas.Request()
        request.aspect = .square
        model.workspace.canvasDefaults = request
        let host = NSHostingView(rootView: AssetDetail(asset: asset, model: model, initialMode: .canvas))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 920, height: 620),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        try await wait {
            let previews = webViews(in: host)
            return previews.count >= 2 && previews.allSatisfy { $0.url != nil && !$0.isLoading }
        }
        var sizes = Set<String>()
        for webView in webViews(in: host) {
            let result = try await webView.evaluateJavaScript("document.querySelector('img')?.src;")
            let url = try #require(result as? String)
            let encoded = try #require(url.split(separator: ",", maxSplits: 1).last)
            let data = try #require(Data(base64Encoded: String(encoded)))
            let box = try #require(SVGCanvas.inspect(data).attributes.box)
            sizes.insert(box.viewBox)
            #expect(try SVGDocument.text(data).contains("translate(20 20) scale(2)"))
        }
        #expect(sizes == ["-20 -10 120 80", "-20 -30 120 120"])
        #expect(model.workspace.assets[0].working == source)
    }

    @Test func olderManifestLoadsWithoutCanvasMetadata() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ProjectStore(directory: root)
        let source = try fixture()
        let asset = SVGAsset(name: "Legacy.svg", data: source)
        var workspace = Workspace(name: "Old project", isProject: true)
        workspace.assets = [asset]
        try await store.save(workspace)
        let manifestURL = store.url(for: workspace.id).appending(path: "Project.json")
        let text = try String(contentsOf: manifestURL, encoding: .utf8)
        #expect(!text.contains("\"canvasEdit\""))
        #expect(!text.contains("\"canvasDefaults\""))
        let loaded = try await store.load(workspace.id)
        #expect(loaded.assets[0].original == source)
        #expect(loaded.canvasDefaults == nil)
        #expect(loaded.assets[0].canvasEdit == nil)
    }

    private func webViews(in view: NSView) -> [WKWebView] {
        if let web = view as? WKWebView { return [web] }
        return view.subviews.flatMap { webViews(in: $0) }
    }

    private func wait(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(8)
        while !condition() {
            guard ContinuousClock.now < deadline else { throw SVGError.message("Timed out waiting for the canvas workflow.") }
            try await Task.sleep(for: .milliseconds(15))
        }
    }
}
