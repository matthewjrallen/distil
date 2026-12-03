import AppKit
import SwiftUI

struct SourceEditor: NSViewRepresentable {
    @Binding var text: String
    var editable: Bool

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var binding: Binding<String>
        init(binding: Binding<String>) { self.binding = binding }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            binding.wrappedValue = view.string
            Self.highlight(view)
            view.enclosingScrollView?.verticalRulerView?.needsDisplay = true
        }

        private static let rules: [(NSRegularExpression, NSColor)] = [
            (#"</?[A-Za-z_:][\w:.-]*"#, NSColor.systemTeal),
            (#"\b[A-Za-z_:][\w:.-]*(?=\s*=)"#, NSColor.systemIndigo),
            (#""[^"]*"|'[^']*'"#, NSColor.systemOrange),
            (#"<!--[\s\S]*?-->"#, NSColor.secondaryLabelColor)
        ].compactMap { pattern, colour in
            (try? NSRegularExpression(pattern: pattern)).map { ($0, colour) }
        }

        static func highlight(_ view: NSTextView) {
            guard let storage = view.textStorage, storage.length < 600_000 else { return }
            let range = NSRange(location: 0, length: storage.length)
            storage.beginEditing()
            storage.addAttribute(.foregroundColor, value: NSColor.labelColor, range: range)
            for (expression, colour) in rules {
                for match in expression.matches(in: view.string, range: range) {
                    storage.addAttribute(.foregroundColor, value: colour, range: match.range)
                }
            }
            storage.endEditing()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(binding: $text) }

    func makeNSView(context: Context) -> NSScrollView {
        Self.makeScrollView(coordinator: context.coordinator)
    }

    static func makeScrollView(coordinator: Coordinator) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        guard let editor = scroll.documentView as? NSTextView else { return scroll }
        editor.delegate = coordinator
        editor.isRichText = false
        editor.usesFindBar = true
        editor.isIncrementalSearchingEnabled = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.allowsUndo = true
        // Initialise the layout manager used by the line number ruler before sizing the document.
        _ = editor.layoutManager
        editor.isHorizontallyResizable = true
        editor.minSize = .zero
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.autoresizingMask = []
        editor.textContainer?.widthTracksTextView = false
        editor.textContainer?.containerSize = editor.maxSize
        editor.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        editor.textContainerInset = NSSize(width: 10, height: 10)
        scroll.hasHorizontalScroller = true
        let ruler = LineNumberRuler(scrollView: scroll, orientation: .verticalRuler)
        ruler.clientView = editor
        ruler.ruleThickness = 46
        scroll.verticalRulerView = ruler
        scroll.hasVerticalRuler = true
        scroll.rulersVisible = true
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let editor = scroll.documentView as? NSTextView else { return }
        context.coordinator.binding = $text
        editor.isEditable = editable
        if editor.string != text {
            editor.string = text
            editor.undoManager?.removeAllActions()
            Coordinator.highlight(editor)
            scroll.verticalRulerView?.needsDisplay = true
        }
    }
}

private final class LineNumberRuler: NSRulerView {
    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let text = clientView as? NSTextView, let manager = text.layoutManager,
              let container = text.textContainer, let scrollView else { return }
        let visible = scrollView.contentView.bounds
        let textOrigin = text.textContainerOrigin
        let rect = visible.offsetBy(dx: -textOrigin.x, dy: -textOrigin.y)
        let glyphs = manager.glyphRange(forBoundingRect: rect, in: container)
        let source = text.string as NSString
        let start = glyphs.location < manager.numberOfGlyphs ? manager.characterIndexForGlyph(at: glyphs.location) : 0
        let firstLine = start > 0 ? source.substring(to: start).utf16.filter { $0 == 10 }.count + 1 : 1
        var index = firstLine
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor
        ]
        manager.enumerateLineFragments(forGlyphRange: glyphs) { _, used, _, _, _ in
            let label = String(index) as NSString
            let size = label.size(withAttributes: attributes)
            label.draw(at: NSPoint(x: self.ruleThickness - size.width - 8,
                                  y: used.minY + textOrigin.y - visible.minY + 1), withAttributes: attributes)
            index += 1
        }
    }
}
