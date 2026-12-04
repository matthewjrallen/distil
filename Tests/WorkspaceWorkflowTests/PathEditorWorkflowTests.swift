import AppKit
import OptimiserCore
import SwiftUI
import Testing
import WebKit
@testable import SVGOptimiser

@MainActor
struct PathEditorWorkflowTests {
    private func fixture() throws -> Data {
        try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "Fixtures/path-editor.svg"))
    }

    @Test func removingClassesAfterInliningPreservesRenderedColours() async throws {
        let source = Data("""
        <svg xmlns="http://www.w3.org/2000/svg" width="40" height="20">
          <style>.paint{fill:red}.paint.accent{fill:blue}</style>
          <rect class="paint" width="20" height="20"/><rect class="paint accent" x="20" width="20" height="20"/>
        </svg>
        """.utf8)
        var configuration = Optimisation()
        configuration.plugins["removeStyleElement"] = [:]
        configuration.cssClasses = .init(mode: .all, inlineStyles: true)
        let result = try await SVGOEngine().optimise(source, configuration: configuration, assetID: UUID())
        let editor = PathEditorState()
        let coordinator = PathEditorPreview.Coordinator(editor)
        let web = coordinator.makeView()
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 480, height: 320),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = web
        defer { PathEditorPreview.dismantleNSView(web, coordinator: coordinator); window.contentView = nil }
        coordinator.update(source, selection: [], zoom: 1, fit: 0)
        try await wait { editor.data == source }
        #expect(editor.elements.map(\.classes) == [["paint"], ["paint", "accent"]])
        let rendered = try await web.callAsyncJavaScript("""
            return await Promise.all(images.map(async bytes => {
                const image = new Image();
                image.src = 'data:image/svg+xml;base64,' + bytes;
                await image.decode();
                const canvas = document.createElement('canvas');
                canvas.width = 40;
                canvas.height = 20;
                const context = canvas.getContext('2d');
                context.drawImage(image, 0, 0);
                return Array.from(context.getImageData(0, 0, 40, 20).data);
            }));
            """, arguments: ["images": [source.base64EncodedString(), result.data.base64EncodedString()]],
            in: nil, contentWorld: PathEditorPreview.Coordinator.world)
        let pixels = try #require(rendered as? [[Int]])
        try #require(pixels.count == 2 && pixels[0].count == 3_200)
        #expect(Array(pixels[0][40..<44]) == [255, 0, 0, 255])
        #expect(Array(pixels[0][120..<124]) == [0, 0, 255, 255])
        #expect(pixels[0] == pixels[1])
    }

    @Test func webPreviewSelectsTransformedShapesAndReportsPaintProvenance() async throws {
        let source = try fixture()
        let editor = PathEditorState()
        let coordinator = PathEditorPreview.Coordinator(editor)
        let web = coordinator.makeView()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 400),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = web
        defer { PathEditorPreview.dismantleNSView(web, coordinator: coordinator); window.contentView = nil }
        coordinator.update(source, selection: [], zoom: 1, fit: 0)
        try await wait { editor.data == source || editor.error != nil }
        #expect(editor.error == nil)
        try #require(!editor.elements.isEmpty)
        let byName = Dictionary(uniqueKeysWithValues: editor.elements.map { ($0.name, $0) })
        let behind = try #require(byName["behind"])
        let front = try #require(byName["front"])
        let inherited = try #require(byName["inherited"])
        #expect(byName["symbol"] == nil)
        #expect(byName["fade"] == nil)
        #expect(byName["hidden"]?.visible == false)
        #expect(behind.parent == byName["scaled"]?.id)
        #expect(behind[.fill]?.hex == "#336699")
        #expect(behind[.fill]?.origin == "Stylesheet")
        #expect(behind[.stroke]?.hex == "#223344")
        #expect(behind[.stroke]?.origin.contains("CSS variable") == true)
        #expect(inherited[.fill]?.hex == "#CC5500")
        #expect(inherited[.fill]?.origin == "Inherited / default")
        #expect(front[.fill]?.kind == "currentColor")
        #expect(byName["gradient"]?[.fill]?.kind == "reference")
        #expect(byName["pattern"]?[.fill]?.kind == "reference")
        let blue = try #require(editor.palette.first { $0.hex == "#336699" })
        #expect(blue.targets.count == 3)
        let scoped = try SVGElementEditing.applying(blue.replacing(with: "#FF6633", within: [behind.id]),
                                                  to: source, history: .init())
        #expect(scoped.history.editedElements == [behind.id])
        let throughout = try SVGElementEditing.applying(blue.replacing(with: "currentColor", within: nil),
                                                      to: source, history: .init())
        #expect(throughout.history.editedElements == Set(blue.targets.keys))
        let active = try await run("return document.documentElement.hasAttribute('data-script-ran');", in: web) as? Bool
        #expect(active == false)
        try await click(x: 0.44, y: 0.38, in: web)
        try await wait { editor.selection == [front.id] }
        try await click(x: 0.32, y: 0.26, command: true, in: web)
        try await wait { editor.selection == [behind.id, front.id] }
        coordinator.update(source, selection: editor.selection, zoom: 2, fit: 0)
        _ = try await run("document.dispatchEvent(new WheelEvent('wheel', {deltaX:20, deltaY:10}));", in: web)
        let transformed = try await run("return distilPaths.hitAt(innerWidth * 0.38 - 20, innerHeight * 0.26 - 10);", in: web)
        #expect(transformed as? String != nil)
        try await click(x: 0.99, y: 0.01, in: web)
        try await wait { editor.selection.isEmpty }
    }

    @Test func appearanceEditsAreUndoableOptimisedExportableAndRetainedInProjects() async throws {
        let source = try fixture()
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ProjectStore(directory: root.appending(path: "Projects"))
        let model = WorkspaceModel(preferences: Preferences(storage: nil), store: store)
        let original = SVGAsset(name: "Path editor.svg", data: source)
        model.workspace.assets = [original]
        try await model.editElements(.set(["0.1.0": [.fill: "#E51A75"], "0.4": [.stroke: "currentColor"]]), in: original)
        let changed = try #require(model.workspace.assets.first)
        #expect(changed.original == source)
        #expect(changed.working != source)
        #expect(changed.elementEdits.editedElements.count == 2)
        model.undo.undo()
        #expect(model.workspace.assets[0].working == source)
        #expect(model.workspace.assets[0].elementEdits.editedElements.isEmpty)
        model.undo.redo()
        #expect(model.workspace.assets[0].working == changed.working)
        try await wait { model.workspace.assets[0].data(for: .optimised) != nil }
        let options = AssetExport.Options()
        let exported = try #require(try AssetExport.plan(model.workspace.assets, options: options).first)
        #expect(try SVGDocument.text(exported.data).lowercased().contains("#e51a75"))
        #expect(try !SVGDocument.text(exported.data).contains("outlines"))
        model.startProject(from: model.workspace.assets, inherit: true)
        await model.finishProject(try #require(model.projectDraft))
        let id = model.workspace.id
        await model.openQuick()
        await model.openProject(id)
        let saved = try #require(model.workspace.assets.first)
        #expect(saved.working == changed.working)
        #expect(saved.elementEdits == changed.elementEdits)
        try await model.editElements(.reset(nil), in: saved)
        #expect(model.workspace.assets[0].elementEdits.editedElements.isEmpty)
        #expect(model.workspace.assets[0].original == source)
    }

    @Test func gridSelectionCommitsSynchronouslyForSmallAndLargeWorkspaces() throws {
        let data = try fixture()
        for count in [5, 10_000] {
            let model = WorkspaceModel(preferences: Preferences(storage: nil))
            let seed = SVGAsset(name: "Artwork.svg", data: data)
            let assets = (0..<count).map { _ in
                var asset = seed
                asset.id = UUID()
                return asset
            }
            model.workspace.assets = assets
            let clock = ContinuousClock()
            let start = clock.now
            for asset in assets.prefix(100) {
                model.choose(asset, modifiers: [])
                #expect(model.selection == [asset.id])
            }
            print("Grid selection, \(count) assets: up to 100 model selections in \(start.duration(to: clock.now))")
            model.choose(assets[1], modifiers: [.command])
            #expect(model.selection.count == 2)
            model.choose(assets[3], modifiers: [.shift])
            #expect(model.selection == Set(assets[1...3].map(\.id)))
            model.focus(assets[1].id)
            model.step(1)
            #expect(model.focused?.id == assets[2].id)
            model.choose(assets[0], double: true)
            #expect(model.layout == .detail)
            #expect(model.selection == [assets[0].id])
        }
    }

    @Test func nativeListSelectionTracksTheSameWorkspaceState() async throws {
        let model = WorkspaceModel(preferences: Preferences(storage: nil))
        let data = try fixture()
        let assets = ["A.svg", "B.svg", "C.svg"].map { SVGAsset(name: $0, data: data) }
        model.workspace.assets = assets
        let host = NSHostingView(rootView: AssetTable(model: model))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 375),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        host.layoutSubtreeIfNeeded()
        try await wait { table(in: host)?.numberOfRows == 3 }
        let list = try #require(table(in: host))
        list.selectRowIndexes([1], byExtendingSelection: false)
        try await wait { model.selection == [assets[1].id] }
        list.selectRowIndexes([2], byExtendingSelection: true)
        try await wait { model.selection == [assets[1].id, assets[2].id] }
    }

    private func table(in view: NSView) -> NSTableView? {
        if let table = view as? NSTableView { return table }
        return view.subviews.lazy.compactMap { self.table(in: $0) }.first
    }

    @discardableResult
    private func run(_ script: String, in web: WKWebView) async throws -> Any? {
        try await web.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: PathEditorPreview.Coordinator.world)
    }

    private func click(x: Double, y: Double, command: Bool = false, in web: WKWebView) async throws {
        try await run("""
            document.dispatchEvent(new PointerEvent('pointerup',
                {clientX:innerWidth * \(x), clientY:innerHeight * \(y), button:0, metaKey:\(command)}));
            """, in: web)
    }

    private func wait(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(8)
        while !condition() {
            guard ContinuousClock.now < deadline else { throw SVGError.message("Timed out waiting for the editor or workspace.") }
            try await Task.sleep(for: .milliseconds(15))
        }
    }
}
