import OptimiserCore
import SwiftUI

struct CanvasSizingControls: View {
    enum Field: String, CaseIterable {
        case canvasWidth, canvasHeight, artworkWidth, artworkHeight, scale, x, y

        var label: String {
            switch self {
            case .canvasWidth: "Canvas width"
            case .canvasHeight: "Canvas height"
            case .artworkWidth: "Artwork width"
            case .artworkHeight: "Artwork height"
            case .scale: "Artwork scale"
            case .x: "Horizontal position"
            case .y: "Vertical position"
            }
        }

        var acceptsSigned: Bool { self == .x || self == .y }

        func operation(_ value: Double, canvasAlignment: SVGCanvas.Alignment) -> CanvasSizingOperation {
            switch self {
            case .canvasWidth: .canvasDimension(.width, value, canvasAlignment)
            case .canvasHeight: .canvasDimension(.height, value, canvasAlignment)
            case .artworkWidth: .artworkDimension(.width, value)
            case .artworkHeight: .artworkDimension(.height, value)
            case .scale: .scale(value)
            case .x: .horizontalPosition(value)
            case .y: .verticalPosition(value)
            }
        }
    }

    let review: [CanvasReview]
    let active: CanvasReview?
    let assets: [SVGAsset]
    let canvasAlignment: SVGCanvas.Alignment
    let operation: (CanvasSizingOperation) -> Void
    let removeLastField: (Field) -> Void
    @Binding var invalid: Set<Field>
    @FocusState private var focused: Field?
    @State private var text: [Field: String] = [:]

    var body: some View {
        canvas
        Divider()
        artwork
    }

    private var canvas: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Canvas").font(.headline)
            LabeledContent("Original size", value: active?.original?.box.map(CanvasComparison.dimensions) ?? "Unavailable")
            LabeledContent("Current size", value: summary(review.map { $0.proposed?.box.map(CanvasComparison.dimensions) }))
            LabeledContent("Aspect ratio", value: summary(review.map { ratio($0.proposed?.box) }))
            HStack {
                field(.canvasWidth, title: "Width", values: review.map { $0.proposed?.box?.width })
                field(.canvasHeight, title: "Height", values: review.map { $0.proposed?.box?.height })
            }
            lock(canvas: true)
            Menu("Aspect Ratio Presets") {
                ForEach(SVGCanvas.Aspect.allCases.filter { $0 != .natural && $0 != .custom }) { ratio in
                    Button(ratio.rawValue) { operation(.aspect(ratio)) }
                }
            }
            Button("Reset Canvas") { operation(.resetCanvas) }
                .disabled(!assets.contains { WorkspaceModel.Reset.canvas.applies(to: $0) } &&
                          !review.contains { $0.change?.state != nil })
        }.font(.caption)
    }

    private var artwork: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Artwork").font(.headline)
            LabeledContent("Original size", value: active?.originalArtwork?.box.map(CanvasComparison.dimensions) ?? "Unavailable")
            LabeledContent("Current size", value: summary(review.map { $0.proposedArtwork.map(CanvasComparison.dimensions) }))
            LabeledContent("Aspect ratio", value: summary(review.map { ratio($0.proposedArtwork) }))
            if let message = active?.originalArtwork?.message, active?.originalArtwork?.box == nil,
               message != active?.artwork.message {
                Text(message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                field(.artworkWidth, title: "Width", values: review.map { $0.proposedArtwork?.width })
                field(.artworkHeight, title: "Height", values: review.map { $0.proposedArtwork?.height })
            }.disabled(!canMeasure)
            lock(canvas: false)
            if effectiveLock(canvas: false) == false {
                Text("Independent dimensions can distort artwork.").foregroundStyle(.orange)
            }
            field(.scale, title: "Scale · width", unit: "%", values: review.map { row in
                guard row.proposedArtwork != nil else { return nil }
                return ((row.change != nil ? row.change?.artworkEdit : row.asset.artworkEdit)?.scaleX ?? 1) * 100
            }).disabled(!canMeasure)
            HStack {
                field(.x, title: "Horizontal position", values: positions(horizontal: true))
                field(.y, title: "Vertical position", values: positions(horizontal: false))
            }.disabled(!canMeasure || review.contains { $0.proposed?.box == nil })
            HStack {
                AlignmentGrid(selection: common(review.map { $0.sizing?.anchor ?? .centre })) {
                    operation(.alignment($0))
                }.disabled(!canMeasure || review.contains { $0.proposed?.box == nil })
                    .accessibilityLabel("Artwork alignment and resize anchor")
                VStack(alignment: .leading, spacing: 4) {
                    Button("Reset Artwork Size") { operation(.resetSize) }
                        .disabled(!canReset(\.hasSizeEdit))
                    Button("Reset Artwork Position") { operation(.resetPosition) }
                        .disabled(!canReset(\.hasPositionEdit))
                }
            }
        }.font(.caption)
    }

    private var canMeasure: Bool {
        review.count == assets.count && !review.isEmpty && review.allSatisfy {
            $0.proposedArtwork != nil || $0.artwork.box != nil
        }
    }

    private func canReset(_ property: KeyPath<SVGArtwork.Transform, Bool>) -> Bool {
        assets.contains { $0.artworkEdit?[keyPath: property] == true } ||
            review.contains { $0.change?.artworkEdit?[keyPath: property] == true }
    }

    private func positions(horizontal: Bool) -> [Double?] {
        review.map {
            guard let box = $0.proposed?.box, let art = $0.proposedArtwork else { return nil }
            return horizontal ? art.x - box.x : art.y - box.y
        }
    }

    private func lock(canvas: Bool) -> some View {
        let value = effectiveLock(canvas: canvas)
        return Toggle(isOn: Binding(get: { value ?? false }, set: {
            operation(canvas ? .canvasLock($0) : .artworkLock($0))
        })) {
            Text(value == nil ? "Maintain aspect ratio · Mixed" : "Maintain aspect ratio")
        }.toggleStyle(.checkbox).accessibilityLabel(canvas ? "Maintain canvas aspect ratio" : "Maintain artwork aspect ratio")
    }

    private func effectiveLock(canvas: Bool) -> Bool? {
        let settings = review.isEmpty ? assets.compactMap { $0.sizing ?? .init() }
            : review.map { $0.sizing ?? $0.asset.sizing ?? .init() }
        return common(settings.map { canvas ? $0.canvas.enabled : $0.artwork.enabled }) ?? (settings.isEmpty ? true : nil)
    }

    private func field(_ field: Field, title: String, unit: String = "units", values: [Double?]) -> some View {
        let actual: Double? = common(values) ?? nil
        let current = actual.map { $0.formatted(.number.grouping(.never).precision(.fractionLength(0...6))) } ?? ""
        let placeholder = actual == nil && Set(values).count > 1 ? "Mixed" : "—"
        return VStack(alignment: .leading, spacing: 2) {
            Text(title).foregroundStyle(.secondary)
            HStack(spacing: 4) {
                TextField(placeholder, text: Binding(get: {
                    focused == field ? text[field] ?? current : current
                }, set: {
                    text[field] = $0
                    let input = $0.trimmingCharacters(in: .whitespacesAndNewlines)
                    if input.isEmpty {
                        invalid.remove(field)
                        removeLastField(field)
                    } else if let value = Double(input) ?? (try? Double(input, format: .number)),
                              value.isFinite, field.acceptsSigned || value > 0 {
                        invalid.remove(field)
                        operation(field.operation(value, canvasAlignment: canvasAlignment))
                    } else {
                        invalid.insert(field)
                    }
                })).labelsHidden().textFieldStyle(.roundedBorder).focused($focused, equals: field)
                    .accessibilityLabel(field.label + (unit == "%" ? " in percent" : " in SVG user units"))
                    .help(field.acceptsSigned ? "Distance from the canvas origin in SVG user units" : field.label)
                Text(unit).foregroundStyle(.secondary).accessibilityHidden(true)
            }
        }.onChange(of: focused) { old, _ in
            if old == field, !invalid.contains(field) { text[field] = nil }
        }
    }

    private func ratio(_ box: SVGCanvas.Box?) -> String? {
        box.map { $0.ratio.formatted(.number.precision(.fractionLength(0...4))) + ":1" }
    }

    private func summary(_ values: [String?]) -> String {
        if Set(values).count > 1 { return "Mixed" }
        return (values.first ?? nil) ?? "Unavailable"
    }

    private func common<T: Equatable>(_ values: [T]) -> T? {
        guard let first = values.first, values.allSatisfy({ $0 == first }) else { return nil }
        return first
    }
}

struct AlignmentGrid: View {
    let selection: SVGCanvas.Alignment?
    let select: (SVGCanvas.Alignment) -> Void

    var body: some View {
        Grid(horizontalSpacing: 3, verticalSpacing: 3) {
            ForEach(0..<3) { row in
                GridRow {
                    ForEach(Array(SVGCanvas.Alignment.allCases.dropFirst(row * 3).prefix(3))) { point in
                        Button { select(point) } label: {
                            Image(systemName: selection == point ? "circle.inset.filled" : "circle")
                                .font(.system(size: 9)).frame(width: 19, height: 19)
                                .background(.quaternary, in: .rect(cornerRadius: 4))
                        }.buttonStyle(.plain).help(point.name).accessibilityLabel(point.name)
                            .accessibilityAddTraits(selection == point ? .isSelected : [])
                    }
                }
            }
        }
    }
}
