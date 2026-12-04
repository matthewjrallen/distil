import Foundation

public struct SVGInspection: Equatable, Sendable {
    public var width: String?
    public var height: String?
    public var viewBox: String?
    public var preserveAspectRatio: String?
    public var references: [String] = []
    public var hasActiveContent = false
    public var requiresWebPreview = false

    public static let unavailable = SVGInspection(requiresWebPreview: true)

    public var canvasAttributes: SVGCanvas.Attributes {
        .init(viewBox: viewBox, width: width, height: height)
    }

    public var dimensions: String {
        if let width, let height { return "\(width) × \(height)" }
        let components = viewBox?.split(whereSeparator: { $0.isWhitespace || $0 == "," }) ?? []
        if components.count == 4 { return "\(components[2]) × \(components[3])" }
        return "—"
    }
}

public enum SVGDocument {
    public static let maximumInputBytes = 16 * 1024 * 1024

    public static func text(_ data: Data) throws -> String {
        guard !data.isEmpty, data.count <= maximumInputBytes else {
            throw SVGError.message("SVG input must be between 1 byte and 16 MiB.")
        }
        let text: String?
        let header = Array(data.prefix(4))
        if header.starts(with: [0xFF, 0xFE]) || header.starts(with: [0xFE, 0xFF]) {
            text = String(data: data, encoding: .utf16)
        } else if header.starts(with: [0x00, 0x3C]) {
            text = String(data: data, encoding: .utf16BigEndian)
        } else if header.starts(with: [0x3C, 0x00]) {
            text = String(data: data, encoding: .utf16LittleEndian)
        } else {
            text = String(data: data, encoding: .utf8)
        }
        guard let text, !text.contains("\0"), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SVGError.message("The source is empty or uses an unsupported text encoding.")
        }
        let withoutBOM = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        return withoutBOM.replacingOccurrences(
            of: #"(?i)^(<\?xml\s+[^?]*?\bencoding\s*=\s*)(["'])[^"']+\2"#,
            with: "$1\"UTF-8\"", options: .regularExpression
        )
    }

    static func validateDeclarations(_ text: String) throws {
        guard text.range(of: #"(?i)<!\s*ENTITY\b|<!DOCTYPE[^>]*\["#, options: .regularExpression) == nil else {
            throw SVGError.message("SVGs with custom DTD entities or internal subsets are unsupported.")
        }
    }

    static func parse(_ data: Data) throws -> (XMLDocument, XMLElement) {
        let source = try text(data)
        try validateDeclarations(source)
        let doc = try XMLDocument(data: Data(source.utf8), options: [.nodeLoadExternalEntitiesNever,
            .nodePreserveWhitespace, .nodePreserveCDATA, .nodePreservePrefixes, .nodePreserveEntities])
        guard let root = doc.rootElement(), root.localName == "svg",
              root.uri == nil || root.uri == "http://www.w3.org/2000/svg"
        else { throw SVGError.message("The document must have an SVG root element.") }
        return (doc, root)
    }

    public static func inspect(_ data: Data) throws -> SVGInspection {
        let (document, root) = try parse(data)
        var result = SVGInspection(width: root.attribute(forName: "width")?.stringValue,
                                   height: root.attribute(forName: "height")?.stringValue,
                                   viewBox: root.attribute(forName: "viewBox")?.stringValue,
                                   preserveAspectRatio: root.attribute(forName: "preserveAspectRatio")?.stringValue)
        var refs = Set<String>()
        var stack = [root]
        if document.children?.contains(where: { $0.kind == .processingInstruction }) == true {
            result.requiresWebPreview = true
        }
        while let element = stack.popLast() {
            let name = element.localName?.lowercased() ?? ""
            if ["script", "foreignobject", "animate", "animatemotion", "animatetransform", "set", "a"].contains(name) {
                result.hasActiveContent = true
            }
            if ["style", "image", "filter", "text", "use", "symbol"].contains(name) || result.hasActiveContent {
                result.requiresWebPreview = true
            }
            if name == "style" { collectCSSReferences(element.stringValue ?? "", into: &refs) }
            for attribute in element.attributes ?? [] {
                let name = attribute.localName?.lowercased() ?? ""
                let value = attribute.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if name.hasPrefix("on") {
                    result.hasActiveContent = true
                    result.requiresWebPreview = true
                }
                if ["href", "src", "base", "srcset", "data"].contains(name) {
                    addReference(value, to: &refs)
                    result.requiresWebPreview = true
                }
                if name == "style" || value.contains("\\") {
                    result.requiresWebPreview = true
                }
                collectCSSReferences(value, into: &refs)
            }
            stack.append(contentsOf: (element.children ?? []).compactMap { $0 as? XMLElement })
        }
        result.references = Array(refs.sorted().prefix(100))
        return result
    }

    private static let cssReferences = try? NSRegularExpression(
        pattern: #"(?i)url\s*\(\s*(?:["']([^"']*)["']|([^)]*))\s*\)|@import\s*["']([^"']*)["']"#
    )

    private static func collectCSSReferences(_ value: String, into refs: inout Set<String>) {
        guard refs.count < 100, let cssReferences else { return }
        for match in cssReferences.matches(in: value, range: NSRange(value.startIndex..., in: value)) {
            for index in 1..<match.numberOfRanges {
                if let range = Range(match.range(at: index), in: value) {
                    addReference(String(value[range]), to: &refs)
                }
            }
        }
    }

    private static func addReference(_ value: String, to refs: inout Set<String>) {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard refs.count < 100, !value.isEmpty, !value.hasPrefix("#"), !value.lowercased().hasPrefix("data:") else { return }
        refs.insert(String(value.prefix(400)))
    }

    /// Returns a copy used only as an image. A missing namespace is restored for
    /// inline HTML output, and document declarations are omitted.
    public static func previewBytes(_ data: Data) throws -> Data {
        let (_, root) = try parse(data)
        if root.uri == nil,
           let namespace = XMLNode.namespace(withName: "", stringValue: "http://www.w3.org/2000/svg") as? XMLNode {
            root.addNamespace(namespace)
        }
        return Data(root.xmlString(options: [.nodePreserveWhitespace, .nodePreserveCDATA]).utf8)
    }

    public enum Edit: Sendable {
        case attribute(name: String, value: String?)
        case removeDimensions
        case element(name: String, value: String?)
        case classes(String)
        case replacePaint(old: String, new: String, throughout: Bool)
    }

    public static func editing(_ data: Data, with edit: Edit) throws -> Data {
        let (document, root) = try parse(data)
        switch edit {
        case .attribute(let name, let value):
            guard name.range(of: #"^[A-Za-z_][\w.\-]*$"#, options: .regularExpression) != nil,
                  !name.lowercased().hasPrefix("on"), name != "xmlns"
            else { throw SVGError.message("Enter an unqualified SVG attribute name.") }
            if name == "viewBox", let value {
                let parts = value.split(whereSeparator: { $0.isWhitespace || $0 == "," })
                let numbers = parts.compactMap { Double($0) }
                guard parts.count == 4, numbers.count == 4, numbers.allSatisfy(\.isFinite),
                      numbers[2] > 0, numbers[3] > 0
                else { throw SVGError.message("viewBox requires four numbers and a positive width and height.") }
            }
            set(root, name, value)
        case .removeDimensions:
            set(root, "width", nil)
            set(root, "height", nil)
        case .element(let name, let value):
            guard name == "title" || name == "desc" else { throw SVGError.message("Unsupported SVG element edit.") }
            let existing = root.children?.compactMap { $0 as? XMLElement }.filter { $0.localName == name && $0.uri == root.uri } ?? []
            if let value {
                if let first = existing.first {
                    first.stringValue = value
                } else {
                    let qualifiedName = (root.prefix.flatMap { $0.isEmpty ? nil : $0 }.map { $0 + ":" } ?? "") + name
                    root.insertChild(XMLElement(name: qualifiedName, stringValue: value), at: 0)
                }
            } else {
                existing.forEach { $0.detach() }
            }
        case .classes(let value):
            let old = (root.attribute(forName: "class")?.stringValue ?? "").split(whereSeparator: \.isWhitespace)
            let new = value.split(whereSeparator: \.isWhitespace)
            var seen = Set<Substring>()
            set(root, "class", (old + new).filter { seen.insert($0).inserted }.joined(separator: " "))
        case .replacePaint(let old, let new, let throughout):
            let allowed = #"(?i)^(?:#(?:[0-9a-f]{3,4}|[0-9a-f]{6}|[0-9a-f]{8})|[a-z]+|(?:rgba?|hsla?|hwb|lab|lch|oklab|oklch|color)\([0-9a-z.,%+/\s-]+\))$"#
            let excluded = ["none", "inherit", "initial", "unset", "revert", "context-fill", "context-stroke", "currentcolor"]
            guard old.range(of: allowed, options: .regularExpression) != nil,
                  new.range(of: allowed, options: .regularExpression) != nil,
                  !excluded.contains(old.lowercased())
            else { throw SVGError.message("Enter explicit CSS colours such as #ff6600 or royalblue.") }
            var stack = [root]
            while let element = stack.popLast() {
                if ["linearGradient", "radialGradient", "stop", "pattern", "foreignObject"].contains(element.localName ?? "") {
                    continue
                }
                for attribute in ["fill", "stroke"] {
                    let existing = element.attribute(forName: attribute)?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
                    if existing == old { set(element, attribute, new) }
                }
                if throughout {
                    stack.append(contentsOf: (element.children ?? []).compactMap { $0 as? XMLElement }
                        .filter { $0.uri == root.uri })
                }
            }
        }
        let output = Data(document.xmlString(options: [.nodePreserveWhitespace, .nodePreserveCDATA]).utf8)
        _ = try inspect(output)
        return output
    }

    static func set(_ element: XMLElement, _ name: String, _ value: String?) {
        element.removeAttribute(forName: name)
        if let value, let attribute = XMLNode.attribute(withName: name, stringValue: value) as? XMLNode {
            element.addAttribute(attribute)
        }
    }
}
