import AppKit
import Observation
import OptimiserCore
import SwiftUI
import WebKit

struct PathElement: Decodable, Identifiable, Equatable {
    typealias Property = SVGElementEditing.Property

    struct Value: Decodable, Equatable {
        let value: String
        let raw: String
        let origin: String
        let hex: String?
        let kind: String

        var display: String {
            if kind == "reference" { return raw.isEmpty ? value : raw }
            if kind == "currentColor" { return "currentColor" }
            return hex ?? value
        }

        var label: String {
            if kind == "reference" { return "Paint server · " + display }
            if origin.contains("CSS variable"), !raw.isEmpty { return raw + " → " + display }
            return display
        }
    }

    let id: String
    let parent: String?
    let type: String
    let name: String
    let visible: Bool
    let classes: [String]
    private let properties: [String: Value]

    subscript(_ property: Property) -> Value? { properties[property.rawValue] }

    var kind: String {
        switch type {
        case "g": "Group"
        case "rect": "Rectangle"
        case "polyline": "Polyline"
        default: type.capitalized
        }
    }

    var title: String { name.isEmpty ? kind : name }
}

@MainActor @Observable
final class PathEditorState {
    var elements: [PathElement] = []
    var palette: [PalettePaint] = []
    var selection: Set<String> = []
    var data: Data?
    var error: String?
    var zoom = 1.0
    var fit = 0

    func select(_ id: String?, extending: Bool) {
        guard let id else { selection.removeAll(); return }
        if extending { selection.formSymmetricDifference([id]) }
        else { selection = [id] }
    }

    func show(_ elements: [PathElement], for data: Data) {
        self.elements = elements
        palette = PalettePaint.colours(in: elements)
        selection.formIntersection(elements.map(\.id))
        self.data = data
        error = nil
    }
}

struct PathEditorPreview: NSViewRepresentable {
    let source: Data
    let editor: PathEditorState
    let selection: Set<String>
    let zoom: Double
    let fit: Int

    func makeCoordinator() -> Coordinator { Coordinator(editor) }

    func makeNSView(context: Context) -> WKWebView {
        context.coordinator.makeView()
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        context.coordinator.update(source, selection: selection, zoom: zoom, fit: fit)
    }

    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.loadTask?.cancel()
        view.configuration.userContentController.removeScriptMessageHandler(forName: "pathSelection", contentWorld: Coordinator.world)
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        static let world = WKContentWorld.world(name: "Distil.PathEditor")

        private let editor: PathEditorState
        private weak var view: WKWebView?
        private var ready = false
        private var pending: Data?
        private var displayed: Data?
        private var revision = ""
        private var selection: Set<String> = []
        private var zoom = 1.0
        private var fit = 0
        private var appliedFit = 0
        var loadTask: Task<Void, Never>?

        init(_ editor: PathEditorState) { self.editor = editor }

        func makeView() -> WKWebView {
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            configuration.defaultWebpagePreferences.allowsContentJavaScript = false
            configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
            let scripts = configuration.userContentController
            scripts.addUserScript(WKUserScript(source: PathEditorScript.bridge, injectionTime: .atDocumentEnd,
                                               forMainFrameOnly: true, in: Self.world))
            scripts.add(self, contentWorld: Self.world, name: "pathSelection")
            let web = WKWebView(frame: .zero, configuration: configuration)
            view = web
            web.navigationDelegate = self
            web.underPageBackgroundColor = .clear
            web.setValue(false, forKey: "drawsBackground")
            web.setAccessibilityHidden(true)
            web.allowsMagnification = false
            web.loadHTMLString(PathEditorScript.page, baseURL: nil)
            return web
        }

        func update(_ data: Data, selection: Set<String>, zoom: Double, fit: Int) {
            let appearanceChanged = self.selection != selection || self.zoom != zoom || self.fit != fit
            self.selection = selection
            self.zoom = zoom
            self.fit = fit
            if pending != data {
                pending = data
                load()
            } else if appearanceChanged, pending == displayed {
                applyAppearance()
            }
        }

        func artworkBounds(in data: Data, viewBox: SVGCanvas.Box?) async throws -> SVGCanvas.Artwork {
            let deadline = ContinuousClock.now + .seconds(5)
            while !ready {
                guard ContinuousClock.now < deadline else { throw SVGError.message("The SVG bounds renderer did not start.") }
                try await Task.sleep(for: .milliseconds(20))
            }
            guard let view else { throw SVGError.message("The SVG bounds renderer closed.") }
            let source = try await Task.detached(priority: .userInitiated) {
                var input = data
                if let box = viewBox {
                    let attrs = SVGCanvas.Attributes(viewBox: box.viewBox, width: SVGCanvas.number(box.width),
                                                     height: SVGCanvas.number(box.height))
                    input = try SVGCanvas.replacing(attrs, in: data)
                }
                return String(decoding: try SVGDocument.previewBytes(input), as: UTF8.self)
            }.value
            try Task.checkCancellation()
            let result = try await view.callAsyncJavaScript(
                "return distilPaths.measure(source);", arguments: ["source": source], in: nil, contentWorld: Self.world
            )
            guard let json = result as? String else { throw SVGError.message("Artwork bounds are unavailable.") }
            return try JSONDecoder().decode(SVGCanvas.Artwork.self, from: Data(json.utf8))
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            let allowed = !ready && action.targetFrame?.isMainFrame == true && action.request.url?.absoluteString == "about:blank"
            decisionHandler(allowed ? .allow : .cancel)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            ready = true
            load()
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            ready = false
            loadTask?.cancel()
            revision = ""
            editor.data = nil
            editor.error = "The editing preview closed. Reopen Edit to try again."
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, pending == displayed, displayed != nil,
                  let event = message.body as? [String: Any], event["token"] as? String == revision,
                  let id = event["id"] as? String, let additive = event["additive"] as? Bool,
                  id.isEmpty || editor.elements.contains(where: { $0.id == id }) else { return }
            editor.select(id.isEmpty ? nil : id, extending: additive)
        }

        private func load() {
            guard ready, let data = pending, let view else { return }
            loadTask?.cancel()
            let token = UUID().uuidString
            revision = token
            loadTask = Task {
                do {
                    let source = try await Task.detached(priority: .userInitiated) {
                        String(decoding: try SVGDocument.previewBytes(data), as: UTF8.self)
                    }.value
                    try Task.checkCancellation()
                    let payload = try await view.callAsyncJavaScript(
                        "return distilPaths.load(source, revision);", arguments: ["source": source, "revision": token],
                        in: nil, contentWorld: Self.world
                    )
                    try Task.checkCancellation()
                    guard revision == token, let json = payload as? String else { return }
                    let elements = try JSONDecoder().decode([PathElement].self, from: Data(json.utf8))
                    displayed = data
                    editor.show(elements, for: data)
                    selection = editor.selection
                    applyAppearance()
                } catch is CancellationError {
                } catch {
                    guard revision == token else { return }
                    editor.data = nil
                    editor.error = "The editing preview could not read this SVG."
                }
            }
        }

        private func applyAppearance() {
            guard let view, ready else { return }
            let reset = appliedFit != fit
            appliedFit = fit
            view.callAsyncJavaScript("distilPaths.update(ids, zoom, reset);",
                arguments: ["ids": Array(selection), "zoom": zoom, "reset": reset], in: nil, in: Self.world, completionHandler: nil)
        }
    }
}
