import Foundation

public enum JSONValue: Codable, Equatable, Sendable {
    case null, bool(Bool), number(Double), string(String), array([JSONValue]), object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() { self = .null }
        else if let flag = try? value.decode(Bool.self) { self = .bool(flag) }
        else if let number = try? value.decode(Double.self) { self = .number(number) }
        else if let string = try? value.decode(String.self) { self = .string(string) }
        else if let array = try? value.decode([Self].self) { self = .array(array) }
        else { self = .object(try value.decode([String: Self].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .null: try value.encodeNil()
        case .bool(let flag): try value.encode(flag)
        case .number(let number): try value.encode(number)
        case .string(let string): try value.encode(string)
        case .array(let array): try value.encode(array)
        case .object(let object): try value.encode(object)
        }
    }
}

public struct Plugin: Identifiable, Sendable {
    public let id: String
    public let label: String
    public let group: String
    public let help: String
    public let advanced: Bool

    private init(_ id: String, _ label: String, _ group: String, _ help: String, advanced: Bool = false) {
        self.id = id
        self.label = label
        self.group = group
        self.help = help
        self.advanced = advanced
    }

    public static let removeStyleElement = Plugin(
        "removeStyleElement", "Remove Style Elements", "Styling",
        "Inlines static stylesheet rules before removing <style> elements. Dynamic styling may require a stylesheet."
    )

    // Explicit ordering gives each plugin one execution per pass and keeps reference
    // cleanup after shape and style changes.
    public static let catalog: [Plugin] = [
        .init("removeDoctype", "Remove document type", "Document", "Removes the document type declaration."),
        .init("removeXMLProcInst", "Remove XML declaration", "Document", "Removes XML processing instructions used for the declaration."),
        .init("removeComments", "Remove comments", "Document", "Removes ordinary XML comments."),
        .init("removeMetadata", "Remove metadata", "Document", "Removes metadata elements, which may contain licensing or attribution."),
        .init("removeEditorsNSData", "Remove editor data", "Document", "Removes data from recognised editor namespaces, including Illustrator, Sketch and Inkscape."),
        .init("cleanupAttrs", "Clean up attributes", "Document", "Normalises whitespace in applicable attributes."),
        .init("removeUnknownsAndDefaults", "Remove known default values", "Document", "May change inherited presentation attributes. Enable only after checking output.", advanced: true),
        .init("removeEmptyAttrs", "Remove empty attributes", "Document", "An empty attribute can have CSS or accessibility significance.", advanced: true),
        .init("removeEmptyContainers", "Remove empty containers", "Document", "May change DOM hooks and selectors.", advanced: true),
        .init("removeEmptyText", "Remove empty text elements", "Document", "May change CSS selectors and script hooks.", advanced: true),
        .init("mergeStyles", "Merge style elements", "Styling", "Combines compatible style elements."),
        .init("inlineStyles", "Inline CSS rules", "Styling", "Can affect CSS cascade and external styling.", advanced: true),
        .init("minifyStyles", "Minify CSS", "Styling", "Compacts embedded CSS."),
        .init("convertStyleToAttrs", "Convert styles to attributes", "Styling", "Can change precedence relative to stylesheet rules.", advanced: true),
        .removeStyleElement,
        .init("convertColors", "Optimise colours", "Styling", "Uses shorter equivalent colour values."),
        .init("convertOneStopGradients", "Simplify single-stop gradients", "Styling", "Replaces compatible single-stop gradients with colours.", advanced: true),
        .init("removeHiddenElems", "Remove hidden elements", "Geometry", "May remove elements used by animations or scripts.", advanced: true),
        .init("convertShapeToPath", "Convert shapes to paths", "Geometry", "May affect element selectors and shape animation.", advanced: true),
        .init("convertEllipseToCircle", "Convert equal-radius ellipses", "Geometry", "Converts eligible ellipses to circles.", advanced: true),
        .init("convertPathData", "Optimise path data", "Geometry", "Rounds and simplifies path drawing commands."),
        .init("convertTransform", "Optimise transformations", "Geometry", "Simplifies transform expressions."),
        .init("cleanupNumericValues", "Optimise numerical values", "Geometry", "Rounds applicable coordinates and dimensions."),
        .init("removeUselessStrokeAndFill", "Remove redundant strokes and fills", "Geometry", "Review graphics that are styled externally.", advanced: true),
        .init("collapseGroups", "Collapse groups", "Geometry", "May change CSS selectors and DOM hooks.", advanced: true),
        .init("mergePaths", "Merge paths", "Geometry", "May change overlaps, fill rules and element hooks.", advanced: true),
        .init("reusePaths", "Reuse duplicate paths", "Geometry", "Moves repeated paths into reusable definitions.", advanced: true),
        .init("removeUselessDefs", "Remove unused definitions", "References", "Definitions may be referenced by other documents.", advanced: true),
        .init("cleanupIds", "Clean up IDs", "References", "ID changes may break external references, accessibility, CSS or scripts."),
        .init("prefixIds", "Prefix IDs and classes", "References", "Renames references within the SVG. External consumers must use the new IDs."),
        .init("removeViewBox", "Remove viewBox", "Dimensions", "May prevent the SVG from scaling responsively.", advanced: true),
        .init("removeDimensions", "Remove fixed dimensions", "Dimensions", "Uses an existing viewBox or derives one from unitless dimensions."),
        .init("removeUnusedNS", "Remove unused namespaces", "Dimensions", "Keeps the essential SVG namespace."),
        .init("removeXMLNS", "Remove SVG namespace", "Dimensions", "For inline HTML. Standalone SVG viewers may require the namespace.", advanced: true),
        .init("removeTitle", "Remove title", "Accessibility", "May remove the graphic’s accessible name.", advanced: true),
        .init("removeDesc", "Remove description", "Accessibility", "May remove information used by assistive technology.", advanced: true),
        .init("removeScripts", "Remove scripts and event handlers", "Accessibility", "Removes supported script constructs. Review exported markup before trusting it."),
        .init("sortAttrs", "Sort attributes", "Formatting", "Groups similar attributes to help downstream compression."),
        .init("sortDefsChildren", "Sort definitions", "Formatting", "Orders definitions for downstream compression.", advanced: true)
    ]
}

public struct Optimisation: Codable, Equatable, Sendable {
    public var precision = 3
    public var multipass = false
    public var pretty = false
    public var indent = "  "
    public var finalNewline = false
    public var plugins: [String: [String: JSONValue]] = [:]

    public init() {}

    struct EngineConfiguration: Encodable {
        struct Entry: Encodable {
            let name: String
            let params: [String: JSONValue]
        }

        let floatPrecision: Int
        let multipass: Bool
        let js2svg: Formatting
        let plugins: [Entry]

        struct Formatting: Encodable {
            let pretty: Bool
            let indent: String
            let finalNewline: Bool
        }
    }

    public func validate() throws {
        let allowed = Set(Plugin.catalog.map(\.id))
        guard (0...8).contains(precision),
              [" ", "  ", "    ", "\t"].contains(indent),
              Set(plugins.keys).isSubset(of: allowed),
              !(plugins["removeDimensions"] != nil && plugins["removeViewBox"] != nil)
        else { throw SVGError.message("Unsupported or conflicting optimisation settings.") }
    }

    func engineConfig(assetID: UUID? = nil) throws -> EngineConfiguration {
        try validate()
        var enabled = plugins
        if enabled[Plugin.removeStyleElement.id] != nil {
            // Keep class and ID attributes while applying rules to every matching element.
            enabled["inlineStyles", default: [:]]["onlyMatchedOnce"] = .bool(false)
            enabled["inlineStyles", default: [:]]["removeMatchedSelectors"] = .bool(false)
        }
        let entries = Plugin.catalog.compactMap { plugin -> EngineConfiguration.Entry? in
            guard var parameters = enabled[plugin.id] else { return nil }
            if plugin.id == "prefixIds", parameters["prefix"] == nil, let assetID {
                parameters["prefix"] = .string("svg-" + assetID.uuidString.lowercased())
            }
            return .init(name: plugin.id, params: parameters)
        }
        return .init(floatPrecision: precision, multipass: multipass,
                     js2svg: .init(pretty: pretty, indent: indent, finalNewline: finalNewline),
                     plugins: entries)
    }
}

public struct Overrides: Codable, Equatable, Sendable {
    public enum PluginChange: Codable, Equatable, Sendable {
        case disabled
        case enabled([String: JSONValue])
    }

    public var precision: Int?
    public var multipass: Bool?
    public var pretty: Bool?
    public var indent: String?
    public var finalNewline: Bool?
    public var plugins: [String: PluginChange] = [:]
    public var presetName: String?

    public init() {}

    public init(replacingWith config: Optimisation, presetName: String?) {
        precision = config.precision
        multipass = config.multipass
        pretty = config.pretty
        indent = config.indent
        finalNewline = config.finalNewline
        for plugin in Plugin.catalog {
            plugins[plugin.id] = config.plugins[plugin.id].map(PluginChange.enabled) ?? .disabled
        }
        self.presetName = presetName
    }

    public var isEmpty: Bool { self == Self() }

    public func applying(to base: Optimisation) -> Optimisation {
        var result = base
        result.precision = precision ?? base.precision
        result.multipass = multipass ?? base.multipass
        result.pretty = pretty ?? base.pretty
        result.indent = indent ?? base.indent
        result.finalNewline = finalNewline ?? base.finalNewline
        for (id, change) in plugins {
            switch change {
            case .disabled: result.plugins[id] = nil
            case .enabled(let params): result.plugins[id] = params
            }
        }
        return result
    }
}

public struct Preset: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var configuration: Optimisation

    public init(id: UUID = UUID(), name: String, configuration: Optimisation) {
        self.id = id
        self.name = name
        self.configuration = configuration
    }

    public func enablingStyleElementRemoval() -> Preset {
        var preset = self
        let id = Plugin.removeStyleElement.id
        if preset.configuration.plugins[id] == nil { preset.configuration.plugins[id] = [:] }
        return preset
    }

    public static let builtIn: [Preset] = {
        let cleanup = ["removeXMLProcInst", "removeComments", "removeMetadata", "removeEditorsNSData",
                       Plugin.removeStyleElement.id]
        let balanced = cleanup + ["cleanupAttrs", "convertColors", "convertPathData", "convertTransform", "sortAttrs"]
        let variants: [(String, [String], Int, Bool)] = [
            ("Safe", cleanup, 5, false),
            ("Balanced", balanced, 3, true),
            ("Maximum Compression", balanced + ["removeDoctype", "removeEmptyAttrs", "removeEmptyContainers",
                "mergeStyles", "minifyStyles", "convertShapeToPath", "convertEllipseToCircle",
                "cleanupNumericValues", "collapseGroups", "mergePaths", "removeUselessDefs", "cleanupIds",
                "removeUnusedNS", "sortDefsChildren"], 2, true),
            ("Responsive Web", balanced + ["removeDimensions"], 3, true),
            ("Inline HTML", balanced, 3, true),
            ("Icon", balanced + ["removeDimensions", "cleanupNumericValues"], 3, true)
        ]
        return variants.enumerated().map { index, variant in
            var config = Optimisation()
            config.precision = variant.2
            config.multipass = variant.3
            config.plugins = Dictionary(uniqueKeysWithValues: variant.1.map { ($0, [:]) })
            if variant.0 == "Maximum Compression" {
                config.plugins["cleanupIds"] = ["minify": .bool(true), "remove": .bool(true)]
            }
            let id = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, UInt8(index + 1)))
            return Preset(id: id, name: variant.0, configuration: config)
        }
    }()

    public static let balanced = builtIn[1]
}

public struct PresetLibrary: Codable, Sendable {
    public static let currentVersion = 2
    public let version: Int
    public var presets: [Preset]

    public init(presets: [Preset]) {
        version = Self.currentVersion
        self.presets = presets
    }

    public func validate() throws {
        guard (1...Self.currentVersion).contains(version), presets.count <= 10_000,
              Set(presets.map(\.id)).count == presets.count,
              presets.allSatisfy({ !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
        else { throw SVGError.message("Unsupported or invalid preset library.") }
        for preset in presets { try preset.configuration.validate() }
    }

    public func upgradedPresets() throws -> [Preset] {
        try validate()
        return version == 1 ? presets.map { $0.enablingStyleElementRemoval() } : presets
    }
}
