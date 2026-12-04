import Foundation

public enum SVGElementEditing {
    public enum Property: String, CaseIterable, Codable, Sendable {
        case fill, stroke, opacity, visibility
        case strokeWidth = "stroke-width"
        case fillOpacity = "fill-opacity"
        case strokeOpacity = "stroke-opacity"

        func accepts(_ value: String) -> Bool {
            switch self {
            case .fill, .stroke:
                ["none", "currentColor", "inherit"].contains(value) ||
                    value.range(of: #"^#(?:[0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})$"#, options: .regularExpression) != nil
            case .opacity, .fillOpacity, .strokeOpacity:
                Double(value).map { (0...1).contains($0) } ?? false
            case .strokeWidth:
                value.range(of: #"^(?:[0-9]+(?:\.[0-9]+)?|\.[0-9]+)(?:%|px|pt|pc|em|ex|rem|cm|mm|in)?$"#,
                            options: .regularExpression) != nil
            case .visibility:
                ["visible", "hidden", "inherit"].contains(value)
            }
        }
    }

    public struct History: Codable, Equatable, Sendable {
        struct Entry: Codable, Equatable, Sendable {
            var original: [String]
            var applied: String
        }

        struct Element: Codable, Equatable, Sendable {
            var hadStyle: Bool
            var properties: [Property: Entry] = [:]
        }

        var elements: [String: Element] = [:]
        struct Paint: Codable, Equatable, Sendable {
            var original: String?
            var applied: String?
        }

        var paints: [String: [Property: Paint]]?
        public init() {}
        public var editedElements: Set<String> { Set(elements.keys) }
        public var isEmpty: Bool { elements.isEmpty && paints?.isEmpty != false }
        public var hasColourEdits: Bool {
            paints?.isEmpty == false || elements.values.contains {
                $0.properties[.fill] != nil || $0.properties[.stroke] != nil
            }
        }
    }

    public enum Edit: Sendable {
        case set([String: [Property: String]])
        case reset(Set<String>?)
        case resetColours
        case removeClasses(Set<String>, names: Set<String>?)
    }

    public struct Result: Sendable {
        public let data: Data
        public let inspection: SVGInspection
        public let history: History
    }

    // The preview builds the same paths from SVG element children before sanitising its DOM.
    // Non-rendering branches never contribute an index, so changes to titles or definitions do not shift paths.
    private static let selectable: Set<String> = ["path", "rect", "circle", "ellipse", "line", "polygon", "polyline", "g"]
    private static let containers: Set<String> = ["svg", "a", "switch", "g"]

    public static func applying(_ edit: Edit, to source: Data, history: History) throws -> Result {
        try Task.checkCancellation()
        let (document, root) = try SVGDocument.parse(source)
        var next = history
        var classesChanged = false
        let ids: Set<String>
        switch edit {
        case .set(let changes): ids = Set(changes.keys)
        case .removeClasses(let selected, _): ids = selected
        case .reset(let selected): ids = next.editedElements.intersection(selected ?? next.editedElements)
        case .resetColours:
            ids = Set(next.elements.filter { $0.value.properties.keys.contains(where: colourProperties.contains) }.keys)
        }
        var visited = Set<String>()
        var stack = children(of: root, at: "")
        var scanned = 0
        while visited.count < ids.count, let (element, id) = stack.popLast() {
            scanned += 1
            if scanned.isMultiple(of: 128) { try Task.checkCancellation() }
            if let kind = element.localName, containers.contains(kind) {
                stack.append(contentsOf: children(of: element, at: id))
            }
            guard ids.contains(id), selectable.contains(element.localName ?? "") else { continue }
            visited.insert(id)
            if case .removeClasses(_, let names) = edit {
                guard let value = element.attribute(forName: "class")?.stringValue else { continue }
                let classes = CSSClassOptions.tokens(value)
                let remaining = names.map { remove in classes.filter { !remove.contains($0) } } ?? []
                guard remaining.count != classes.count || classes.isEmpty else { continue }
                SVGDocument.set(element, "class", remaining.isEmpty ? nil : remaining.joined(separator: " "))
                classesChanged = true
                continue
            }
            let style = element.attribute(forName: "style")?.stringValue
            var declarations = Declarations(style ?? "")
            switch edit {
            case .set(let changes):
                var item = next.elements[id] ?? History.Element(hadStyle: style != nil)
                for (property, value) in (changes[id] ?? [:]).sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
                    guard property.accepts(value) else { throw SVGError.message("Enter a valid SVG \(property.rawValue) value.") }
                    let previous = declarations.values(for: property)
                    let applied = "\(property.rawValue): \(value) !important"
                    if previous == [applied] { continue }
                    let original = item.properties[property]?.original ?? previous
                    declarations.replace(property, with: [applied])
                    item.properties[property] = History.Entry(original: original, applied: applied)
                }
                if !item.properties.isEmpty {
                    next.elements[id] = item
                    SVGDocument.set(element, "style", declarations.source)
                }
            case .removeClasses: break
            case .reset, .resetColours:
                guard var item = next.elements[id] else { continue }
                let properties = item.properties.keys.sorted { $0.rawValue < $1.rawValue }
                for property in properties {
                    if case .resetColours = edit, !colourProperties.contains(property) { continue }
                    guard let entry = item.properties.removeValue(forKey: property),
                          declarations.values(for: property) == [entry.applied] else { continue }
                    declarations.replace(property, with: entry.original)
                }
                next.elements[id] = item.properties.isEmpty ? nil : item
                let updated = declarations.source
                SVGDocument.set(element, "style", updated.isEmpty && !item.hadStyle ? nil : updated)
            }
        }
        guard visited == ids else { throw SVGError.message("The SVG structure changed. Select the elements again.") }
        if case .resetColours = edit, let paints = next.paints {
            for (node, key) in paintNodes(root) {
                for (property, entry) in paints[key] ?? [:] {
                    let name = property.rawValue
                    if node.attribute(forName: name)?.stringValue == entry.applied {
                        SVGDocument.set(node, name, entry.original)
                    }
                }
            }
            next.paints = nil
        }
        let output = next == history && !classesChanged ? source : Data(document.xmlString(options: [.nodePreserveWhitespace, .nodePreserveCDATA]).utf8)
        try Task.checkCancellation()
        return Result(data: output, inspection: try SVGDocument.inspect(output), history: next)
    }

    private static let colourProperties: [Property] = [.fill, .stroke]

    public static func trackingPaint(from before: Data, to after: Data, history: History) throws -> History {
        let (_, oldRoot) = try SVGDocument.parse(before)
        let (_, newRoot) = try SVGDocument.parse(after)
        let old = paintNodes(oldRoot), new = paintNodes(newRoot)
        guard old.count == new.count else { throw SVGError.message("The SVG structure changed during paint replacement.") }
        var result = history
        var paints = history.paints ?? [:]
        for ((prior, key), (node, _)) in zip(old, new) {
            for property in colourProperties {
                let value = prior.attribute(forName: property.rawValue)?.stringValue
                let replacement = node.attribute(forName: property.rawValue)?.stringValue
                guard replacement != value else { continue }
                let original = paints[key]?[property].map(\.original) ?? value
                if original == replacement {
                    paints[key]?[property] = nil
                    if paints[key]?.isEmpty == true { paints[key] = nil }
                } else {
                    paints[key, default: [:]][property] = .init(original: original, applied: replacement)
                }
            }
        }
        result.paints = paints.isEmpty ? nil : paints
        return result
    }

    private static func paintNodes(_ root: XMLElement) -> [(XMLElement, String)] {
        var pending = [(root, "")]
        var result: [(XMLElement, String)] = []
        while let (node, key) = pending.popLast() {
            result.append((node, key))
            let children = (node.children ?? []).compactMap { $0 as? XMLElement }.filter {
                $0.uri == root.uri && !["title", "desc", "metadata"].contains($0.localName ?? "")
            }
            for (index, child) in children.enumerated().reversed() {
                pending.append((child, "\(key).\(index)"))
            }
        }
        return result
    }

    private static func children(of parent: XMLElement, at path: String) -> [(XMLElement, String)] {
        let elements = (parent.children ?? []).compactMap { $0 as? XMLElement }.filter {
            ($0.uri == nil || $0.uri == "http://www.w3.org/2000/svg") &&
                ($0.localName.map { selectable.contains($0) || containers.contains($0) } ?? false)
        }
        return elements.enumerated().map { index, element in
            (element, path.isEmpty ? String(index) : "\(path).\(index)")
        }.reversed()
    }

    // Split only at CSS declaration boundaries. Semicolons in strings, comments,
    // functions and custom-property blocks can be part of a value.
    private struct Declarations {
        var items: [String]
        private static let comments = try! NSRegularExpression(pattern: #"/\*.*?\*/"#, options: .dotMatchesLineSeparators)

        init(_ source: String) {
            var start = source.startIndex
            var index = start
            var quote: Character?
            var depth = 0
            var comment = false
            var escaped = false
            var result: [String] = []
            while index < source.endIndex {
                let char = source[index]
                let following = source.index(after: index)
                let next = following < source.endIndex ? source[following] : nil
                if comment {
                    if char == "*", next == "/" {
                        comment = false
                        index = source.index(after: following)
                        continue
                    }
                } else if escaped {
                    escaped = false
                } else if char == "\\" {
                    escaped = true
                } else if let delimiter = quote {
                    if char == delimiter { quote = nil }
                } else if char == "/", next == "*" {
                    comment = true
                    index = source.index(after: following)
                    continue
                } else if char == "\"" || char == "'" {
                    quote = char
                } else if char == "(" || char == "[" || char == "{" {
                    depth += 1
                } else if char == ")" || char == "]" || char == "}" {
                    depth = max(0, depth - 1)
                } else if char == ";", depth == 0 {
                    result.append(String(source[start..<index]))
                    start = following
                }
                index = following
            }
            result.append(String(source[start...]))
            items = result.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }

        var source: String { items.joined(separator: "; ") }

        func values(for property: Property) -> [String] { items.filter { Self.matches($0, property) } }

        mutating func replace(_ property: Property, with values: [String]) {
            items.removeAll { Self.matches($0, property) }
            items.append(contentsOf: values)
        }

        private static func matches(_ declaration: String, _ property: Property) -> Bool {
            let withoutComments = Self.comments.stringByReplacingMatches(in: declaration, range: NSRange(declaration.startIndex..., in: declaration), withTemplate: "")
            return withoutComments.split(separator: ":", maxSplits: 1).first?
                .trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == property.rawValue
        }
    }
}
