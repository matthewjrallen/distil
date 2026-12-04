import Foundation
@testable import OptimiserCore
import Testing

struct SVGElementEditingTests {
    private func fixture() throws -> Data {
        try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "Fixtures/path-editor.svg"))
    }

    @Test func editsUseStructuralPathsAndLeaveOtherDeclarationsAndDefinitionsAlone() throws {
        let input = try fixture()
        let result = try SVGElementEditing.applying(.set([
            "0.1.0": [.fill: "#F00F0080", .stroke: "inherit"],
            "0.2": [.fill: "none", .fillOpacity: "0.5"]
        ]), to: input, history: .init())
        let (document, _) = try SVGDocument.parse(result.data)
        let path = try #require(document.nodes(forXPath: "//*[@id='behind']").first as? XMLElement)
        let style = try #require(path.attribute(forName: "style")?.stringValue)
        #expect(style.contains("fill: #F00F0080 !important"))
        #expect(style.contains("stroke: inherit !important"))
        #expect(style.contains("--example: '&;'"))
        #expect(style.contains("opacity: .9"))
        let gradient = try #require(document.nodes(forXPath: "//*[@id='gradient']").first as? XMLElement)
        #expect(gradient.attribute(forName: "fill")?.stringValue == "url(#fade)")
        #expect(gradient.attribute(forName: "style")?.stringValue?.contains("fill-opacity: 0.5") == true)
        let other = try #require(document.nodes(forXPath: "//*[@id='other']").first as? XMLElement)
        #expect(other.attribute(forName: "style") == nil)
        #expect(result.history.editedElements == ["0.1.0", "0.2"])
        #expect(throws: SVGError.self) {
            try SVGElementEditing.applying(.set(["0.7": [.fill: "#FFFFFF"]]), to: input, history: .init())
        }
    }

    @Test func resetsRestorePriorDeclarationsWithoutRevertingOtherEdits() throws {
        let input = try fixture()
        let first = try SVGElementEditing.applying(.set(["0.1.0": [.opacity: "0.4", .strokeWidth: "5"]]),
                                                  to: input, history: .init())
        let second = try SVGElementEditing.applying(.set(["0.1.0": [.opacity: "0.7"], "1": [.fill: "currentColor"]]),
                                                   to: first.data, history: first.history)
        let titled = try SVGDocument.editing(second.data, with: .element(name: "title", value: "A retained title"))
        let partial = try SVGElementEditing.applying(.reset(["0.1.0"]), to: titled, history: second.history)
        let text = try SVGDocument.text(partial.data)
        #expect(text.contains("stroke-width: 2"))
        #expect(text.contains("opacity: .9"))
        #expect(text.contains("A retained title"))
        #expect(text.contains("fill: currentColor !important"))
        #expect(partial.history.editedElements == ["1"])
        let reset = try SVGElementEditing.applying(.reset(nil), to: partial.data, history: partial.history)
        #expect(reset.history.editedElements.isEmpty)
        #expect(try !SVGDocument.text(reset.data).contains("fill: currentColor !important"))
    }
}
