import Foundation
import JavaScriptCore

public protocol SVGOptimising: Sendable {
    func optimise(_ source: Data, configuration: Optimisation, assetID: UUID) async throws -> OptimisedSVG
}

public actor SVGOEngine: SVGOptimising {
    public static let version = "4.1.0"

    private struct Result: Decodable {
        let data: String
        let warnings: [String]
    }

    private var context: JSContext?
    private var bridge: JSValue?

    public init() {}

    private func load() throws -> (JSContext, JSValue) {
        if let context, let bridge { return (context, bridge) }
        guard let context = JSContext(),
              let url = Bundle.module.url(forResource: "svgo", withExtension: "js")
        else { throw SVGError.message("The SVGO engine resource is missing.") }
        let script = try String(contentsOf: url, encoding: .utf8)
        context.evaluateScript(script, withSourceURL: url)
        if let error = context.exception { throw SVGError.message(error.toString() ?? "JavaScript initialisation failed.") }
        guard let bridge = context.objectForKeyedSubscript("svgOptimiser"),
              bridge.objectForKeyedSubscript("version")?.toString() == Self.version,
              let names = bridge.objectForKeyedSubscript("plugins")?.toArray() as? [String],
              Set(Plugin.catalog.map(\.id)).isSubset(of: names)
        else { throw SVGError.message("The bundled SVGO version or plugin registry is inconsistent.") }
        self.context = context
        self.bridge = bridge
        return (context, bridge)
    }

    public func optimise(_ source: Data, configuration: Optimisation, assetID: UUID) throws -> OptimisedSVG {
        try Task.checkCancellation()
        let text = try SVGDocument.text(source)
        // A lexical guard rejects declarations which can resolve entities before either parser sees them.
        try SVGDocument.validateDeclarations(text)
        let encoded = try JSONEncoder().encode(configuration.engineConfig(assetID: assetID))
        let (context, bridge) = try load()
        context.exception = nil
        let start = ContinuousClock.now
        let removesClasses = configuration.classOptions.mode != .preserve
        let method = removesClasses ? "optimizeDetailed" : "optimize"
        let result = bridge.invokeMethod(method, withArguments: [text, String(decoding: encoded, as: UTF8.self)])
        if let error = context.exception {
            let message = error.toString() ?? "SVGO could not optimise this document."
            context.exception = nil
            throw SVGError.message(message)
        }
        try Task.checkCancellation()
        guard ContinuousClock.now - start < .seconds(20) else {
            throw SVGError.message("SVGO exceeded the per-file processing budget. Review the enabled plugins and retry.")
        }
        guard let result, result.isString, let output = result.toString() else {
            throw SVGError.message("SVGO returned an invalid response.")
        }
        let decoded = removesClasses
            ? try JSONDecoder().decode(Result.self, from: Data(output.utf8))
            : Result(data: output, warnings: [])
        let data = Data(decoded.data.utf8)
        _ = try SVGDocument.inspect(data)
        return OptimisedSVG(data: data, configuration: configuration, engineVersion: Self.version,
                            warnings: decoded.warnings.isEmpty ? nil : decoded.warnings)
    }
}
