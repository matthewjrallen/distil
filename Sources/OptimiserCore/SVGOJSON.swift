import Foundation

public enum SVGOJSON {
    private struct Options: Decodable {
        struct SVGOptions: Decodable {
            let pretty: Bool?
            let indent: String?
            let finalNewline: Bool?
        }

        struct Entry: Codable {
            var name: String
            var params: [String: JSONValue]?

            init(from decoder: Decoder) throws {
                if let string = try? decoder.singleValueContainer().decode(String.self) {
                    name = string
                } else {
                    let values = try decoder.container(keyedBy: CodingKeys.self)
                    name = try values.decode(String.self, forKey: .name)
                    params = try values.decodeIfPresent([String: JSONValue].self, forKey: .params)
                }
            }
        }

        let floatPrecision: Int?
        let multipass: Bool?
        let js2svg: SVGOptions?
        let plugins: [Entry]
    }

    public static func decode(_ data: Data) throws -> Optimisation {
        let options = try JSONDecoder().decode(Options.self, from: data)
        var config = Optimisation()
        config.precision = options.floatPrecision ?? config.precision
        config.multipass = options.multipass ?? config.multipass
        config.pretty = options.js2svg?.pretty ?? config.pretty
        config.indent = options.js2svg?.indent ?? config.indent
        config.finalNewline = options.js2svg?.finalNewline ?? config.finalNewline
        for entry in options.plugins {
            if entry.name == "removeAttrs", entry.params == ["attrs": .string("*:class")], config.cssClasses == nil {
                config.cssClasses = .init(mode: .all)
                continue
            }
            guard config.plugins[entry.name] == nil else {
                throw SVGError.message("Duplicate SVGO plugin: \(entry.name)")
            }
            config.plugins[entry.name] = entry.params ?? [:]
        }
        try config.validate()
        return config
    }

    public static func encode(_ configuration: Optimisation, includingPluginDependencies: Bool = false) throws -> Data {
        try configuration.validate()
        var engine = if includingPluginDependencies {
            try configuration.engineConfig()
        } else {
            Optimisation.EngineConfiguration(floatPrecision: configuration.precision, multipass: configuration.multipass,
                js2svg: .init(pretty: configuration.pretty, indent: configuration.indent, finalNewline: configuration.finalNewline),
                plugins: Plugin.catalog.compactMap { plugin in
                    configuration.plugins[plugin.id].map { .init(name: plugin.id, params: $0) }
                })
        }
        let classes = configuration.classOptions
        if classes.mode != .preserve {
            guard classes.mode == .all, classes.keep.isEmpty, !classes.inlineStyles else {
                throw SVGError.message("Export these CSS class settings using Distil Preset JSON.")
            }
            engine.distilClasses = nil
            engine.plugins.insert(.init(name: "removeAttrs", params: ["attrs": .string("*:class")]), at: 0)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(engine)
    }
}
