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

public enum OptimisationHelp {
    public static let precision = "Controls decimal precision for rounding plugins. Lower values can reduce size and alter small details, paths or alignment."
    public static let multipass = "Runs up to ten optimisation passes while the output gets smaller. This can reduce size and increase processing time."
    public static let pretty = "Adds indentation and line breaks for readability and can increase file size."
    public static let indent = "Sets indentation for pretty-printed output. Compact output does not use this setting."
    public static let newline = "Adds a newline after the SVG for text editors and command-line tools."
    public static let ids = "Keep IDs that external CSS, scripts, links or accessibility references may depend on."
    public static let viewBox = "Keep the viewBox and its coordinate system for scaling and responsive layouts."
    public static let classes = "Preserve or remove CSS classes in the optimised output. External CSS, animations and scripts may depend on them."
    public static let inlineClasses = "Inline supported static embedded CSS before removal. Distil keeps the classes when it detects styles it cannot safely inline."
    public static let removeClasses = "Enter space-separated names. Distil removes only these names and retains other classes."
    public static let keepClasses = "Enter space-separated names to keep, even when they would otherwise be removed."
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

    public var parameterHelp: String? {
        switch id {
        case "cleanupIds": "Supports minify, remove, preserve, preservePrefixes and force. Force can change IDs used by scripts or styles."
        case "prefixIds": "Supports prefix, delim, prefixIds and prefixClassNames. Omit prefix to use a stable per-file prefix."
        case "inlineStyles": "Supports onlyMatchedOnce, removeMatchedSelectors, useMqs and usePseudos. Remove Style Elements also enables inlining."
        case "convertPathData", "cleanupNumericValues": "Supports floatPrecision. Lower precision can change rendered geometry."
        case "convertTransform": "Supports floatPrecision, degPrecision and transformPrecision among its options."
        case "mergePaths": "Supports force and floatPrecision. Force can change overlapping fills."
        default: nil
        }
    }

    public static let removeStyleElement = Plugin(
        "removeStyleElement", "Remove Style Elements", "Styling",
        "Inlines static stylesheet rules before removing <style> elements. Dynamic styling may require a stylesheet."
    )

    // Explicit ordering gives each plugin one execution per pass and keeps reference
    // cleanup after shape and style changes.
    public static let catalog: [Plugin] = [
        .init("removeDoctype", "Remove document type", "Document", "Removes the XML document type declaration to reduce markup. Keep it if a downstream XML workflow requires it."),
        .init("removeXMLProcInst", "Remove XML declaration", "Document", "Removes the XML declaration, including its encoding declaration. Distil emits UTF-8."),
        .init("removeComments", "Remove comments", "Document", "Removes ordinary XML comments to reduce size. Comments can contain attribution or tool directives."),
        .init("removeMetadata", "Remove metadata", "Document", "Removes metadata to reduce size without normally changing the artwork. Metadata can contain licensing or attribution."),
        .init("removeEditorsNSData", "Remove editor data", "Document", "Removes recognised editor data that is usually unnecessary on the web. It can reduce information available when reopening in a design editor."),
        .init("cleanupAttrs", "Clean up attributes", "Document", "Normalises whitespace in applicable attributes to shorten markup."),
        .init("removeUnknownsAndDefaults", "Remove known default values", "Document", "Removes unrecognised data and default attributes to reduce size. It can change inherited styles or extension content.", advanced: true),
        .init("removeEmptyAttrs", "Remove empty attributes", "Document", "Deletes empty attributes to trim markup. Empty attributes can have CSS or accessibility significance.", advanced: true),
        .init("removeEmptyContainers", "Remove empty containers", "Document", "Removes empty containers to trim markup. This can change selectors and script hooks.", advanced: true),
        .init("removeEmptyText", "Remove empty text elements", "Document", "Removes empty text elements to trim markup. This can change selectors and script hooks.", advanced: true),
        .init("mergeStyles", "Merge style elements", "Styling", "Combines compatible style elements to reduce markup. Media-specific rules can remain inside an at-rule."),
        .init("inlineStyles", "Inline CSS rules", "Styling", "Moves supported embedded rules into inline styles. Dynamic rules or external styles can interact differently with the cascade.", advanced: true),
        .init("minifyStyles", "Minify CSS", "Styling", "Minifies embedded CSS and inline styles to reduce size. Review complex stylesheet output."),
        .init("convertStyleToAttrs", "Convert styles to attributes", "Styling", "Can change precedence relative to stylesheet rules.", advanced: true),
        .removeStyleElement,
        .init("convertColors", "Optimise colours", "Styling", "Uses shorter equivalent colour values."),
        .init("convertOneStopGradients", "Simplify single-stop gradients", "Styling", "Replaces compatible single-stop gradients with colours.", advanced: true),
        .init("removeHiddenElems", "Remove hidden elements", "Geometry", "Removes elements SVGO identifies as hidden. An animation or script may make them visible later.", advanced: true),
        .init("convertShapeToPath", "Convert shapes to paths", "Geometry", "Converts eligible basic shapes into paths. Shape selectors and animation attributes can stop applying.", advanced: true),
        .init("convertEllipseToCircle", "Convert equal-radius ellipses", "Geometry", "Converts eligible ellipses to circles.", advanced: true),
        .init("convertPathData", "Optimise path data", "Geometry", "Rounds and simplifies path drawing commands."),
        .init("convertTransform", "Optimise transformations", "Geometry", "Simplifies transform expressions."),
        .init("cleanupNumericValues", "Optimise numerical values", "Geometry", "Rounds applicable coordinates and dimensions."),
        .init("removeUselessStrokeAndFill", "Remove redundant strokes and fills", "Geometry", "Removes redundant stroke or fill attributes. External styles can make a seemingly redundant paint visible.", advanced: true),
        .init("collapseGroups", "Collapse groups", "Geometry", "Combines or removes redundant groups to shorten markup. Selectors and script hooks can change.", advanced: true),
        .init("mergePaths", "Merge paths", "Geometry", "Combines compatible paths to reduce size. Overlaps, fill rules, and independent editability can change.", advanced: true),
        .init("reusePaths", "Reuse duplicate paths", "Geometry", "Moves repeated paths into reusable definitions.", advanced: true),
        .init("removeUselessDefs", "Remove unused definitions", "References", "Removes definitions SVGO considers unused. External documents may still reference them.", advanced: true),
        .init("cleanupIds", "Clean up IDs", "References", "Removes or shortens IDs. This can break external references, accessibility, CSS or scripts."),
        .init("prefixIds", "Prefix IDs and classes", "References", "Renames references within the SVG. External consumers must use the new IDs."),
        .init("removeViewBox", "Remove viewBox", "Dimensions", "Removes a redundant viewBox when applicable. This can prevent responsive scaling.", advanced: true),
        .init("removeDimensions", "Remove fixed dimensions", "Dimensions", "Removes fixed dimensions for responsive sizing. Uses an existing viewBox or creates one from unitless dimensions."),
        .init("removeUnusedNS", "Remove unused namespaces", "Dimensions", "Removes unused namespace declarations to trim markup and keeps the SVG namespace."),
        .init("removeXMLNS", "Remove SVG namespace", "Dimensions", "Removes the SVG namespace for inline HTML. Standalone viewers may require it.", advanced: true),
        .init("removeTitle", "Remove title", "Accessibility", "Removes the title element to trim markup. It may provide the graphic’s accessible name.", advanced: true),
        .init("removeDesc", "Remove description", "Accessibility", "Removes eligible description elements. Assistive technology may use them.", advanced: true),
        .init("removeScripts", "Remove scripts and event handlers", "Accessibility", "Removes supported script constructs. Review exported markup before trusting it."),
        .init("sortAttrs", "Sort attributes", "Formatting", "Groups similar attributes to help downstream compression."),
        .init("sortDefsChildren", "Sort definitions", "Formatting", "Orders definitions for downstream compression.", advanced: true)
    ]
}

public struct CSSClassOptions: Codable, Equatable, Sendable {
    public enum Mode: String, Codable, CaseIterable, Identifiable, Sendable {
        case preserve, unused, all, selected
        public var id: Self { self }
        public var label: String {
            switch self {
            case .preserve: "Preserve Classes"
            case .unused: "Remove Unused Classes"
            case .all: "Remove All Classes"
            case .selected: "Remove Specific Classes"
            }
        }
        public var help: String {
            switch self {
            case .preserve: "Keep class attributes for internal and external styling, animations and scripts."
            case .unused: "Keep names referenced by embedded selectors and retain uncertain classes. External CSS and JavaScript may still need removed names."
            case .all: "Remove class attributes from SVG elements. This can change rendering, animations and scripts."
            case .selected: "Remove the entered class names from SVG elements and retain the other names. Review styling and scripts that reference them."
            }
        }
    }

    public var mode: Mode = .preserve
    public var inlineStyles = false
    public var remove: [String] = []
    public var keep: [String] = []

    public init(mode: Mode = .preserve, inlineStyles: Bool = false, remove: [String] = [], keep: [String] = []) {
        self.mode = mode
        self.inlineStyles = inlineStyles
        self.remove = remove
        self.keep = keep
    }

    public static func tokens(_ value: String) -> [String] {
        value.split { " \t\n\r\u{000C}".contains($0) }.map(String.init)
    }
}

public struct Optimisation: Codable, Equatable, Sendable {
    public var precision = 3
    public var multipass = false
    public var pretty = false
    public var indent = "  "
    public var finalNewline = false
    public var plugins: [String: [String: JSONValue]] = [:]
    public var cssClasses: CSSClassOptions?
    public var classOptions: CSSClassOptions { cssClasses ?? .init() }

    public init() {}

    struct EngineConfiguration: Encodable {
        struct Entry: Encodable {
            let name: String
            let params: [String: JSONValue]
        }

        let floatPrecision: Int
        let multipass: Bool
        let js2svg: Formatting
        var plugins: [Entry]
        var distilClasses: CSSClassOptions? = nil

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
                     plugins: entries, distilClasses: classOptions.mode == .preserve ? nil : classOptions)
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
    public var presetID: UUID?
    public var cssClasses: CSSClassOptions?

    public init() {}

    public init(replacingWith config: Optimisation, presetName: String?, presetID: UUID? = nil) {
        precision = config.precision
        multipass = config.multipass
        pretty = config.pretty
        indent = config.indent
        finalNewline = config.finalNewline
        for plugin in Plugin.catalog {
            plugins[plugin.id] = config.plugins[plugin.id].map(PluginChange.enabled) ?? .disabled
        }
        self.presetName = presetName
        self.presetID = presetID
        cssClasses = config.classOptions
    }

    public var isEmpty: Bool { self == Self() }

    public func applying(to base: Optimisation) -> Optimisation {
        var result = base
        result.precision = precision ?? base.precision
        result.multipass = multipass ?? base.multipass
        result.pretty = pretty ?? base.pretty
        result.indent = indent ?? base.indent
        result.finalNewline = finalNewline ?? base.finalNewline
        if let cssClasses { result.cssClasses = cssClasses == .init() ? nil : cssClasses }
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
    public var description: String?
    public var configuration: Optimisation

    public init(id: UUID = UUID(), name: String, description: String? = nil, configuration: Optimisation) {
        self.id = id
        self.name = name
        self.description = description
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
    public static let currentVersion = 3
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
