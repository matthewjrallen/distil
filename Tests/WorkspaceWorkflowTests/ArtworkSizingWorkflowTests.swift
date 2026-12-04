import Foundation
import OptimiserCore
import Testing
@testable import SVGOptimiser

@MainActor
struct ArtworkSizingWorkflowTests {
    private let wideBounds = SVGCanvas.Box(x: -10, y: 10, width: 40, height: 20)
    private let tallBounds = SVGCanvas.Box(x: 5, y: -15, width: 20, height: 40)

    private func asset(_ name: String = "Wide.svg", tall: Bool = false) -> SVGAsset {
        let svg = tall
            ? #"<svg xmlns="http://www.w3.org/2000/svg" width="80" height="120" viewBox="-15 -30 80 120"><rect x="5" y="-15" width="20" height="40" fill="red"/></svg>"#
            : #"<svg xmlns="http://www.w3.org/2000/svg" width="120" height="80" viewBox="-20 -5 120 80"><rect x="-10" y="10" width="40" height="20" fill="blue"/></svg>"#
        return SVGAsset(name: name, data: Data(svg.utf8))
    }

    private func plan(_ asset: SVGAsset, _ operations: [CanvasSizingOperation], tall: Bool = false,
                      request: SVGCanvas.Request? = nil) throws -> CanvasReview {
        try CanvasSizingPlan.prepare(asset, current: SVGCanvas.inspect(asset.working),
                                     original: SVGCanvas.inspect(asset.original),
                                     artwork: .init(box: tall ? tallBounds : wideBounds),
                                     request: request, operations: operations, responsive: false)
    }

    @Test func bulkLockedDimensionsUseEachFilesOwnAspectAndGroupUndo() throws {
        let model = WorkspaceModel(preferences: Preferences(storage: nil), engines: [])
        model.preferences.automatic = false
        let first = asset()
        let second = asset("Tall.svg", tall: true)
        let untouched = asset("Untouched.svg")
        model.workspace.assets = [first, second, untouched]
        let actions: [CanvasSizingOperation] = [
            .canvasDimension(.width, 72.5, .centre),
            .artworkDimension(.height, 24),
            .alignment(.topRight)
        ]
        let firstPlan = try plan(first, actions)
        let secondPlan = try plan(second, actions, tall: true)
        let firstCanvas = try #require(firstPlan.proposed?.box)
        let secondCanvas = try #require(secondPlan.proposed?.box)
        #expect(firstCanvas.width == 72.5 && abs(firstCanvas.height - 72.5 / 1.5) < 0.000001)
        #expect(secondCanvas.width == 72.5 && secondCanvas.height == 108.75)
        #expect(firstPlan.proposedArtwork?.width == 48)
        #expect(secondPlan.proposedArtwork?.width == 12)
        #expect(firstPlan.proposedArtwork?.maxX == firstCanvas.maxX)
        #expect(secondPlan.proposedArtwork?.y == secondCanvas.y)
        try model.applyCanvas([firstPlan, secondPlan].compactMap(\.change), workspaceID: model.workspace.id)
        let resized = model.workspace.assets
        #expect(resized[2] == untouched)
        model.undo.undo()
        #expect(model.workspace.assets == [first, second, untouched])
        model.undo.redo()
        #expect(model.workspace.assets == resized)
    }

    @Test func manualCanvasAndArtworkChangesAreIndependentAndClippingCanBeResolved() throws {
        let file = asset()
        let crop = try plan(file, [.canvasLock(false), .canvasDimension(.width, 25, .topLeft)])
        #expect(crop.proposedArtwork == wideBounds)
        #expect(crop.proposed?.box == .init(x: -20, y: -5, width: 25, height: 80))
        #expect(crop.requiresConfirmation)
        #expect(crop.warnings.contains { $0.contains("clips artwork") })

        let fit = try plan(file, [
            .canvasLock(false), .canvasDimension(.width, 25, .topLeft), .fitArtwork(cover: false)
        ])
        #expect(fit.proposed?.box == crop.proposed?.box)
        #expect(fit.proposedArtwork?.width == 25)
        #expect(fit.proposedArtwork?.height == 12.5)
        #expect(!fit.requiresConfirmation)

        let distorted = try plan(file, [.artworkLock(false), .artworkDimension(.width, 50.25), .horizontalPosition(12.5)])
        #expect(distorted.proposed == file.inspection.canvasAttributes)
        #expect(distorted.proposedArtwork?.width == 50.25)
        #expect(distorted.proposedArtwork?.height == 20)
        #expect(distorted.proposedArtwork?.x == -7.5)
        #expect(distorted.warnings.contains { $0.contains("change its proportions") })
        #expect(try plan(file, [.canvasDimension(.height, 100, .centre)]).proposed?.box?.width == 150)
        #expect(try plan(file, [.artworkDimension(.width, 60)]).proposedArtwork?.height == 30)
        let scaled = try plan(file, [.artworkLock(false), .artworkDimension(.height, 10), .scale(200)])
        #expect(scaled.proposedArtwork?.width == 80)
        #expect(scaled.proposedArtwork?.height == 20)
        let relativeScale = try plan(file, [.artworkDimension(.width, 60), .scaleBy(50)])
        #expect(relativeScale.proposedArtwork?.width == 30)
        #expect(relativeScale.proposedArtwork?.height == 15)
        #expect(throws: SVGError.self) { try plan(file, [.artworkDimension(.width, .infinity)]) }
        #expect(throws: SVGError.self) { try plan(file, [.canvasDimension(.height, 0, .centre)]) }
    }

    @Test func fittingUsesPaddingAndCoverCanClip() throws {
        let file = asset()
        var request = SVGCanvas.Request()
        request.padding = .init(uniform: 10)
        let fit = try plan(file, [.fitArtwork(cover: false)], request: request)
        #expect(fit.proposed?.box?.width == 140)
        #expect(fit.proposedArtwork?.width == 120)
        #expect(fit.proposedArtwork?.height == 60)
        let fill = try plan(file, [.fitArtwork(cover: true)], request: request)
        #expect(fill.proposedArtwork?.width == 160)
        #expect(fill.requiresConfirmation)
        let square = try plan(file, [.square])
        #expect(square.proposed?.box?.ratio == 1)
        #expect(square.proposedArtwork == wideBounds)
        let portrait = try plan(file, [.aspect(.tall), .canvasDimension(.height, 220, .centre)])
        #expect(portrait.proposed?.box?.width == 123.75)
        let tight = try plan(file, [.fitCanvas])
        #expect(tight.proposed?.box == wideBounds)
        #expect(tight.proposed?.width == "40")
    }

    @Test func resetsKeepUnrelatedEditsAndReoptimiseTheImportedBytesInManualMode() async throws {
        let prefs = Preferences(storage: nil)
        prefs.automatic = false
        let model = WorkspaceModel(preferences: prefs)
        var original = asset()
        original.name = "Renamed.svg"
        original.tags = ["Brand"]
        original.overrides = .init(replacingWith: Preset.builtIn[0].configuration, presetName: "Safe")
        let second = asset("Tall.svg", tall: true)
        model.workspace.assets = [original, second]
        try await model.editElements(.set(["0": [.stroke: "#EE4422", .opacity: "0.5"]]), in: original)
        let review = try plan(model.workspace.assets[0], [
            .canvasDimension(.width, 150, .centre), .artworkDimension(.width, 60), .verticalPosition(19)
        ])
        let other = try plan(second, [.artworkDimension(.height, 60)], tall: true)
        try model.applyCanvas([review, other].compactMap(\.change), workspaceID: model.workspace.id)
        let edited = model.workspace.assets
        try await model.reset(.artworkSize, in: [edited[0]])
        var file = model.workspace.assets[0]
        #expect(file.artworkEdit?.hasSizeEdit == false)
        #expect(file.artworkEdit?.positionY == edited[0].artworkEdit?.positionY)
        #expect(file.canvasEdit == edited[0].canvasEdit)
        #expect(file.elementEdits == edited[0].elementEdits)
        try await model.reset(.canvas, in: [file])
        file = model.workspace.assets[0]
        #expect(file.inspection.canvasAttributes == original.inspection.canvasAttributes)
        #expect(file.artworkEdit?.hasPositionEdit == true)
        try await model.reset(.colours, in: [file])
        file = model.workspace.assets[0]
        #expect(!file.elementEdits.hasColourEdits)
        #expect(try SVGDocument.text(file.working).contains("opacity: 0.5"))
        try await model.reset(.artworkPosition, in: [file])
        #expect(model.workspace.assets[0].artworkEdit == nil)
        #expect(model.workspace.assets[1] == edited[1])

        let staged = model.workspace.assets
        try await model.reset(.allEdits, in: staged)
        try await wait { model.processing.isEmpty }
        let reset = model.workspace.assets
        #expect(reset.map(\.working) == staged.map(\.original))
        #expect(reset.allSatisfy { !$0.hasManualEdits && $0.data(for: .optimised) != nil })
        #expect(reset[0].name == original.name && reset[0].tags == original.tags)
        #expect(reset[0].overrides == original.overrides)
        #expect(reset[0].optimised?.configuration == original.overrides.applying(to: model.workspace.configuration))
        model.undo.undo()
        #expect(model.workspace.assets.map(\.working) == staged.map(\.working))
        model.undo.redo()
        #expect(model.workspace.assets.map(\.working) == reset.map(\.working))
        try await model.reset(.optimisation, in: [model.workspace.assets[0]])
        #expect(model.workspace.assets[0].overrides.isEmpty)
        #expect(!model.workspace.assets[0].hasManualEdits)
    }

    @Test func resettingTheCanvasAlsoRestoresTheImportedViewportPolicy() async throws {
        let model = WorkspaceModel(preferences: Preferences(storage: nil), engines: [])
        model.preferences.automatic = false
        let file = asset()
        model.workspace.assets = [file]
        let edit = SVGDocument.Edit.attribute(name: "preserveAspectRatio", value: "none")
        let updated = try SVGDocument.editing(file.working, with: edit)
        model.applyEdits([file.id: updated], originals: [file], edit: edit)
        let edited = try #require(model.workspace.assets.first)
        #expect(model.canReset(.canvas, in: [edited]))
        #expect(edited.inspection.preserveAspectRatio == "none")
        try await model.reset(.canvas, in: [edited])
        #expect(model.workspace.assets[0].inspection.preserveAspectRatio == file.inspection.preserveAspectRatio)
        #expect(!model.canReset(.canvas, in: model.workspace.assets))
        model.undo.undo()
        #expect(model.workspace.assets[0].working == edited.working)
    }

    @Test func transformedSVGSurvivesSVGOExportAndProjectAndSessionReopen() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ProjectStore(directory: folder.appending(path: "Projects"))
        let prefs = Preferences(storage: nil)
        prefs.automatic = false
        let model = WorkspaceModel(preferences: prefs, store: store)
        let file = asset()
        model.workspace.assets = [file]
        let actions: [CanvasSizingOperation] = [
            .canvasLock(false), .canvasDimension(.height, 92.5, .topLeft), .artworkLock(false),
            .artworkDimension(.height, 30.125), .alignment(.bottomRight)
        ]
        let review = try plan(file, actions)
        try model.applyCanvas([try #require(review.change)], workspaceID: model.workspace.id)
        model.optimise(model.workspace.assets)
        try await wait { model.processing.isEmpty }
        let edited = try #require(model.workspace.assets.first)
        let output = try #require(edited.data(for: .optimised), Comment(rawValue: edited.error ?? "Missing optimised SVG"))
        #expect(try SVGCanvas.inspect(output).attributes.width == "120")
        #expect(try SVGCanvas.inspect(output).attributes.height == "92.5")
        #expect(try SVGCanvas.inspect(output).attributes.explicitBox == review.proposed?.explicitBox)
        let exported = try #require(AssetExport.plan([edited], options: .init()).first)
        #expect(exported.data == output)
        let text = try SVGDocument.text(exported.data)
        #expect(text.contains("matrix("))
        #expect(!text.contains("viewfinder") && !text.contains("guides"))

        let boundsReader = CanvasBoundsReader()
        defer { boundsReader.close() }
        let bounds = try await boundsReader.measure(.init(name: file.name, data: output),
                                                    baseline: edited.inspection.canvasAttributes)
        let painted = try #require(bounds.box, Comment(rawValue: bounds.message ?? "Export bounds missing"))
        let expected = try #require(review.proposedArtwork)
        #expect(abs(painted.width - expected.width) < 0.001)
        #expect(abs(painted.height - expected.height) < 0.001)
        #expect(abs(painted.x - expected.x) < 0.001)
        #expect(abs(painted.y - expected.y) < 0.001)

        try await store.saveSession(model.workspace)
        let session = try await store.loadSession()
        #expect(session?.assets.first?.artworkEdit == edited.artworkEdit)
        #expect(session?.assets.first?.sizing == edited.sizing)
        model.startProject(from: [edited], inherit: true)
        await model.finishProject(try #require(model.projectDraft))
        let project = model.workspace.id
        await model.openQuick()
        await model.openProject(project)
        let reopened = try #require(model.workspace.assets.first)
        #expect(reopened.artworkEdit == edited.artworkEdit)
        #expect(reopened.sizing == edited.sizing)
        #expect(reopened.working == edited.working)
        #expect(reopened.original == file.original)
    }

    private func wait(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(8)
        while !condition() {
            guard ContinuousClock.now < deadline else { throw SVGError.message("Timed out waiting for optimisation.") }
            try await Task.sleep(for: .milliseconds(15))
        }
    }
}
