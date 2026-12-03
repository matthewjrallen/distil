import AppKit
import Foundation
import Testing
@testable import OptimiserCore

struct EngineTests {
    @Test func bundledEngineOptimisesAndRetainsSemantics() async throws {
        let svg = Data("""
        <?xml version="1.0"?>
        <svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 32 32" role="img" aria-labelledby="label">
        <!-- test --><title id="label">Icon</title><desc>Example</desc><path id="geometry" d="M0.00009 0.0001h32v32H0z"/>
        </svg>
        """.utf8)
        for preset in Preset.builtIn.prefix(2) {
            let result = try await SVGOEngine().optimise(svg, configuration: preset.configuration, assetID: UUID())
            let output = String(decoding: result.data, as: UTF8.self)
            #expect(result.engineVersion == SVGOEngine.version)
            #expect(result.data.count < svg.count)
            for literal in ["viewBox", "xmlns=", "label", "aria-labelledby", "<desc>", "geometry"] {
                #expect(output.contains(literal))
            }
            #expect(!output.contains("<!-- test -->"))
        }
    }

    @Test func invalidInputAndPluginMapping() async throws {
        let engine = SVGOEngine()
        await #expect(throws: SVGError.self) {
            try await engine.optimise(Data("<svg><n>".utf8), configuration: .init(), assetID: UUID())
        }
        let source = Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="20" height="16"><g id="keep"><path d="M1.123456 2.125H3.6789"/></g><script>throw 'not executed'</script></svg>"#.utf8)
        var config = Optimisation()
        config.plugins = ["removeDimensions": [:], "convertPathData": [:], "removeScripts": [:],
                          "cleanupIds": ["preserve": .array([.string("keep")])]]
        config.precision = 2
        config.pretty = true
        config.indent = "\t"
        config.finalNewline = true
        let result = try await engine.optimise(source, configuration: config, assetID: UUID())
        let output = String(decoding: result.data, as: UTF8.self)
        #expect(output.contains("viewBox=\"0 0 20 16\""))
        #expect(output.contains("id=\"keep\""))
        #expect(output.contains("\t"))
        #expect(output.hasSuffix("\n"))
        #expect(!output.contains("script"))
        #expect(!output.contains("1.123456"))
    }
}

extension EngineTests {
    @Test func allBuiltInPresetsRemoveEmbeddedStylesAndAllowOptOut() async throws {
        let source = Data(#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 20"><style>.logo{fill:red}</style><path class="logo" style="stroke:blue" d="M1 1h5v4z"/></svg>"#.utf8)
        let engine = SVGOEngine()
        let plugin = Plugin.removeStyleElement.id

        for preset in Preset.builtIn {
            #expect(preset.configuration.plugins[plugin] != nil, "Preset \(preset.name)")
            let result = try await engine.optimise(source, configuration: preset.configuration, assetID: UUID())
            let text = try SVGDocument.text(result.data)
            #expect(!text.contains("<style"))
            #expect(text.contains("style="))
        }
        var configuration = Preset.balanced.configuration
        configuration.plugins[plugin] = nil
        let result = try await engine.optimise(source, configuration: configuration, assetID: UUID())
        #expect(try SVGDocument.text(result.data).contains("<style"))
    }

    @Test func everyExposedPluginCanProcessAnSVG() async throws {
        let data = Data(##"""
        <?xml version="1.0"?>
        <!DOCTYPE svg>
        <svg xmlns="http://www.w3.org/2000/svg" width="120" height="60" viewBox="0 0 120 60">
          <!-- example -->
          <metadata>Demo graphic</metadata>
          <title id="name">Shape</title><desc>A green rectangle</desc>
          <style>.shape{fill:#00ff00}</style>
          <g><rect class="shape" width="40" height="40"/><path d="M 2.501 3.0006 H 10" transform="translate(2,0)"/></g>
        </svg>
        """##.utf8)
        let engine = SVGOEngine()
        for plugin in Plugin.catalog {
            var settings = Optimisation()
            settings.plugins[plugin.id] = [:]
            let result = try await engine.optimise(data, configuration: settings, assetID: UUID())
            #expect(!result.data.isEmpty, "Plugin \(plugin.id)")
        }
    }

    @Test func cancelledJobAbortsBeforeOptimising() async {
        let svg = Data("<svg/>".utf8)
        let engine = SVGOEngine()
        let job = Task {
            try? await Task.sleep(for: .seconds(10))
            return try await engine.optimise(svg, configuration: .init(), assetID: UUID())
        }
        job.cancel()
        await #expect(throws: CancellationError.self) { try await job.value }
    }
}


extension EngineTests {
    @MainActor @Test func safeAndBalancedPreserveRenderedFixture() async throws {
        let fixtureRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "Fixtures")
        let engine = SVGOEngine()
        for name in ["geometry.svg", "accessible.svg"] {
            let source = try Data(contentsOf: fixtureRoot.appending(path: name))
            let baseline = try pixels(source)
            #expect(stride(from: 3, to: baseline.count, by: 4).contains { baseline[$0] > 0 })
            for preset in Preset.builtIn.prefix(2) {
                var configuration = preset.configuration
                if name == "accessible.svg" { configuration.plugins[Plugin.removeStyleElement.id] = nil }
                let result = try await engine.optimise(source, configuration: configuration, assetID: UUID())
                let output = try pixels(result.data)
                let error = zip(baseline, output).reduce(0) { total, pair in
                    total + abs(Int(pair.0) - Int(pair.1))
                }
                #expect(Double(error) / Double(baseline.count) < 0.5, "\(preset.name) rendering of \(name)")
            }
        }
    }

    @MainActor private func pixels(_ data: Data) throws -> [UInt8] {
        let side = 192
        let image = try #require(NSImage(data: data))
        let representation = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: side * 4, bitsPerPixel: 32))
        let context = try #require(NSGraphicsContext(bitmapImageRep: representation))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        let rect = CGRect(x: 0, y: 0, width: side, height: side)
        context.cgContext.clear(rect)
        image.draw(in: rect)
        let buffer = try #require(representation.bitmapData)
        return Array(UnsafeBufferPointer(start: buffer, count: side * side * 4))
    }
}
