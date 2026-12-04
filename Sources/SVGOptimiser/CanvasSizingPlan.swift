import Foundation
import OptimiserCore

enum CanvasSizingOperation: Equatable, Sendable {
    case canvasDimension(SVGArtwork.Axis, Double, SVGCanvas.Alignment)
    case artworkDimension(SVGArtwork.Axis, Double)
    case canvasLock(Bool)
    case artworkLock(Bool)
    case scale(Double)
    case scaleBy(Double)
    case horizontalPosition(Double)
    case verticalPosition(Double)
    case alignment(SVGCanvas.Alignment)
    case fitArtwork(cover: Bool)
    case fitCanvas
    case square
    case aspect(SVGCanvas.Aspect)
    case responsive
    case resetCanvas
    case resetSize
    case resetPosition
}

struct CanvasSizingPlan {
    private let asset: SVGAsset
    private let original: SVGCanvas.Attributes
    private let baseArtwork: SVGCanvas.Artwork
    private let responsive: Bool
    private let current: SVGCanvas.Info
    private var attributes: SVGCanvas.Attributes
    private var canvasState: SVGCanvas.State?
    private var transform: SVGArtwork.Transform
    private var sizing: SVGArtwork.Sizing
    private var warnings: [String] = []
    private var requiresReview = false
    private var restoreViewport = false

    private var artwork: SVGCanvas.Box? { baseArtwork.box.map(transform.bounds) }

    private init(asset: SVGAsset, current: SVGCanvas.Info, original: SVGCanvas.Info,
                 artwork: SVGCanvas.Artwork, responsive: Bool) {
        self.asset = asset
        self.current = current
        self.original = original.attributes
        self.baseArtwork = artwork
        self.responsive = responsive
        attributes = current.attributes
        canvasState = asset.canvasEdit
        transform = asset.artworkEdit ?? .init()
        sizing = asset.sizing ?? .init()
    }

    static func prepare(_ asset: SVGAsset, current: SVGCanvas.Info, original: SVGCanvas.Info,
                        artwork: SVGCanvas.Artwork, request: SVGCanvas.Request?,
                        operations: [CanvasSizingOperation], responsive: Bool) throws -> CanvasReview {
        var plan = Self(asset: asset, current: current, original: original, artwork: artwork, responsive: responsive)
        if let request {
            try plan.canvas(request, baseline: asset.canvasEdit?.baseline ?? current.attributes)
        }
        for operation in operations { try plan.apply(operation) }
        return try plan.review()
    }

    private mutating func apply(_ operation: CanvasSizingOperation) throws {
        switch operation {
        case .canvasLock(let enabled):
            sizing.canvas = .init(enabled: enabled, ratio: enabled ? attributes.box?.ratio : nil)
        case .artworkLock(let enabled):
            sizing.artwork = .init(enabled: enabled, ratio: enabled ? artwork?.ratio : nil)
        case .canvasDimension(let axis, let value, let alignment):
            let box = try canvasBox(allowArtwork: true)
            if sizing.canvas.enabled && sizing.canvas.ratio == nil { sizing.canvas.ratio = box.ratio }
            let (width, height) = sizing.canvas.dimensions(value, axis: axis, in: box)
            var request = canvasState?.request ?? .init()
            request.mode = .crop
            request.aspect = .natural
            request.sizing = .common
            request.reference = .canvas
            request.width = width
            request.height = height
            let horizontal = Double(alignment.rawValue % 3) / 2
            let vertical = Double(alignment.rawValue / 3) / 2
            request.alignment = alignment
            request.x = box.x + (box.width - width) * horizontal + request.offsetX
            request.y = box.y + (box.height - height) * vertical + request.offsetY
            try canvas(request, baseline: attributes, manual: true)
        case .artworkDimension(let axis, let value):
            let base = try artworkBox()
            let box = transform.bounds(base)
            if sizing.artwork.enabled && sizing.artwork.ratio == nil { sizing.artwork.ratio = box.ratio }
            let (width, height) = sizing.artwork.dimensions(value, axis: axis, in: box)
            try resize(base, width: width, height: height)
        case .scale(let percent):
            let base = try artworkBox()
            let scale = percent / 100
            let width = base.width * scale
            try resize(base, width: width, height: width / transform.bounds(base).ratio)
        case .scaleBy(let percent):
            let base = try artworkBox()
            let box = transform.bounds(base)
            try resize(base, width: box.width * percent / 100, height: box.height * percent / 100)
        case .horizontalPosition(let x):
            let base = try artworkBox(), box = try canvasBox()
            transform.positionX += box.x + x - transform.bounds(base).x
        case .verticalPosition(let y):
            let base = try artworkBox(), box = try canvasBox()
            transform.positionY += box.y + y - transform.bounds(base).y
        case .alignment(let point):
            let base = try artworkBox(), box = try canvasBox()
            sizing.anchor = point
            transform.align(base, in: box, to: point)
        case .fitArtwork(let cover):
            let base = try artworkBox()
            let box = try canvasBox()
            let currentArtwork = transform.bounds(base)
            let padding = effectivePadding(for: box)
            let available = try padding.inset(box)
            let h = available.width / currentArtwork.width, v = available.height / currentArtwork.height
            let scale = cover ? max(h, v) : min(h, v)
            try resize(base, width: currentArtwork.width * scale, height: currentArtwork.height * scale)
            transform.align(base, in: available, to: sizing.anchor)
        case .fitCanvas, .square, .aspect:
            var request = canvasState?.request ?? .init()
            request.mode = operation == .fitCanvas ? .fit : .extend
            request.reference = operation == .fitCanvas ? .artwork : .canvas
            if case .aspect(let ratio) = operation { request.aspect = ratio }
            else { request.aspect = operation == .square ? .square : .natural }
            request.sizing = .individual
            if operation == .fitCanvas { _ = try artworkBox() }
            try canvas(request, baseline: attributes, recaptureRatio: true, keepPadding: operation != .fitCanvas)
        case .responsive:
            let box = try canvasBox()
            var request = canvasState?.request ?? .init()
            request.dimensionMode = .responsive
            let next = SVGCanvas.Attributes(viewBox: attributes.viewBox ?? box.viewBox)
            if next != attributes {
                canvasState = .init(baseline: canvasState?.baseline ?? attributes, request: request,
                                    resolvedPadding: canvasState?.resolvedPadding)
                attributes = next
            }
        case .resetCanvas:
            restoreViewport = true
            attributes = original
            canvasState = nil
            warnings = []
            requiresReview = false
            if sizing.canvas.enabled { sizing.canvas.ratio = attributes.box?.ratio }
        case .resetSize:
            transform.resetSize()
            if sizing.artwork.enabled { sizing.artwork.ratio = artwork?.ratio }
        case .resetPosition:
            transform.resetPosition()
        }
    }

    private func canvasBox(allowArtwork: Bool = false) throws -> SVGCanvas.Box {
        guard let box = attributes.box ?? (allowArtwork ? artwork : nil) else {
            throw SVGError.message("The canvas has no fixed dimensions. Set a viewBox in Advanced Canvas.")
        }
        return box
    }

    private func artworkBox() throws -> SVGCanvas.Box {
        guard let box = baseArtwork.box, box.isValid else {
            throw SVGError.message(baseArtwork.message ?? "The artwork has no measurable bounds.")
        }
        return box
    }

    private mutating func resize(_ baseline: SVGCanvas.Box, width: Double, height: Double) throws {
        guard SVGCanvas.Box(width: width, height: height).isValid else {
            throw SVGError.message("Enter positive, finite artwork dimensions.")
        }
        if !sizing.artwork.enabled, abs(width / height / transform.bounds(baseline).ratio - 1) > 0.000001 {
            warnings.append("Independent artwork dimensions change its proportions.")
        }
        transform.resize(baseline, width: width, height: height, anchor: sizing.anchor)
    }

    private func effectivePadding(for box: SVGCanvas.Box) -> SVGCanvas.Padding {
        guard let state = canvasState else { return .init() }
        let request = state.request
        let reference = request.mode == .fit || request.reference == .artwork
            ? artwork ?? box : state.baseline.box ?? box
        return state.resolvedPadding ?? request.padding.resolved(in: reference, units: request.units)
    }

    private mutating func canvas(_ request: SVGCanvas.Request, baseline: SVGCanvas.Attributes, manual: Bool = false,
                                 recaptureRatio: Bool = false, keepPadding: Bool = false) throws {
        let info = SVGCanvas.Info(attributes: attributes, preserveAspectRatio: current.preserveAspectRatio,
                                 hasInlineViewportSize: current.hasInlineViewportSize,
                                 viewportDependentGeometry: current.viewportDependentGeometry)
        var geometry = request
        if keepPadding { geometry.padding = .init() }
        let planned = try SVGCanvas.plan(geometry, current: info, baseline: baseline, original: original,
                                         artwork: .init(box: artwork, message: nil),
                                         prefersResponsive: responsive, manual: manual)
        if planned.attributes != attributes || (canvasState != nil && request != canvasState?.request) {
            if sizing.canvas.enabled && (recaptureRatio || !manual) { sizing.canvas.ratio = planned.box.ratio }
            let reference = request.mode == .fit || request.reference == .artwork ? artwork : baseline.box ?? artwork
            let padding = manual || keepPadding
                ? effectivePadding(for: planned.box)
                : reference.map { request.padding.resolved(in: $0, units: request.units) }
            canvasState = .init(baseline: canvasState?.baseline ?? baseline, request: request, resolvedPadding: padding)
        }
        attributes = planned.attributes
        warnings.removeAll { $0 == "The canvas may clip artwork." }
        warnings += planned.warnings.filter { !manual || $0 != "The canvas may clip artwork." }
        requiresReview = planned.requiresConfirmation && (!manual || current.viewportDependentGeometry || artwork == nil)
    }

    private func review() throws -> CanvasReview {
        let before = current
        let originalTransform = asset.artworkEdit ?? .init()
        let changedGeometry = attributes != before.attributes || transform != originalTransform ||
            (restoreViewport && current.preserveAspectRatio != asset.originalInspection.preserveAspectRatio)
        var warnings = Array(Set(warnings)).sorted()
        let beforeArtwork = baseArtwork.box.map(originalTransform.bounds)
        let distorted = beforeArtwork.flatMap { prior in artwork.map { abs($0.ratio / prior.ratio - 1) > 0.000001 } } ?? false
        if !distorted { warnings.removeAll { $0 == "Independent artwork dimensions change its proportions." } }
        var confirmation = requiresReview
        if changedGeometry, let box = attributes.box {
            if let artwork {
                guard artwork.isValid else { throw SVGError.message("The resulting artwork bounds are out of range.") }
                if !box.contains(artwork) {
                    warnings.append("The canvas clips artwork. Fit Artwork to Canvas or confirm clipping.")
                    confirmation = true
                }
            } else if attributes != before.attributes {
                warnings.append("Artwork containment could not be checked.")
                confirmation = true
            }
        }
        var data = try SVGArtwork.replacing(originalTransform, with: transform, in: asset.working)
        if restoreViewport { data = try SVGCanvas.restoringViewport(asset.originalInspection, in: data) }
        data = try SVGCanvas.replacing(attributes, in: data)
        let savedTransform = transform.isIdentity ? nil : transform
        let savedSizing = sizing == .init() ? nil : sizing
        let changed = changedGeometry || canvasState != asset.canvasEdit || savedSizing != asset.sizing
        let change = try changed ? CanvasFileChange(asset: asset, data: data, inspection: SVGDocument.inspect(data),
                                                     state: canvasState, artworkEdit: savedTransform, sizing: savedSizing) : nil
        return CanvasReview(asset: asset, current: before, artwork:
                                .init(box: baseArtwork.box.map(originalTransform.bounds), message: baseArtwork.message),
                            proposed: attributes, warnings: warnings, requiresConfirmation: confirmation,
                            error: nil, change: change, original: original, proposedArtwork: artwork, sizing: sizing)
    }
}
