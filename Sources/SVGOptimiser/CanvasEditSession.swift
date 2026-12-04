import Foundation
import OptimiserCore

struct CanvasFileChange: Sendable {
    let asset: SVGAsset
    let data: Data
    let inspection: SVGInspection
    let state: SVGCanvas.State?
    let artworkEdit: SVGArtwork.Transform?
    let sizing: SVGArtwork.Sizing?
}

struct CanvasReview: Identifiable, Sendable {
    let asset: SVGAsset
    let current: SVGCanvas.Info?
    let artwork: SVGCanvas.Artwork
    let proposed: SVGCanvas.Attributes?
    let warnings: [String]
    let requiresConfirmation: Bool
    let error: String?
    let change: CanvasFileChange?
    var original: SVGCanvas.Attributes?
    var originalArtwork: SVGCanvas.Artwork?
    var proposedArtwork: SVGCanvas.Box?
    var sizing: SVGArtwork.Sizing?
    var id: UUID { asset.id }
}

@MainActor
final class CanvasEditSession {
    private let renderer = CanvasBoundsReader()
    private struct CachedBounds {
        let source: Data
        let baseline: SVGCanvas.Attributes
        let transform: SVGArtwork.Transform?
        let result: SVGCanvas.Artwork
    }
    private var bounds: [UUID: CachedBounds] = [:]
    private var importedBounds: [UUID: SVGCanvas.Artwork] = [:]

    func close() { renderer.close() }

    func review(request: SVGCanvas.Request? = nil, operations: [CanvasSizingOperation] = [],
                assets: [SVGAsset], focused: UUID?, responsive: Set<UUID>) async throws -> [CanvasReview] {
        var reviews: [CanvasReview] = []
        for asset in assets {
            try Task.checkCancellation()
            reviews.append(await reviewFile(asset, request: request, operations: operations, originalBounds: asset.id == focused,
                                            prefersResponsive: responsive.contains(asset.id)))
        }
        try Task.checkCancellation()
        return reviews
    }

    private func reviewFile(_ asset: SVGAsset, request: SVGCanvas.Request?, operations: [CanvasSizingOperation],
                            originalBounds: Bool, prefersResponsive: Bool) async -> CanvasReview {
        var current: SVGCanvas.Info?
        var imported: SVGCanvas.Attributes?
        var artwork = SVGCanvas.Artwork()
        do {
            let input = try await Task.detached(priority: .userInitiated) {
                let working = try SVGCanvas.inspect(asset.working)
                let original = try SVGCanvas.inspect(asset.original)
                return (working, original)
            }.value
            current = input.0
            imported = input.1.attributes
            let starting = asset.canvasEdit?.baseline ?? input.0.attributes
            if let previous = bounds[asset.id], previous.source == asset.working, previous.baseline == starting,
               previous.transform == asset.artworkEdit {
                artwork = previous.result
            } else {
                do {
                    let source = try await Task.detached(priority: .userInitiated) {
                        try SVGArtwork.replacing(asset.artworkEdit ?? .init(), with: .init(), in: asset.working)
                    }.value
                    artwork = try await renderer.measure(asset, baseline: starting, source: source)
                    try Task.checkCancellation()
                    bounds[asset.id] = CachedBounds(source: asset.working, baseline: starting,
                                                    transform: asset.artworkEdit, result: artwork)
                } catch {
                    try Task.checkCancellation()
                    artwork = .init(message: error.localizedDescription)
                }
            }
            let measured = artwork
            var result = try await Task.detached(priority: .userInitiated) {
                try CanvasSizingPlan.prepare(asset, current: input.0, original: input.1, artwork: measured,
                                             request: request, operations: operations, responsive: prefersResponsive)
            }.value
            if originalBounds {
                if let cached = importedBounds[asset.id] {
                    result.originalArtwork = cached
                } else {
                    let original: SVGCanvas.Artwork
                    if asset.working == asset.original, asset.artworkEdit == nil, starting == input.1.attributes {
                        original = artwork
                    } else {
                        do {
                            original = try await renderer.measure(.init(name: asset.originalName, data: asset.original),
                                                                  baseline: input.1.attributes)
                        } catch {
                            try Task.checkCancellation()
                            original = .init(message: error.localizedDescription)
                        }
                    }
                    try Task.checkCancellation()
                    importedBounds[asset.id] = original
                    result.originalArtwork = original
                }
            }
            return result
        } catch {
            let shown = artwork.box.map { (asset.artworkEdit ?? .init()).bounds($0) }
            return CanvasReview(asset: asset, current: current,
                                artwork: .init(box: shown, message: artwork.message), proposed: current?.attributes,
                                warnings: [], requiresConfirmation: false, error: error.localizedDescription, change: nil,
                                original: imported, originalArtwork: importedBounds[asset.id], proposedArtwork: shown,
                                sizing: asset.sizing)
        }
    }
}
