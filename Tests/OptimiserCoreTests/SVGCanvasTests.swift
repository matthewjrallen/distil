import Foundation
@testable import OptimiserCore
import Testing

struct SVGCanvasTests {
    private func plan(_ request: SVGCanvas.Request, viewBox: String,
                      artwork: SVGCanvas.Artwork = .init(), width: String? = "240", height: String? = "120",
                      responsive: Bool = false) throws -> SVGCanvas.Plan {
        let attributes = SVGCanvas.Attributes(viewBox: viewBox, width: width, height: height)
        let current = SVGCanvas.Info(attributes: attributes, preserveAspectRatio: nil, hasInlineViewportSize: false)
        return try SVGCanvas.plan(request, current: current, baseline: attributes, original: attributes,
                                  artwork: artwork, prefersResponsive: responsive)
    }

    @Test func squareExtendsLandscapePortraitAndNonZeroOrigins() throws {
        var request = SVGCanvas.Request()
        request.aspect = .square
        #expect(try plan(request, viewBox: "0 0 240 120").box.viewBox == "0 -60 240 240")
        #expect(try plan(request, viewBox: "0 0 120 240").box.viewBox == "-60 0 240 240")
        #expect(try plan(request, viewBox: "-20 75 240 120").box.viewBox == "-20 15 240 240")
        #expect(try plan(request, viewBox: "15.5 -9.25 90.5 181").box.viewBox == "-29.75 -9.25 181 181")
    }

    @Test func presetsPreserveRequestedRatioAndContainTheStartingCanvasAndPadding() throws {
        var request = SVGCanvas.Request()
        request.padding = .init(top: 25, right: 9, bottom: 7, left: 13)
        request.units = .percent
        request.customRatio = 1.75
        let expected: [SVGCanvas.Aspect: Double] = [
            .original: 2, .square: 1, .fourThree: 4/3, .threeTwo: 3/2, .wide: 16/9,
            .threeFour: 3/4, .twoThree: 2/3, .tall: 9/16, .custom: 1.75
        ]
        let source = SVGCanvas.Box(x: -20, y: 40, width: 240, height: 120)
        let padded = SVGCanvas.Box(x: -51.2, y: 10, width: 292.8, height: 158.4)
        for (aspect, ratio) in expected {
            request.aspect = aspect
            let result = try plan(request, viewBox: source.viewBox).box
            #expect(abs(result.ratio - ratio) < 0.00000001)
            #expect(result.contains(source))
            #expect(result.contains(padded))
            #expect(abs(result.width - padded.width) < 0.00001 || abs(result.height - padded.height) < 0.00001)
        }
        request.aspect = .natural
        #expect(try plan(request, viewBox: source.viewBox).box.contains(padded))
        request.units = .units
        request.padding = .init(uniform: 10)
        #expect(try plan(request, viewBox: source.viewBox).box.viewBox == "-30 30 260 140")
    }

    @Test func everyAnchorPositionsArtworkWithinIdenticalCommonDimensions() throws {
        var request = SVGCanvas.Request()
        request.sizing = .common
        request.width = 300
        request.height = 220
        for alignment in SVGCanvas.Alignment.allCases {
            request.alignment = alignment
            let box = try plan(request, viewBox: "-50 25 100 60").box
            #expect(box.x == -50 - Double(alignment.rawValue % 3) * 100)
            #expect(box.y == 25 - Double(alignment.rawValue / 3) * 80)
            #expect(box.width == 300 && box.height == 220)
        }
        request.alignment = .centre
        request.offsetX = 9
        request.offsetY = -4
        #expect(try plan(request, viewBox: "-50 25 100 60").box.viewBox == "-159 -51 300 220")
    }

    @Test func customAndBulkSizesRejectClippingUnlessCropIsExplicit() throws {
        var request = SVGCanvas.Request()
        request.sizing = .common
        request.width = 200
        request.height = 200
        #expect(throws: SVGError.self) { try plan(request, viewBox: "0 0 240 120") }
        request.mode = .custom
        #expect(throws: SVGError.self) { try plan(request, viewBox: "0 0 240 120") }
        let artwork = SVGCanvas.Artwork(box: .init(x: 60, y: 20, width: 120, height: 80))
        #expect(try plan(request, viewBox: "0 0 240 120", artwork: artwork).box.contains(try #require(artwork.box)))
        request.mode = .crop
        request.x = 150
        request.y = 50
        let crop = try plan(request, viewBox: "0 0 240 120", artwork: artwork)
        #expect(crop.requiresConfirmation)
        #expect(crop.warnings.first?.contains("clip") == true)
        request.width = 0
        #expect(throws: SVGError.self) { try plan(request, viewBox: "0 0 240 120", artwork: artwork) }
    }

    @Test func missingViewBoxDerivesFromAbsoluteDimensionsAndResponsiveDimensionsArePreserved() throws {
        let fixed = SVGCanvas.Attributes(width: "240px", height: "90.5")
        #expect(fixed.box?.viewBox == "0 0 240 90.5")
        let percent = SVGCanvas.Attributes(width: "100%", height: "20em")
        #expect(percent.box == nil)
        var request = SVGCanvas.Request()
        request.aspect = .square
        #expect(try plan(request, viewBox: "-5 4 240 120", width: "100%", height: "20em").attributes.width == "100%")
        #expect(try plan(request, viewBox: "-5 4 240 120", width: nil, height: nil).attributes.width == nil)
        #expect(try plan(request, viewBox: "-5 4 240 120", responsive: true).attributes.height == nil)
        request.dimensionMode = .preserve
        #expect(try plan(request, viewBox: "0 0 240 120").warnings.contains { $0.contains("different ratio") })
        request.dimensionMode = .custom
        request.attributeWidth = "29.5px"
        request.attributeHeight = "60%"
        #expect(try plan(request, viewBox: "0 0 240 120").attributes.height == "60%")
        request.attributeWidth = "Infinity"
        #expect(throws: SVGError.self) { try plan(request, viewBox: "0 0 240 120") }
    }

    @Test func replacingTheViewBoxKeepsNestedGeometryAndPreserveAspectRatio() throws {
        let data = Data(##"<svg xmlns="http://www.w3.org/2000/svg" width="240" height="120" viewBox="-20 -10 240 120" preserveAspectRatio="xMaxYMin slice"><svg x="23" y="12" width="80" height="20" viewBox="1 3 19 33"><path d="M2 4h13v18z" fill="#010204" transform="scale(2)"/></svg></svg>"##.utf8)
        let old = try SVGCanvas.inspect(data)
        var request = SVGCanvas.Request()
        request.aspect = .square
        let attrs = try SVGCanvas.plan(request, current: old, baseline: old.attributes, original: old.attributes,
                                       artwork: .init(), prefersResponsive: false).attributes
        let changed = try SVGCanvas.replacing(attrs, in: data)
        let (_, before) = try SVGDocument.parse(data)
        let (_, after) = try SVGDocument.parse(changed)
        #expect(before.children?.map(\.xmlString) == after.children?.map(\.xmlString))
        #expect(try SVGCanvas.inspect(changed).preserveAspectRatio == "xMaxYMin slice")
        #expect(try SVGCanvas.inspect(changed).attributes.viewBox == "-20 -70 240 240")
        #expect(try SVGCanvas.replacing(attrs, in: changed) == changed)
    }

    @Test func relativeGeometryRequiresReviewEvenWithoutAnArtworkMeasurement() throws {
        let source = Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="200" height="100" viewBox="0 0 200 100"><circle cx="50%" cy="50" r="18"/></svg>"#.utf8)
        let info = try SVGCanvas.inspect(source)
        var request = SVGCanvas.Request()
        request.aspect = .square
        let change = try SVGCanvas.plan(request, current: info, baseline: info.attributes, original: info.attributes,
                                        artwork: .init(), prefersResponsive: false)
        #expect(change.requiresConfirmation)
        #expect(change.warnings.contains { $0.contains("depends on the viewport") })
    }
}
