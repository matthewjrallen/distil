import Foundation
import Testing
@testable import OptimiserCore

struct ClassRemovalTests {
    private func run(_ svg: String, _ options: CSSClassOptions, plugins: [String: [String: JSONValue]] = [:],
                     multipass: Bool = false) async throws -> OptimisedSVG {
        var configuration = Optimisation()
        configuration.cssClasses = options
        configuration.plugins = plugins
        configuration.multipass = multipass
        return try await SVGOEngine().optimise(Data(svg.utf8), configuration: configuration, assetID: UUID())
    }

    @Test func removingAllTargetsSVGClassesAndLeavesArtworkAndOtherAttributes() async throws {
        let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" class="root" id="icon" viewBox="0 0 20 20">
          <defs><symbol class="symbol" id="item"><circle class="circle" r="3"/></symbol></defs>
          <g class="group"><path class="one two" d="M0 0H10V10Z" fill="red"/><rect class="" width="2" height="3"/>
          <ellipse class="ellipse" rx="4" ry="2"/><line class="line" x2="7"/><text class="text">Hello</text>
          <polygon class="polygon" points="0 0 5 0 0 5"/><polyline class="poly" points="0 0 4 5"/>
          <use class="reference" href="#item"/><svg class="nested"><path class="inner" d="M1 1L2 2"/></svg></g>
          <metadata><data xmlns="urn:export" class="external"/></metadata>
        </svg>
        """
        let result = try await run(svg, .init(mode: .all))
        let output = String(decoding: result.data, as: UTF8.self)
        #expect(output.components(separatedBy: "class=").count == 2)
        #expect(output.contains("class=\"external\""))
        for marker in ["id=\"icon\"", "fill=\"red\"", "d=\"M0 0H10V10Z\"", "href=\"#item\"", "<symbol", "<text>Hello</text>", "<polyline", "<ellipse", "<use"] {
            #expect(output.contains(marker))
        }
        #expect(result.warnings?.contains { $0.contains("external stylesheets") } == true)
        let preserved = try await run(svg, .init())
        #expect(try SVGDocument.text(preserved.data).contains("class=\"one two\""))
        #expect(preserved.warnings == nil)
    }

    @Test func selectiveRemovalRespectsExactTokensAndPreserveList() async throws {
        let svg = #"<svg xmlns="http://www.w3.org/2000/svg" class="st0 illustration"><path class="st0 ST0 icon-primary st01" d="M0 0H1V1Z"/><g class="st0"/></svg>"#
        let options = CSSClassOptions(mode: .selected, remove: ["st0", "icon-primary"], keep: ["icon-primary"])
        let result = try await run(svg, options)
        let output = try SVGDocument.text(result.data)
        #expect(output.contains("class=\"illustration\""))
        #expect(output.contains("class=\"ST0 icon-primary st01\""))
        #expect(output.contains("<g/>"))
        let allExceptNamed = try await run(svg, .init(mode: .all, keep: ["st0"]))
        #expect(try SVGDocument.text(allExceptNamed.data).components(separatedBy: "class=\"st0\"").count == 4)
    }

    @Test func unusedRemovalRetainsCompoundAndEscapedSelectorsAcrossPasses() async throws {
        let svg = #"""
        <svg xmlns="http://www.w3.org/2000/svg" class="root-unused">
          <style>g.parent > .main.accent,.a\:b{fill:red}</style>
          <g class="parent debug"><path class="main accent a:b debug" d="M0 0H10V10Z"/><path class="debug" d="M0 0H2V2Z"/></g>
        </svg>
        """#
        let result = try await run(svg, .init(mode: .unused), plugins: ["removeStyleElement": [:]], multipass: true)
        let output = try SVGDocument.text(result.data)
        #expect(output.contains("class=\"parent\""))
        #expect(output.contains("class=\"main accent a:b\""))
        #expect(!output.contains("debug") && !output.contains("root-unused"))
        #expect(output.contains("fill:red"))
    }

    @Test func unusedRemovalRetainsUncertainSelectorsAndScriptReferences() async throws {
        let styles = [
            "<style>[class*='art']{fill:red}</style>",
            "<script>document.querySelector('.art')</script>",
            "<style>@import 'https://example.invalid/paint.css';</style>",
            "<g onclick=\"handle(event)\"></g>"
        ]
        for embedded in styles {
            let svg = "<svg xmlns=\"http://www.w3.org/2000/svg\">" + embedded + "<path class=\"art spare\" d=\"M0 0H5V5Z\"/></svg>"
            let result = try await run(svg, .init(mode: .unused), multipass: true)
            #expect(try SVGDocument.text(result.data).contains("class=\"art spare\""))
            #expect(result.warnings?.contains { $0.contains("kept all classes") } == true)
        }
    }

    @Test func staticInliningPrecedesDeletionAndDynamicStylesStayIntact() async throws {
        let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" width="20" height="20">
          <style>.ink{fill:#a24221}.ink.accent{fill:#0022cc}</style>
          <rect class="ink accent" width="20" height="10"/><rect class="ink" y="10" width="20" height="10"/>
        </svg>
        """
        let result = try await run(svg, .init(mode: .all, inlineStyles: true), plugins: ["removeStyleElement": [:]])
        let output = try SVGDocument.text(result.data)
        #expect(!output.contains("class=") && !output.contains("<style>"))
        #expect(output.contains("style=\"fill:#0022cc\"") && output.contains("style=\"fill:#a24221\""))
        let dynamic = svg.replacingOccurrences(of: ".ink{fill:#a24221}", with: ".ink{fill:#a24221}.ink:hover{fill:green}")
        let fallback = try await run(dynamic, .init(mode: .all, inlineStyles: true), plugins: ["removeStyleElement": [:]], multipass: true)
        let retained = try SVGDocument.text(fallback.data)
        #expect(retained.contains(".ink:hover") && retained.contains("class=\"ink accent\""))
        #expect(!retained.contains("style="))
        #expect(fallback.warnings?.contains { $0.contains("could not safely inline") } == true)
    }

    @Test func classPresetAndOverridesRoundTripAndPlainSVGOUsesItsOfficialRemoveAttrsPlugin() throws {
        var workspace = Optimisation()
        workspace.cssClasses = .init(mode: .all)
        let json = try SVGOJSON.encode(workspace, includingPluginDependencies: true)
        #expect(String(decoding: json, as: UTF8.self).contains("removeAttrs"))
        #expect(try SVGOJSON.decode(json) == workspace)
        var preserve = Overrides()
        preserve.cssClasses = .init()
        #expect(preserve.applying(to: workspace).classOptions.mode == .preserve)
        let library = PresetLibrary(presets: [.init(name: "Class test", configuration: workspace)])
        let encoded = try JSONEncoder().encode(library)
        #expect(try JSONDecoder().decode(PresetLibrary.self, from: encoded).upgradedPresets() == library.presets)
        workspace.cssClasses = .init(mode: .unused)
        #expect(throws: SVGError.self) { try SVGOJSON.encode(workspace) }
    }

    @Test func classEditsUseSelectedElementsAndKeepOtherEditsAndAttributes() throws {
        let source = Data(#"<svg xmlns="http://www.w3.org/2000/svg"><g class="art spare" id="g"><path class="art" d="M0 0H1V1Z"/><rect class="untouched" width="10" height="10"/></g></svg>"#.utf8)
        let paint = try SVGElementEditing.applying(.set(["0.0": [.fill: "#FF4400"]]), to: source, history: .init())
        let result = try SVGElementEditing.applying(.removeClasses(["0", "0.0"], names: ["art"]), to: paint.data, history: paint.history)
        let output = try SVGDocument.text(result.data)
        #expect(output.contains("class=\"spare\"") && output.contains("class=\"untouched\""))
        #expect(!output.contains("class=\"art\""))
        #expect(output.contains("id=\"g\"") && output.contains("fill: #FF4400"))
        #expect(result.history == paint.history)
        let all = try SVGElementEditing.applying(.removeClasses(["0"], names: nil), to: result.data, history: result.history)
        #expect(!all.data.elementsEqual(result.data))
        #expect(throws: SVGError.self) {
            try SVGElementEditing.applying(.removeClasses(["99"], names: nil), to: source, history: .init())
        }
    }

    @Test func settingHelpIsDefinedForEveryPluginAndClassMode() {
        #expect(Set(Plugin.catalog.map(\.id)).count == Plugin.catalog.count)
        #expect(Plugin.catalog.allSatisfy { !$0.label.isEmpty && $0.help.count > 20 })
        #expect(CSSClassOptions.Mode.allCases.allSatisfy { !$0.help.isEmpty })
        #expect(Plugin.catalog.first { $0.id == "inlineStyles" }?.parameterHelp?.contains("onlyMatchedOnce") == true)
    }
}
