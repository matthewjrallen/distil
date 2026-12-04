import OptimiserCore
import SwiftUI

struct CanvasComparison: View {
    enum Edge: CaseIterable, Equatable, Identifiable {
        case left, top, right, bottom
        var id: Self { self }
        var name: String { String(describing: self).capitalized }
    }

    private struct ImageInput: Equatable {
        let before: Data
        let after: Data
        let beforeBox: SVGCanvas.Box?
        let afterBox: SVGCanvas.Box?
    }

    let review: CanvasReview
    let compare: Bool
    let guides: Bool
    let showsArtwork: Bool
    let centres: Bool
    var showsPadding = false
    var showsPosition = false
    let zoom: Double
    @Binding var pan: CGSize
    let resize: ((Edge, Double) -> Void)?
    @State private var rendered: ImageInput?
    @GestureState private var panPreview = CGSize.zero

    private var imageInput: ImageInput {
        ImageInput(before: review.asset.working, after: review.change?.data ?? review.asset.working,
                   beforeBox: review.current?.attributes.box, afterBox: review.proposed?.box)
    }

    var body: some View {
        Group {
            if compare {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 0) { before.frame(minWidth: 194); Divider(); after.frame(minWidth: 194) }
                    VStack(spacing: 0) { before; Divider(); after }
                }
            } else { after }
        }
        .task(id: imageInput) {
            let input = imageInput
            let next = await Task.detached(priority: .utility) {
                ImageInput(before: normalised(input.before, box: input.beforeBox),
                           after: normalised(input.after, box: input.afterBox),
                           beforeBox: input.beforeBox, afterBox: input.afterBox)
            }.value
            guard !Task.isCancelled else { return }
            rendered = next
        }
    }

    private var before: some View {
        panel(title: "Before", data: rendered?.before ?? imageInput.before, box: imageInput.beforeBox, allowingResize: false)
    }

    private var after: some View {
        panel(title: "After", data: rendered?.after ?? imageInput.after, box: imageInput.afterBox, allowingResize: true)
    }

    private func panel(title: String, data: Data, box: SVGCanvas.Box?, allowingResize: Bool) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).fontWeight(.medium)
                Spacer()
                Text(box.map(Self.dimensions) ?? "Viewport unknown").monospacedDigit()
            }.font(.caption).padding(.horizontal, 10).padding(.vertical, 6).background(.bar)
            GeometryReader { geometry in
                if let box {
                    artwork(data, box: box, size: geometry.size, allowingResize: allowingResize)
                } else {
                    SVGPreview(data: data, assetName: review.asset.name, transparent: true)
                        .padding(18).background(Checkerboard())
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func artwork(_ data: Data, box: SVGCanvas.Box, size: CGSize, allowingResize: Bool) -> some View {
        let current = imageInput.beforeBox
        let proposed = imageInput.afterBox
        let art = allowingResize ? review.proposedArtwork : review.artwork.box
        let world = [current, proposed, review.artwork.box, review.proposedArtwork].compactMap { $0 }.reduce(box) { $0.union($1) }
        let translation = CGSize(width: pan.width + panPreview.width, height: pan.height + panPreview.height)
        let transform = Projection(world: world.isValid ? world : box, size: size, zoom: zoom, pan: translation)
        let area = transform.rect(box)
        return ZStack(alignment: .topLeading) {
            Checkerboard()
            SVGPreview(data: data, assetName: review.asset.name, transparent: true)
                .frame(width: max(0, area.width), height: max(0, area.height))
                .clipped().position(x: area.midX, y: area.midY).allowsHitTesting(false)
            Canvas { context, _ in
                if guides {
                    if let current { outline(transform.rect(current), in: context, color: .secondary, dash: [3, 3]) }
                    if let proposed { outline(transform.rect(proposed), in: context, color: .accentColor, dash: [6, 3]) }
                }
                if showsPadding, let art {
                    let painted = area.intersection(transform.rect(art))
                    var padding = Path(area)
                    if !painted.isNull { padding.addRect(painted) }
                    context.fill(padding, with: .color(.accentColor.opacity(0.14)), style: FillStyle(eoFill: true))
                }
                if showsArtwork, let art { outline(transform.rect(art), in: context, color: .orange, dash: [2, 3]) }
                if showsPosition, let art {
                    let frame = transform.rect(art)
                    let alignment = (allowingResize ? review.sizing : review.asset.sizing)?.anchor ?? .centre
                    let anchor = CGPoint(x: frame.minX + frame.width * CGFloat(alignment.rawValue % 3) / 2,
                                         y: frame.minY + frame.height * CGFloat(alignment.rawValue / 3) / 2)
                    var offset = Path()
                    offset.move(to: CGPoint(x: area.minX, y: area.minY))
                    offset.addLine(to: CGPoint(x: frame.minX, y: area.minY))
                    offset.addLine(to: CGPoint(x: frame.minX, y: frame.minY))
                    context.stroke(offset, with: .color(.orange.opacity(0.75)), style: StrokeStyle(dash: [3, 3]))
                    context.fill(Path(ellipseIn: CGRect(x: anchor.x - 3, y: anchor.y - 3, width: 6, height: 6)),
                                 with: .color(.orange))
                }
                if centres {
                    let bounds = transform.rect(proposed ?? box)
                    var path = Path()
                    path.move(to: CGPoint(x: bounds.midX, y: bounds.minY))
                    path.addLine(to: CGPoint(x: bounds.midX, y: bounds.maxY))
                    path.move(to: CGPoint(x: bounds.minX, y: bounds.midY))
                    path.addLine(to: CGPoint(x: bounds.maxX, y: bounds.midY))
                    context.stroke(path, with: .color(.accentColor.opacity(0.55)), style: StrokeStyle(lineWidth: 1, dash: [4, 5]))
                }
            }.allowsHitTesting(false)
        }
        .contentShape(.rect)
        .gesture(DragGesture()
            .updating($panPreview) { drag, state, _ in state = drag.translation }
            .onEnded { drag in
                pan.width += drag.translation.width
                pan.height += drag.translation.height
            })
        .overlay(alignment: .topLeading) {
            if allowingResize, guides, let resize {
                ForEach(Edge.allCases) { edge in
                    let position = handle(edge, in: area)
                    Circle().fill(.background).overlay { Circle().strokeBorder(Color.accentColor, lineWidth: 1.5) }
                        .frame(width: 9, height: 9)
                        .frame(width: 21, height: 21).contentShape(.rect)
                        .position(position)
                        .help("Drag \(edge.name.lowercased()) canvas edge")
                        .accessibilityLabel("\(edge.name) canvas edge")
                        .gesture(DragGesture().onEnded { drag in
                            let delta = edge == .left || edge == .right ? drag.translation.width : drag.translation.height
                            resize(edge, delta / transform.scale)
                        })
                }
            }
        }
        .clipped()
    }

    private func handle(_ edge: Edge, in rect: CGRect) -> CGPoint {
        switch edge {
        case .left: CGPoint(x: rect.minX, y: rect.midY)
        case .top: CGPoint(x: rect.midX, y: rect.minY)
        case .right: CGPoint(x: rect.maxX, y: rect.midY)
        case .bottom: CGPoint(x: rect.midX, y: rect.maxY)
        }
    }

    private func outline(_ rect: CGRect, in context: GraphicsContext, color: Color, dash: [CGFloat]) {
        context.stroke(Path(rect), with: .color(color.opacity(0.85)), style: StrokeStyle(lineWidth: 1.25, dash: dash))
    }

    nonisolated private func normalised(_ data: Data, box: SVGCanvas.Box?) -> Data {
        guard let box else { return data }
        let attrs = SVGCanvas.Attributes(viewBox: box.viewBox, width: SVGCanvas.number(box.width), height: SVGCanvas.number(box.height))
        return (try? SVGCanvas.replacing(attrs, in: data)) ?? data
    }

    struct Projection {
        let world: SVGCanvas.Box
        let size: CGSize
        let zoom: Double
        let pan: CGSize

        var scale: Double {
            let horizontal = max(1, size.width - 28) / world.width
            let vertical = max(1, size.height - 28) / world.height
            let fitted = min(horizontal, vertical) * zoom
            return fitted.isFinite && fitted > 0 ? fitted : 1
        }

        func rect(_ box: SVGCanvas.Box) -> CGRect {
            CGRect(x: size.width / 2 + pan.width + ((box.x - world.x) - world.width / 2) * scale,
                   y: size.height / 2 + pan.height + ((box.y - world.y) - world.height / 2) * scale,
                   width: box.width * scale, height: box.height * scale)
        }
    }

    static func dimensions(_ box: SVGCanvas.Box) -> String {
        let style = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...3))
        return "\(box.width.formatted(style)) × \(box.height.formatted(style))"
    }
}
