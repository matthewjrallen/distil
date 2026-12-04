import Foundation
import OptimiserCore

struct CanvasFormValues: Equatable, Sendable {
    enum Field: Hashable, Sendable {
        case width, height, x, y, ratio, offsetX, offsetY, top, right, bottom, left
    }

    enum PaddingMode: String, CaseIterable, Identifiable, Sendable {
        case uniform = "Uniform", axes = "Horizontal / Vertical", sides = "Individual"
        var id: Self { self }
    }

    var request: SVGCanvas.Request
    var paddingMode: PaddingMode
    private var fields: [Field: String]

    init(_ request: SVGCanvas.Request) {
        self.request = request
        let padding = request.padding
        if padding.top == padding.bottom && padding.left == padding.right {
            paddingMode = padding.top == padding.left ? .uniform : .axes
        } else {
            paddingMode = .sides
        }
        let values: [Field: Double?] = [
            .width: request.width, .height: request.height, .x: request.x, .y: request.y, .ratio: request.customRatio,
            .offsetX: request.offsetX, .offsetY: request.offsetY, .top: padding.top, .right: padding.right,
            .bottom: padding.bottom, .left: padding.left
        ]
        fields = values.compactMapValues { $0.map(SVGCanvas.number) }
    }

    subscript(_ key: Field) -> String {
        get { fields[key, default: ""] }
        set { fields[key] = newValue }
    }

    func positive(_ field: Field) -> Double? {
        guard let value = try? numeric(field), value > 0 else { return nil }
        return value
    }

    func validated() throws -> SVGCanvas.Request {
        var result = request
        result.customRatio = try numeric(.ratio)
        let exact = request.mode == .custom || request.mode == .crop || request.sizing == .common
        result.width = exact ? try numeric(.width) : nil
        result.height = exact ? try numeric(.height) : nil
        result.x = exact ? try numeric(.x) : nil
        result.y = exact ? try numeric(.y) : nil
        result.offsetX = try numeric(.offsetX) ?? 0
        result.offsetY = try numeric(.offsetY) ?? 0
        let top = try numeric(.top) ?? 0
        switch paddingMode {
        case .uniform: result.padding = .init(uniform: top)
        case .axes:
            let horizontal = try numeric(.left) ?? 0
            result.padding = .init(top: top, right: horizontal, bottom: top, left: horizontal)
        case .sides:
            result.padding = try .init(top: top, right: numeric(.right) ?? 0,
                                       bottom: numeric(.bottom) ?? 0, left: numeric(.left) ?? 0)
        }
        return result
    }

    mutating func linkPadding() {
        for field in [Field.right, .bottom, .left] { self[field] = self[.top] }
        paddingMode = paddingMode == .uniform ? .sides : .uniform
    }

    private func numeric(_ key: Field) throws -> Double? {
        let text = self[key].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if let value = Double(text), value.isFinite { return value }
        if let value = try? Double(text, format: .number), value.isFinite { return value }
        throw SVGError.message("Enter finite numbers for the canvas, padding and offsets.")
    }
}
