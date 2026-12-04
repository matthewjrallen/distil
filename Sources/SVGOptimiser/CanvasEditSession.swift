import Foundation
import OptimiserCore

enum CanvasEditAction: Equatable, Sendable {
    case adjust(SVGCanvas.Request)
    case reset
    case restoreImported
    case makeResponsive
    case centreArtwork
}

struct CanvasFileChange: Sendable {
    let asset: SVGAsset
    let data: Data
    let inspection: SVGInspection
    let state: SVGCanvas.State?
}

struct CanvasReview: Identifiable, Sendable {
    let asset: SVGAsset
    let current: SVGCanvas.Info?
    let baseline: SVGCanvas.Attributes?
    let artwork: SVGCanvas.Artwork
    let proposed: SVGCanvas.Attributes?
    let warnings: [String]
    let requiresConfirmation: Bool
    let error: String?
    let change: CanvasFileChange?
    var id: UUID { asset.id }
}

@MainActor
final class CanvasEditSession {
    private let renderer = CanvasBoundsReader()
    private struct CachedBounds {
        let source: Data
        let baseline: SVGCanvas.Attributes
        let result: SVGCanvas.Artwork
    }
    private var bounds: [UUID: CachedBounds] = [:]

    func close() { renderer.close() }

    func review(action: CanvasEditAction, assets: [SVGAsset], focused: UUID?, responsive: Set<UUID>) async throws -> [CanvasReview] {
        var reviews: [CanvasReview] = []
        let measureAll: Bool
        if case .adjust(let request) = action {
            measureAll = request.mode != .extend || request.reference == .artwork || request.sizing == .common
        } else { measureAll = action == .centreArtwork }
        for asset in assets {
            try Task.checkCancellation()
            reviews.append(await reviewFile(asset, action: action, measure: measureAll || asset.id == focused,
                                            prefersResponsive: responsive.contains(asset.id)))
        }
        try Task.checkCancellation()
        return reviews
    }

    private func reviewFile(_ asset: SVGAsset, action: CanvasEditAction, measure: Bool,
                            prefersResponsive: Bool) async -> CanvasReview {
        var current: SVGCanvas.Info?
        var baseline: SVGCanvas.Attributes?
        var artwork = SVGCanvas.Artwork()
        do {
            let input = try await Task.detached(priority: .userInitiated) {
                let working = try SVGCanvas.inspect(asset.working)
                let original = try SVGCanvas.inspect(asset.original)
                return (working, original)
            }.value
            current = input.0
            let starting = asset.canvasEdit?.baseline ?? input.0.attributes
            baseline = starting
            if let previous = bounds[asset.id], previous.source == asset.working, previous.baseline == starting {
                artwork = previous.result
            } else if measure || starting.box == nil {
                do {
                    artwork = try await renderer.measure(asset, baseline: starting)
                    try Task.checkCancellation()
                    bounds[asset.id] = CachedBounds(source: asset.working, baseline: starting, result: artwork)
                } catch {
                    try Task.checkCancellation()
                    artwork = .init(message: error.localizedDescription)
                }
            }
            let measured = artwork
            return try await Task.detached(priority: .userInitiated) {
                try Self.prepare(asset, action: action, current: input.0, original: input.1, baseline: starting,
                                 artwork: measured, prefersResponsive: prefersResponsive)
            }.value
        } catch {
            return CanvasReview(asset: asset, current: current, baseline: baseline, artwork: artwork,
                                proposed: nil, warnings: [], requiresConfirmation: false,
                                error: error.localizedDescription, change: nil)
        }
    }

    nonisolated static func prepare(_ asset: SVGAsset, action: CanvasEditAction, current: SVGCanvas.Info,
                                   original: SVGCanvas.Info, baseline: SVGCanvas.Attributes, artwork: SVGCanvas.Artwork,
                                   prefersResponsive: Bool) throws -> CanvasReview {
        let attributes: SVGCanvas.Attributes
        let state: SVGCanvas.State?
        let warnings: [String]
        let confirmation: Bool
        switch action {
        case .reset:
            attributes = baseline
            state = nil
            warnings = []
            confirmation = false
        case .restoreImported:
            attributes = original.attributes
            state = nil
            warnings = []
            confirmation = false
        case .makeResponsive:
            guard let box = current.attributes.box ?? artwork.box else {
                throw SVGError.message("Define a viewBox before removing the fixed dimensions.")
            }
            attributes = .init(viewBox: current.attributes.explicitBox == nil ? box.viewBox : current.attributes.viewBox)
            var request = asset.canvasEdit?.request ?? .init()
            request.dimensionMode = .responsive
            state = attributes == current.attributes && asset.canvasEdit == nil ? nil : .init(baseline: baseline, request: request)
            warnings = current.hasInlineViewportSize ? ["Inline CSS on the SVG root may still set a fixed viewport size."] : []
            confirmation = false
        case .adjust, .centreArtwork:
            let request: SVGCanvas.Request
            if case .adjust(let settings) = action {
                request = settings
            } else {
                guard let bounds = artwork.box, let size = current.attributes.box ?? artwork.box else {
                    throw SVGError.message(artwork.message ?? "Artwork bounds are unavailable for centring.")
                }
                guard size.width >= bounds.width, size.height >= bounds.height else {
                    throw SVGError.message("The artwork is larger than this canvas. Choose Fit to Artwork or increase the canvas size.")
                }
                var centred = SVGCanvas.Request()
                centred.mode = .custom
                centred.reference = .artwork
                centred.width = size.width
                centred.height = size.height
                centred.dimensionMode = .preserve
                request = centred
            }
            let plan = try SVGCanvas.plan(request, current: current, baseline: baseline, original: original.attributes,
                                         artwork: artwork, prefersResponsive: prefersResponsive)
            attributes = plan.attributes
            state = plan.attributes == current.attributes && asset.canvasEdit == nil
                ? nil : SVGCanvas.State(baseline: baseline, request: request)
            warnings = plan.warnings
            confirmation = plan.requiresConfirmation
        }
        let edited = try SVGCanvas.replacing(attributes, in: asset.working)
        let changed = edited != asset.working || state != asset.canvasEdit
        let change = changed ? try CanvasFileChange(asset: asset, data: edited, inspection: SVGDocument.inspect(edited),
                                                   state: state) : nil
        return CanvasReview(asset: asset, current: current, baseline: baseline, artwork: artwork,
                            proposed: attributes, warnings: warnings, requiresConfirmation: confirmation,
                            error: nil, change: change)
    }
}
