import Foundation

public enum SVGCanvas {
    public struct Box: Codable, Equatable, Sendable {
        public var x: Double
        public var y: Double
        public var width: Double
        public var height: Double

        public init(x: Double = 0, y: Double = 0, width: Double, height: Double) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }

        public var maxX: Double { x + width }
        public var maxY: Double { y + height }
        public var ratio: Double { width / height }
        public var isValid: Bool {
            [x, y, width, height, maxX, maxY, ratio].allSatisfy(\.isFinite) &&
                width > 0 && height > 0 && ratio > 0 && maxX > x && maxY > y
        }

        public var viewBox: String { [x, y, width, height].map(SVGCanvas.number).joined(separator: " ") }

        public func union(_ other: Self) -> Self {
            let left = min(x, other.x), top = min(y, other.y)
            return Self(x: left, y: top, width: max(maxX, other.maxX) - left, height: max(maxY, other.maxY) - top)
        }

        public func contains(_ other: Self) -> Bool {
            let magnitude = max(abs(x), abs(y), abs(maxX), abs(maxY), abs(other.x), abs(other.y),
                                abs(other.maxX), abs(other.maxY))
            let epsilon = magnitude.ulp * 8
            return x <= other.x + epsilon && y <= other.y + epsilon &&
                maxX >= other.maxX - epsilon && maxY >= other.maxY - epsilon
        }
    }

    public struct Attributes: Codable, Equatable, Sendable {
        public var viewBox: String?
        public var width: String?
        public var height: String?

        public init(viewBox: String? = nil, width: String? = nil, height: String? = nil) {
            self.viewBox = viewBox
            self.width = width
            self.height = height
        }

        public var explicitBox: Box? {
            guard let viewBox else { return nil }
            let parts = viewBox.split { $0.isWhitespace || $0 == "," }
            let values = parts.compactMap { Double($0) }
            guard parts.count == 4, values.count == 4 else { return nil }
            let box = Box(x: values[0], y: values[1], width: values[2], height: values[3])
            return box.isValid ? box : nil
        }

        public var box: Box? {
            if let viewBox, !viewBox.isEmpty { return explicitBox }
            guard let width = SVGCanvas.absoluteLength(width), let height = SVGCanvas.absoluteLength(height) else { return nil }
            let result = Box(width: width, height: height)
            return result.isValid ? result : nil
        }
    }

    public struct Info: Equatable, Sendable {
        public let attributes: Attributes
        public let preserveAspectRatio: String?
        public let hasInlineViewportSize: Bool
        public var viewportDependentGeometry: Bool

        public init(attributes: Attributes, preserveAspectRatio: String?, hasInlineViewportSize: Bool,
                    viewportDependentGeometry: Bool = false) {
            self.attributes = attributes
            self.preserveAspectRatio = preserveAspectRatio
            self.hasInlineViewportSize = hasInlineViewportSize
            self.viewportDependentGeometry = viewportDependentGeometry
        }
    }

    public struct Artwork: Codable, Equatable, Sendable {
        public let box: Box?
        public let message: String?

        public init(box: Box? = nil, message: String? = nil) {
            self.box = box
            self.message = message
        }
    }

    public enum Mode: String, Codable, CaseIterable, Identifiable, Sendable {
        case extend = "Extend Canvas", fit = "Fit to Artwork", custom = "Custom Canvas", crop = "Crop Canvas"
        public var id: Self { self }
    }

    public enum Aspect: String, Codable, CaseIterable, Identifiable, Sendable {
        case natural = "Unconstrained", original = "Original", square = "1:1 · Square", fourThree = "4:3",
             threeTwo = "3:2", wide = "16:9", threeFour = "3:4", twoThree = "2:3", tall = "9:16", custom = "Custom"
        public var id: Self { self }

        func ratio(original: Box?, custom: Double?) throws -> Double? {
            switch self {
            case .natural: nil
            case .original: try SVGCanvas.positive(original?.ratio, "The original SVG has no measurable aspect ratio.")
            case .square: 1
            case .fourThree: 4 / 3
            case .threeTwo: 3 / 2
            case .wide: 16 / 9
            case .threeFour: 3 / 4
            case .twoThree: 2 / 3
            case .tall: 9 / 16
            case .custom: try SVGCanvas.positive(custom, "Enter a positive custom aspect ratio.")
            }
        }
    }

    public enum Alignment: Int, Codable, CaseIterable, Identifiable, Sendable {
        case topLeft, topCentre, topRight, middleLeft, centre, middleRight, bottomLeft, bottomCentre, bottomRight
        public var id: Self { self }
        public var name: String {
            ["Top left", "Top centre", "Top right", "Middle left", "Centre", "Middle right",
             "Bottom left", "Bottom centre", "Bottom right"][rawValue]
        }
        var horizontal: Double { Double(rawValue % 3) / 2 }
        var vertical: Double { Double(rawValue / 3) / 2 }
    }

    public enum Reference: String, Codable, CaseIterable, Identifiable, Sendable {
        case canvas = "Starting canvas", artwork = "Artwork bounds"
        public var id: Self { self }
    }

    public enum Units: String, Codable, CaseIterable, Identifiable, Sendable {
        case units = "User units", percent = "Percent"
        public var id: Self { self }
    }

    public enum Sizing: String, Codable, CaseIterable, Identifiable, Sendable {
        case individual = "Individual proportions", common = "Common dimensions"
        public var id: Self { self }
    }

    public enum DimensionMode: String, Codable, CaseIterable, Identifiable, Sendable {
        case automatic = "Automatic", match = "Match Canvas", responsive = "Responsive",
             preserve = "Preserve Existing", custom = "Custom"
        public var id: Self { self }
    }

    public struct Padding: Codable, Equatable, Sendable {
        public var top: Double = 0
        public var right: Double = 0
        public var bottom: Double = 0
        public var left: Double = 0

        public init(top: Double = 0, right: Double = 0, bottom: Double = 0, left: Double = 0) {
            self.top = top
            self.right = right
            self.bottom = bottom
            self.left = left
        }

        public init(uniform: Double) { self.init(top: uniform, right: uniform, bottom: uniform, left: uniform) }

        public func resolved(in reference: Box, units: Units) -> Self {
            guard units == .percent else { return self }
            let h = reference.width / 100
            let v = reference.height / 100
            return Self(top: top * v, right: right * h, bottom: bottom * v, left: left * h)
        }

        public func inset(_ canvas: Box) throws -> Box {
            let result = Box(x: canvas.x + left, y: canvas.y + top,
                             width: canvas.width - (left + right), height: canvas.height - (top + bottom))
            guard [top, right, bottom, left].allSatisfy({ $0.isFinite && $0 >= 0 }), result.isValid else {
                throw SVGError.message("Canvas padding leaves no room for artwork.")
            }
            return result
        }

        func surrounding(_ box: Box, units: Units) throws -> Box {
            guard [top, right, bottom, left].allSatisfy({ $0.isFinite && $0 >= 0 }) else {
                throw SVGError.message("Padding requires non-negative numbers.")
            }
            let padding = resolved(in: box, units: units)
            let result = Box(x: box.x - padding.left, y: box.y - padding.top, width: box.width + padding.left + padding.right,
                             height: box.height + padding.top + padding.bottom)
            guard result.isValid else { throw SVGError.message("The padded canvas is out of range.") }
            return result
        }
    }

    public struct Request: Codable, Equatable, Sendable {
        public var mode: Mode = .extend
        public var aspect: Aspect = .natural
        public var customRatio: Double?
        public var sizing: Sizing = .individual
        public var alignment: Alignment = .centre
        public var reference: Reference = .canvas
        public var offsetX: Double = 0
        public var offsetY: Double = 0
        public var padding = Padding()
        public var units: Units = .units
        public var width: Double?
        public var height: Double?
        public var x: Double?
        public var y: Double?
        public var dimensionMode: DimensionMode = .automatic
        public var attributeWidth = ""
        public var attributeHeight = ""

        public init() {}
    }

    public struct State: Codable, Equatable, Sendable {
        public let baseline: Attributes
        public let request: Request
        public let resolvedPadding: Padding?

        public init(baseline: Attributes, request: Request, resolvedPadding: Padding? = nil) {
            self.baseline = baseline
            self.request = request
            self.resolvedPadding = resolvedPadding
        }
    }

    public struct Preset: Codable, Equatable, Sendable, Identifiable {
        public let id: UUID
        public var name: String
        public let request: Request

        public init(id: UUID = UUID(), name: String, request: Request) {
            self.id = id
            self.name = name
            self.request = request
        }

        public static let builtIn: [Self] = {
            var square = Request()
            square.aspect = .square
            var padded = square
            padded.units = .percent
            padded.padding = Padding(uniform: 10)
            var wide = Request()
            wide.aspect = .wide
            var fit = Request()
            fit.mode = .fit
            var responsive = square
            responsive.dimensionMode = .responsive
            var portrait = Request()
            portrait.aspect = .tall
            let items = [("Square, centred", square), ("Square with 10% padding", padded),
                         ("16:9, centred", wide), ("Fit to artwork", fit),
                         ("Responsive square icon", responsive), ("Social media portrait", portrait)]
            return items.enumerated().map { index, item in
                Self(id: UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, UInt8(index + 1))),
                     name: item.0, request: item.1)
            }
        }()
    }

    public struct Plan: Equatable, Sendable {
        public let attributes: Attributes
        public let box: Box
        public let warnings: [String]
        public let requiresConfirmation: Bool
    }

    public static func inspect(_ data: Data) throws -> Info {
        let (_, root) = try SVGDocument.parse(data)
        let style = root.attribute(forName: "style")?.stringValue ?? ""
        return Info(attributes: attributes(of: root),
                    preserveAspectRatio: root.attribute(forName: "preserveAspectRatio")?.stringValue,
                    hasInlineViewportSize: style.range(of: #"(?i)(?:^|;)\s*(?:width|height)\s*:"#,
                                                       options: .regularExpression) != nil,
                    viewportDependentGeometry: usesViewportGeometry(root))
    }

    public static func plan(_ request: Request, current: Info, baseline: Attributes, original: Attributes,
                            artwork: Artwork, prefersResponsive: Bool, manual: Bool = false) throws -> Plan {
        guard [request.offsetX, request.offsetY].allSatisfy(\.isFinite) else {
            throw SVGError.message("Enter finite alignment offsets.")
        }
        let natural = baseline.box
        let actual = artwork.box.flatMap { $0.isValid ? $0 : nil }
        let preciseSize = request.mode == .custom || request.mode == .crop || request.sizing == .common
        let reference: Box?
        if request.mode == .fit || request.reference == .artwork {
            guard let actual else {
                throw SVGError.message(artwork.message ?? "Artwork bounds are unavailable. Use the starting canvas or enter a viewBox.")
            }
            reference = actual
        } else {
            reference = natural ?? actual
        }
        let padded = try reference.map { try request.padding.surrounding($0, units: request.units) }
        if padded == nil, request.padding != Padding() {
            throw SVGError.message("Padding needs a known starting canvas or artwork bounds.")
        }

        // Extension keeps the whole starting canvas. Fit and safe custom sizes can trim proven empty margins.
        var protected = padded
        if request.mode == .extend, let natural {
            protected = protected.map { $0.union(natural) } ?? natural
        }
        if let actual {
            if request.mode != .crop && (request.mode != .extend || request.reference == .artwork || request.sizing == .common) {
                protected = protected?.union(actual) ?? actual
            }
            if request.mode == .custom { protected = try request.padding.surrounding(actual, units: request.units) }
        }
        let ratio = try request.aspect.ratio(original: original.box ?? natural, custom: request.customRatio)
        let width: Double
        let height: Double
        if preciseSize {
            width = try positive(request.width, "Enter a positive canvas width.")
            height = try positive(request.height, "Enter a positive canvas height.")
            if let ratio, abs(width / height / ratio - 1) > 0.000001 {
                throw SVGError.message("The entered dimensions do not match the requested aspect ratio.")
            }
        } else {
            guard let minimum = protected else {
                throw SVGError.message("This SVG has no usable viewBox or fixed dimensions. Enter a Custom Canvas.")
            }
            width = ratio.map { max(minimum.width, minimum.height * $0) } ?? minimum.width
            height = ratio.map { max(minimum.height, minimum.width / $0) } ?? minimum.height
        }

        let preferred = padded ?? protected ?? Box(width: width, height: height)
        let align = request.alignment
        var x = preferred.x - (width - preferred.width) * align.horizontal
        var y = preferred.y - (height - preferred.height) * align.vertical
        if request.mode != .crop, let protected, width >= protected.width, height >= protected.height {
            x = min(protected.x, max(protected.maxX - width, x))
            y = min(protected.y, max(protected.maxY - height, y))
        }
        if preciseSize {
            x = request.x ?? x
            y = request.y ?? y
        }
        let box = Box(x: x - request.offsetX, y: y - request.offsetY, width: width, height: height)
        guard box.isValid else { throw SVGError.message("Enter a finite origin and positive canvas dimensions.") }

        var warnings: [String] = []
        var requiresConfirmation = request.mode == .crop && !manual
        if request.mode == .crop {
            let clips = (actual ?? natural).map { !box.contains($0) } ?? true
            if !manual || clips {
                warnings.append(clips ? "The canvas may clip artwork." : "Crop changes the viewport. SVG elements are kept.")
                requiresConfirmation = true
            }
        } else if let protected, !box.contains(protected) {
            throw SVGError.message("This canvas cannot contain the required area. Increase its size, reduce offsets or choose Crop Canvas explicitly.")
        } else if protected == nil {
            warnings.append("Artwork containment could not be checked. Review the manually defined viewBox before applying.")
            requiresConfirmation = true
        }
        if let message = artwork.message { warnings.append(message) }
        let mode = resolvedMode(request.dimensionMode, baseline: baseline, prefersResponsive: prefersResponsive)
        var result = Attributes(viewBox: box.viewBox)
        switch mode {
        case .automatic, .match:
            result.width = number(width)
            result.height = number(height)
        case .preserve:
            result.width = current.attributes.width
            result.height = current.attributes.height
        case .responsive: break
        case .custom:
            result.width = try customLength(request.attributeWidth)
            result.height = try customLength(request.attributeHeight)
        }
        if let w = absoluteLength(result.width), let h = absoluteLength(result.height),
           abs(w / h / box.ratio - 1) > 0.000001 {
            warnings.append("The width and height attributes have a different ratio from the viewBox. SVG preserveAspectRatio controls the result.")
        } else if (result.width != nil && absoluteLength(result.width) == nil) ||
                    (result.height != nil && absoluteLength(result.height) == nil) {
            warnings.append("The viewport uses relative dimensions. Its outer aspect ratio depends on where the SVG is displayed.")
        }
        if current.hasInlineViewportSize {
            warnings.append("Inline CSS on the SVG root can override the width or height attributes.")
        }
        if current.viewportDependentGeometry && result != current.attributes {
            warnings.append("Some geometry depends on the viewport. Review the preview for changes to its rendered size or position.")
            requiresConfirmation = true
        }
        return Plan(attributes: result, box: box, warnings: warnings, requiresConfirmation: requiresConfirmation)
    }

    public static func replacing(_ attributes: Attributes, in data: Data) throws -> Data {
        let (document, root) = try SVGDocument.parse(data)
        guard Self.attributes(of: root) != attributes else { return data }
        SVGDocument.set(root, "viewBox", attributes.viewBox)
        SVGDocument.set(root, "width", attributes.width)
        SVGDocument.set(root, "height", attributes.height)
        let output = Data(document.xmlString(options: [.nodePreserveWhitespace, .nodePreserveCDATA, .nodePreservePrefixes]).utf8)
        guard output.count <= SVGDocument.maximumInputBytes else { throw SVGError.message("The edited SVG exceeds 16 MiB.") }
        return output
    }

    public static func restoringViewport(_ inspection: SVGInspection, in data: Data) throws -> Data {
        let (document, root) = try SVGDocument.parse(data)
        let original = inspection.canvasAttributes
        guard Self.attributes(of: root) != original ||
            root.attribute(forName: "preserveAspectRatio")?.stringValue != inspection.preserveAspectRatio else { return data }
        SVGDocument.set(root, "viewBox", original.viewBox)
        SVGDocument.set(root, "width", original.width)
        SVGDocument.set(root, "height", original.height)
        SVGDocument.set(root, "preserveAspectRatio", inspection.preserveAspectRatio)
        let output = Data(document.xmlString(options: [.nodePreserveWhitespace, .nodePreserveCDATA, .nodePreservePrefixes]).utf8)
        guard output.count <= SVGDocument.maximumInputBytes else { throw SVGError.message("The edited SVG exceeds 16 MiB.") }
        return output
    }

    public static func preserving(_ attributes: Attributes, in optimised: Data) throws -> Data {
        let optimisedAttributes = try inspect(optimised).attributes
        if optimisedAttributes.explicitBox == attributes.explicitBox,
           optimisedAttributes.width == attributes.width, optimisedAttributes.height == attributes.height {
            return optimised
        }
        return try replacing(attributes, in: optimised)
    }

    public static func number(_ value: Double) -> String {
        if value == 0 { return "0" }
        let text = String(value)
        return text.hasSuffix(".0") ? String(text.dropLast(2)) : text
    }

    public static func absoluteLength(_ value: String?) -> Double? {
        guard let parsed = value.flatMap(parseLength) else { return nil }
        let units: [String: Double] = ["": 1, "px": 1, "in": 96, "cm": 96 / 2.54, "mm": 96 / 25.4,
                                       "q": 96 / 101.6, "pt": 96 / 72, "pc": 16]
        return units[parsed.unit].map { parsed.amount * $0 }.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    }

    private static func customLength(_ value: String) throws -> String {
        let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let units = ["", "%", "px", "cm", "mm", "q", "in", "pt", "pc", "em", "ex", "rem", "ch", "vw", "vh", "vmin", "vmax"]
        guard let parsed = parseLength(cleaned), units.contains(parsed.unit) else {
            throw SVGError.message("Enter positive SVG width and height values, such as 240, 12px or 100%.")
        }
        return cleaned
    }

    private static let length = try! NSRegularExpression(pattern: #"^([+\-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+\-]?\d+)?)([A-Za-z%]*)$"#)

    private static func parseLength(_ input: String) -> (amount: Double, unit: String)? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let match = length.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)),
              let number = Range(match.range(at: 1), in: value), let unit = Range(match.range(at: 2), in: value),
              let amount = Double(value[number]), amount.isFinite, amount > 0 else { return nil }
        return (amount, value[unit].lowercased())
    }

    private static func resolvedMode(_ mode: DimensionMode, baseline: Attributes, prefersResponsive: Bool) -> DimensionMode {
        guard mode == .automatic else { return mode }
        let relativeOrCustomUnits = [baseline.width, baseline.height].compactMap { $0 }.contains {
            guard let length = parseLength($0) else { return true }
            return !["", "px"].contains(length.unit)
        }
        if relativeOrCustomUnits { return .preserve }
        if prefersResponsive || (baseline.width == nil && baseline.height == nil) { return .responsive }
        if baseline.width == nil || baseline.height == nil { return .preserve }
        return .match
    }

    private static func positive(_ value: Double?, _ reason: String) throws -> Double {
        guard let value, value.isFinite, value > 0 else { throw SVGError.message(reason) }
        return value
    }

    private static func attributes(of root: XMLElement) -> Attributes {
        Attributes(viewBox: root.attribute(forName: "viewBox")?.stringValue,
                   width: root.attribute(forName: "width")?.stringValue,
                   height: root.attribute(forName: "height")?.stringValue)
    }

    private static let geometryNames: Set<String> = [
        "x", "y", "x1", "x2", "y1", "y2", "width", "height", "rx", "ry", "r", "cx", "cy", "stroke-width", "transform"
    ]
    private static let relativeUnit = try! NSRegularExpression(pattern: #"(?i)[0-9](?:%|(?:em|rem|ex|ch|vw|vh|vmin|vmax)\b)"#)
    private static let relativeCSS = try! NSRegularExpression(
        pattern: #"(?i)@(?:media|container|import)\b|(?:^|[;{])\s*(?:x|y|x1|x2|y1|y2|width|height|r|rx|ry|cx|cy|stroke-width|transform)\s*:[^;}]*(?:[0-9](?:%|(?:em|rem|ex|ch|vw|vh|vmin|vmax)\b)|var\s*\()"#
    )

    private static func usesViewportGeometry(_ root: XMLElement) -> Bool {
        var pending = [root]
        while let node = pending.popLast() {
            if ["linearGradient", "radialGradient", "pattern", "filter", "mask", "clipPath", "marker"].contains(node.localName ?? "") { continue }
            if node.localName == "style", contains(relativeCSS, in: node.stringValue ?? "") { return true }
            if contains(relativeCSS, in: node.attribute(forName: "style")?.stringValue ?? "") { return true }
            if node !== root, (node.attributes ?? []).contains(where: {
                geometryNames.contains($0.localName ?? "") && contains(relativeUnit, in: $0.stringValue ?? "")
            }) { return true }
            pending.append(contentsOf: (node.children ?? []).compactMap { $0 as? XMLElement })
        }
        return false
    }

    private static func contains(_ expression: NSRegularExpression, in text: String) -> Bool {
        expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}
