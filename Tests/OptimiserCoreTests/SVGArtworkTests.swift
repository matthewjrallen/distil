import Foundation
import Testing
@testable import OptimiserCore

struct SVGArtworkTests {
    @Test func capturesRatioFromEitherAxisAndLeavesUnlockedPartnerAlone() {
        let box = SVGCanvas.Box(x: -12.25, y: 7.5, width: 120, height: 80)
        let captured = SVGArtwork.RatioLock(ratio: 2)
        #expect(captured.dimensions(35.5, axis: .height, in: box) == (71, 35.5))
        #expect(captured.dimensions(55, axis: .width, in: box) == (55, 27.5))
        let unlocked = SVGArtwork.RatioLock(enabled: false)
        #expect(unlocked.dimensions(22.75, axis: .width, in: box) == (22.75, 80))
        #expect(unlocked.dimensions(63, axis: .height, in: box) == (120, 63))
    }

    @Test func resizesAroundTheChosenAnchorAndResetsSizeAndPositionIndependently() {
        let base = SVGCanvas.Box(x: -14, y: 22, width: 35, height: 28)
        var transform = SVGArtwork.Transform()
        transform.resize(base, width: 70, height: 14, anchor: .centre)
        #expect(transform.bounds(base) == .init(x: -31.5, y: 29, width: 70, height: 14))
        let canvas = SVGCanvas.Box(x: -100, y: -50, width: 200, height: 100)
        transform.align(base, in: canvas, to: .bottomRight)
        #expect(transform.bounds(base) == .init(x: 30, y: 36, width: 70, height: 14))
        let positioned = transform
        transform.resetPosition()
        #expect(transform.bounds(base) == .init(x: -31.5, y: 29, width: 70, height: 14))
        transform = positioned
        transform.resetSize()
        #expect(transform.bounds(base).width == base.width)
        #expect(transform.bounds(base).height == base.height)
        #expect(transform.positionX == positioned.positionX)
        #expect(transform.positionY == positioned.positionY)
    }

    @Test func repeatedChangesKeepPathDataSelectorsAndDefinitions() throws {
        let original = Data(#"""
            <svg xmlns="http://www.w3.org/2000/svg" viewBox="-24.5 4.75 100 70">
                <title>Mark</title>
                <style>svg &gt; g:first-of-type { fill: url(#paint) }</style>
                <defs><linearGradient id="paint"><stop stop-color="#abc"/></linearGradient></defs>
                <g id="shape" transform="rotate(15)" clip-path="url(#clip)"><path d="M-1 2h4v8z"/></g>
                <clipPath id="clip"><rect width="20" height="20"/></clipPath>
            </svg>
            """#.utf8)
        var current = original
        let base = SVGCanvas.Box(x: -1, y: 2, width: 4, height: 8)
        var transform = SVGArtwork.Transform()
        for dimension in 1...20 {
            let previous = transform
            transform.resize(base, width: Double(dimension) + 0.25, height: Double(dimension) + 0.5, anchor: .topLeft)
            current = try SVGArtwork.replacing(previous, with: transform, in: current)
            #expect(transform.bounds(base).x == base.x)
            #expect(transform.bounds(base).y == base.y)
            #expect(try SVGDocument.text(current).components(separatedBy: "matrix(").count == 2)
        }
        let text = try SVGDocument.text(current)
        #expect(text.contains(#"d="M-1 2h4v8z""#))
        #expect(text.contains(#"rotate(15)"#))
        #expect(text.contains("linearGradient"))
        #expect(text.contains("clip-path"))
        #expect(try SVGCanvas.inspect(current).attributes == SVGCanvas.inspect(original).attributes)
        let restored = try SVGArtwork.replacing(transform, with: .init(), in: current)
        #expect(try SVGDocument.text(restored).contains(#"transform="rotate(15)""#))
        #expect(try !SVGDocument.text(restored).contains("matrix("))
    }

    @Test func blocksTransformsThatCouldBeOverriddenOrAppliedTwice() throws {
        var transform = SVGArtwork.Transform()
        transform.scaleX = 2
        let examples = [
            #"<style>rect { transform: scale(2) }</style><rect width="10" height="10"/>"#,
            #"<style>[transform] { fill: blue }</style><rect width="10" height="10"/>"#,
            ##"<rect id="shape" width="10" height="10"/><use href="#shape"/>"##,
            #"<g><path vector-effect="non-scaling-stroke" d="M0 0h10"/></g>"#
        ]
        for body in examples {
            let data = Data(("<svg xmlns=\"http://www.w3.org/2000/svg\">" + body + "</svg>").utf8)
            #expect(throws: SVGError.self) { try SVGArtwork.replacing(.init(), with: transform, in: data) }
        }
    }

    @Test func resetColoursRestoresPaintAttributesAndPathPaintWithoutOtherProperties() throws {
        let original = Data(#"<svg xmlns="http://www.w3.org/2000/svg" fill="red"><rect width="50" height="30" stroke="blue"/></svg>"#.utf8)
        let documentEdit = try SVGDocument.editing(original, with: .replacePaint(old: "blue", new: "lime", throughout: true))
        let history = try SVGElementEditing.trackingPaint(from: original, to: documentEdit, history: .init())
        let withoutRootFill = try SVGDocument.editing(documentEdit, with: .attribute(name: "fill", value: nil))
        let further = try SVGElementEditing.trackingPaint(from: documentEdit, to: withoutRootFill, history: history)
        let pathEdit = try SVGElementEditing.applying(.set(["0": [.fill: "#FF00AA", .opacity: "0.4"]]),
                                                      to: withoutRootFill, history: further)
        #expect(pathEdit.history.hasColourEdits)
        let reset = try SVGElementEditing.applying(.resetColours, to: pathEdit.data, history: pathEdit.history)
        let text = try SVGDocument.text(reset.data)
        #expect(text.contains(#"fill="red""#))
        #expect(text.contains(#"stroke="blue""#))
        #expect(!text.contains("FF00AA"))
        #expect(text.contains("opacity: 0.4 !important"))
        #expect(!reset.history.hasColourEdits)
        #expect(reset.history.editedElements == ["0"])
    }
}
