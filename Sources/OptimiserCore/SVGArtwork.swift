import Foundation

/// Artwork edits are expressed in root SVG user units. The scale anchor and the
/// user's translation are stored separately so either edit can be reset.
public enum SVGArtwork {
    public enum Axis: Equatable, Sendable { case width, height }

    public struct RatioLock: Codable, Equatable, Sendable {
        public var enabled = true
        public var ratio: Double?
        public init(enabled: Bool = true, ratio: Double? = nil) {
            self.enabled = enabled
            self.ratio = ratio
        }

        public func dimensions(_ size: Double, axis: Axis, in box: SVGCanvas.Box) -> (Double, Double) {
            let captured = ratio.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? box.ratio
            switch axis {
            case .width: return (size, enabled ? size / captured : box.height)
            case .height: return (enabled ? size * captured : box.width, size)
            }
        }
    }

    public struct Sizing: Codable, Equatable, Sendable {
        public var canvas = RatioLock()
        public var artwork = RatioLock()
        public var anchor = SVGCanvas.Alignment.centre
        public init() {}
    }

    public struct Transform: Codable, Equatable, Sendable {
        public var scaleX = 1.0
        public var scaleY = 1.0
        public var scaleOffsetX = 0.0
        public var scaleOffsetY = 0.0
        public var positionX = 0.0
        public var positionY = 0.0

        public init() {}

        public var hasSizeEdit: Bool { scaleX != 1 || scaleY != 1 || scaleOffsetX != 0 || scaleOffsetY != 0 }
        public var hasPositionEdit: Bool { positionX != 0 || positionY != 0 }
        public var isIdentity: Bool { !hasSizeEdit && !hasPositionEdit }

        private var tx: Double { scaleOffsetX + positionX }
        private var ty: Double { scaleOffsetY + positionY }

        public func bounds(_ base: SVGCanvas.Box) -> SVGCanvas.Box {
            .init(x: base.x * scaleX + tx, y: base.y * scaleY + ty,
                  width: base.width * scaleX, height: base.height * scaleY)
        }

        public mutating func resize(_ base: SVGCanvas.Box, width: Double, height: Double,
                                    anchor: SVGCanvas.Alignment) {
            let current = bounds(base)
            if width != current.width {
                let fixed = current.x + current.width * anchor.horizontal
                scaleX = width / base.width
                scaleOffsetX = fixed - positionX - scaleX * base.x - width * anchor.horizontal
            }
            if height != current.height {
                let fixed = current.y + current.height * anchor.vertical
                scaleY = height / base.height
                scaleOffsetY = fixed - positionY - scaleY * base.y - height * anchor.vertical
            }
        }

        public mutating func resetSize() {
            scaleX = 1
            scaleY = 1
            scaleOffsetX = 0
            scaleOffsetY = 0
        }

        public mutating func resetPosition() {
            positionX = 0
            positionY = 0
        }

        public mutating func align(_ base: SVGCanvas.Box, in canvas: SVGCanvas.Box, to point: SVGCanvas.Alignment) {
            let box = bounds(base)
            positionX += canvas.x + (canvas.width - box.width) * point.horizontal - box.x
            positionY += canvas.y + (canvas.height - box.height) * point.vertical - box.y
        }

        var matrix: String {
            "matrix(" + [scaleX, 0, 0, scaleY, tx, ty].map(SVGCanvas.number).joined(separator: " ") + ")"
        }

        var isValid: Bool {
            [scaleX, scaleY, tx, ty].allSatisfy(\.isFinite) && scaleX > 0 && scaleY > 0
        }
    }

    /// Prefix the transform on the outermost painted branches. This preserves
    /// the hierarchy used by CSS, path selections and definitions.
    public static func replacing(_ previous: Transform, with next: Transform, in data: Data) throws -> Data {
        guard previous != next else { return data }
        guard previous.isValid, next.isValid else { throw SVGError.message("The artwork transform is out of range.") }
        let (document, root) = try SVGDocument.parse(data)
        let targets = children(root).filter { drawing.contains($0.localName ?? "") && $0.uri == root.uri }
        guard !targets.isEmpty else { throw SVGError.message("There is no supported artwork to transform.") }
        if !next.isIdentity { try checkSafety(document, root: root, targets: targets) }
        for node in targets {
            var original = node.attribute(forName: "transform")?.stringValue
            if !previous.isIdentity {
                if original == previous.matrix { original = nil }
                else if let value = original, value.hasPrefix(previous.matrix + " ") {
                    original = String(value.dropFirst(previous.matrix.count + 1))
                } else {
                    throw SVGError.message("The SVG source changed the artwork transform. Reset all edits to return to the import.")
                }
            }
            let updated = next.isIdentity ? original : next.matrix + (original.map { " " + $0 } ?? "")
            SVGDocument.set(node, "transform", updated)
        }
        let output = Data(document.xmlString(options: [.nodePreserveWhitespace, .nodePreserveCDATA, .nodePreservePrefixes]).utf8)
        guard output.count <= SVGDocument.maximumInputBytes else { throw SVGError.message("The edited SVG exceeds 16 MiB.") }
        return output
    }

    private static let drawing: Set<String> = [
        "g", "a", "svg", "path", "rect", "circle", "ellipse", "line", "polygon", "polyline", "image", "use", "text"
    ]
    private static let definitions: Set<String> = [
        "defs", "title", "desc", "metadata", "style", "symbol", "linearGradient", "radialGradient", "clipPath",
        "mask", "filter", "pattern", "marker", "view"
    ]
    private static let unsupported: Set<String> = [
        "script", "switch", "foreignObject", "animate", "animateMotion", "animateTransform", "animateColor", "set", "discard"
    ]
    private static let transformCSS = #"(?i)\\|\[\s*(?:[^\]]*\|)?transform\b|(?:^|[;{])\s*(?:transform(?:-origin|-box)?|translate|scale|rotate|offset-[\w-]+|animation[\w-]*|transition[\w-]*|vector-effect|clip)\s*:"#
    private static let rootEffects = #"(?i)\b(?:mask(?:-[\w-]+)?|clip(?:-path)?|filter|overflow|vector-effect)\s*:"#

    private static func checkSafety(_ document: XMLDocument, root: XMLElement, targets: [XMLElement]) throws {
        guard document.children?.contains(where: { $0.kind == .processingInstruction }) != true,
              children(root).allSatisfy({ $0.uri != root.uri || drawing.contains($0.localName ?? "") || definitions.contains($0.localName ?? "") }) else {
            throw SVGError.message("Document-level instructions or unsupported SVG elements prevent safe artwork transforms.")
        }
        let rootStyle = root.attribute(forName: "style")?.stringValue ?? ""
        guard ["clip", "clip-path", "mask", "filter", "vector-effect"].allSatisfy({ root.attribute(forName: $0) == nil }),
              rootStyle.range(of: rootEffects, options: .regularExpression) == nil else {
            throw SVGError.message("Effects on the SVG root can change the artwork independently of its transform.")
        }
        let transformedIDs = Set(targets.compactMap { $0.attribute(forName: "id")?.stringValue })
        var pending = [root]
        while let node = pending.popLast() {
            let kind = node.localName ?? ""
            let style = node.attribute(forName: "style")?.stringValue ?? ""
            let sheet = kind == "style" ? node.stringValue ?? "" : ""
            guard !unsupported.contains(kind),
                  !(node.attributes ?? []).contains(where: { ($0.localName ?? "").lowercased().hasPrefix("on") }),
                  style.range(of: transformCSS, options: .regularExpression) == nil,
                  sheet.range(of: transformCSS, options: .regularExpression) == nil,
                  sheet.range(of: rootEffects, options: .regularExpression) == nil,
                  node.attribute(forName: "vector-effect")?.stringValue != "non-scaling-stroke" else {
                throw SVGError.message("CSS transforms, animation, scripting or viewport effects prevent a safe artwork transform.")
            }
            if kind != "a", let reference = node.attributes?.first(where: { $0.localName == "href" })?.stringValue,
               reference.hasPrefix("#"), transformedIDs.contains(String(reference.dropFirst())) {
                throw SVGError.message("A reference points to artwork that would also be transformed. Its appearance cannot be preserved safely.")
            }
            pending.append(contentsOf: children(node))
        }
    }

    private static func children(_ node: XMLElement) -> [XMLElement] {
        (node.children ?? []).compactMap { $0 as? XMLElement }
    }
}
