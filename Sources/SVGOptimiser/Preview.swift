import AppKit
import OptimiserCore
import SwiftUI
import WebKit

struct Checkerboard: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { context, size in
            let length: CGFloat = 12
            let base = scheme == .dark ? Color(white: 0.18) : Color(white: 0.96)
            let alternate = scheme == .dark ? Color(white: 0.21) : Color(white: 0.91)
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(base))
            var tiles = Path()
            for row in 0..<Int(ceil(size.height / length)) {
                for column in 0..<Int(ceil(size.width / length)) where (row + column).isMultiple(of: 2) {
                    tiles.addRect(CGRect(x: CGFloat(column) * length, y: CGFloat(row) * length, width: length, height: length))
                }
            }
            context.fill(tiles, with: .color(alternate))
        }
        .accessibilityHidden(true)
    }
}

struct RestrictedImage: NSViewRepresentable {
    let data: Data

    final class Coordinator: NSObject, WKNavigationDelegate {
        var active: Data?

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            let allowed = action.targetFrame?.isMainFrame == true && action.request.url?.absoluteString == "about:blank"
            decisionHandler(allowed ? .allow : .cancel)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.underPageBackgroundColor = .clear
        view.setValue(false, forKey: "drawsBackground")
        view.setAccessibilityHidden(true)
        view.allowsMagnification = false
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        guard data != context.coordinator.active else { return }
        context.coordinator.active = data
        let uri = "data:image/svg+xml;base64," + data.base64EncodedString()
        // The imported SVG is an inert image in a no-script, no-network, about:blank document.
        // The image never receives a local base URL or document access.
        let html = """
        <!doctype html><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
        <style>html,body{margin:0;width:100%;height:100%;overflow:hidden}img{display:block;width:100%;height:100%;object-fit:contain}</style>
        <img alt="" draggable="false" src="\(uri)">
        """
        view.loadHTMLString(html, baseURL: nil)
    }
}

@MainActor
private enum ThumbnailCache {
    static let images: NSCache<NSString, NSImage> = {
        let images = NSCache<NSString, NSImage>()
        images.countLimit = 180
        images.totalCostLimit = 70 * 1024 * 1024
        return images
    }()
}

struct SVGPreview: View {
    let data: Data?
    let assetName: String
    var thumbnail = false
    var background = "Checkerboard"
    var transparent = false
    @State private var prepared: Data?
    @State private var nativeImage: NSImage?
    @State private var failed = false

    static func clearCache() { ThumbnailCache.images.removeAllObjects() }

    var body: some View {
        ZStack {
            if !transparent {
                switch background {
                case "White": Color.white
                case "Black": Color.black
                default: Checkerboard()
                }
            }
            if let nativeImage {
                Image(nsImage: nativeImage).resizable().interpolation(.high).scaledToFit()
                    .padding(thumbnail ? 16 : 0)
            } else if let prepared {
                RestrictedImage(data: prepared).padding(thumbnail ? 16 : 0).allowsHitTesting(false)
            } else if failed || data == nil {
                VStack(spacing: 6) {
                    Image(systemName: failed ? "exclamationmark.triangle" : "viewfinder")
                        .font(.system(size: thumbnail ? 18 : 28, weight: .light))
                    if !thumbnail { Text(failed ? "Preview unavailable" : "Optimisation pending").font(.callout) }
                }
                .foregroundStyle(.secondary)
                .padding(10)
            } else { ProgressView().controlSize(.mini) }
        }
        .accessibilityLabel("Preview of \(assetName)")
        .task(id: data) {
            prepared = nil
            nativeImage = nil
            failed = false
            guard let data else { return }
            let result = await Task.detached(priority: .utility) {
                let inspection = try? SVGDocument.inspect(data)
                let useNative = inspection.map { !$0.requiresWebPreview && $0.references.isEmpty } ?? false
                return (try? SVGDocument.previewBytes(data), useNative, thumbnail ? SVGAsset.digest(data) : "")
            }.value
            guard !Task.isCancelled else { return }
            guard let bytes = result.0 else { failed = true; return }
            if thumbnail, result.1 {
                let key = result.2 as NSString
                if let cached = ThumbnailCache.images.object(forKey: key) { nativeImage = cached; return }
                if let image = NSImage(data: bytes), image.isValid, image.size.width > 0, image.size.height > 0,
                   image.size.width < 16_384, image.size.height < 16_384 {
                    let canvas: CGFloat = 256
                    let scale = min(canvas / image.size.width, canvas / image.size.height)
                    let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
                    let raster = NSImage(size: size, flipped: false) { rect in
                        image.draw(in: rect)
                        return true
                    }
                    ThumbnailCache.images.setObject(raster, forKey: key, cost: bytes.count + 256 * 256 * 4)
                    nativeImage = raster
                    return
                }
            }
            prepared = bytes
        }
    }
}
