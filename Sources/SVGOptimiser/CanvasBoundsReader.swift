import OptimiserCore
import WebKit

@MainActor
final class CanvasBoundsReader {
    private var renderer: (PathEditorPreview.Coordinator, WKWebView)?

    func measure(_ asset: SVGAsset, baseline: SVGCanvas.Attributes, source: Data? = nil) async throws -> SVGCanvas.Artwork {
        if !asset.inspection.references.isEmpty {
            return .init(message: "External resources are blocked in the preview. Automatic artwork fitting is unavailable.")
        }
        if renderer == nil {
            let coordinator = PathEditorPreview.Coordinator(PathEditorState())
            let view = coordinator.makeView()
            view.frame.size = CGSize(width: 480, height: 360)
            renderer = (coordinator, view)
        }
        guard let (coordinator, _) = renderer else { throw SVGError.message("The SVG bounds renderer could not start.") }
        return try await coordinator.artworkBounds(in: source ?? asset.working, viewBox: baseline.box)
    }

    func close() {
        if let (coordinator, view) = renderer { PathEditorPreview.dismantleNSView(view, coordinator: coordinator) }
        renderer = nil
    }
}
