import AppKit
import OptimiserCore
import SwiftUI

struct PathEditor: View {
    typealias Property = SVGElementEditing.Property

    let asset: SVGAsset
    let model: WorkspaceModel
    @State private var editor = PathEditorState()
    @State private var showElements = true
    @State private var applying = false
    @State private var replacement: PalettePaint?
    @State private var replacementHex = ""
    @State private var selectedOnly = false

    private var selected: [PathElement] { editor.elements.filter { editor.selection.contains($0.id) } }
    private var ready: Bool { editor.data == asset.working && !applying }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            HStack(spacing: 0) {
                ZStack {
                    canvasBackground
                    PathEditorPreview(source: asset.working, editor: editor,
                                      selection: editor.selection, zoom: editor.zoom, fit: editor.fit)
                        .accessibilityHidden(true)
                    if let error = editor.error {
                        ContentUnavailableView(error, systemImage: "exclamationmark.triangle")
                    } else if editor.data == nil {
                        ProgressView("Loading elements…").padding().background(.regularMaterial, in: .rect(cornerRadius: 10))
                    }
                }
                Divider()
                sidePanel.frame(width: 240)
            }
        }
        .sheet(item: $replacement) { paint in
            replacementSheet(paint)
        }
    }

    private var canvasBackground: some View {
        Group {
            switch model.preferences.background {
            case "White": Color.white
            case "Black": Color.black
            default: Checkerboard()
            }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 9) {
            Button("Reset to Original") { model.requestReset(.allEdits, for: [asset]) }
                .disabled(!model.canReset(.allEdits, in: [asset]))
            Button { showElements.toggle() } label: {
                Label("Elements", systemImage: "square.3.layers.3d")
            }.help(showElements ? "Hide element hierarchy" : "Show element hierarchy")
                .accessibilityValue(showElements ? "Shown" : "Hidden")
            Menu {
                Button("Select All Elements") { editor.selection = Set(editor.elements.map(\.id)) }
                Button("Deselect All") { editor.selection.removeAll() }.disabled(editor.selection.isEmpty)
                Divider()
                Button("Reset Selected Appearance") { submit(.reset(editor.selection)) }
                    .disabled(!ready || asset.elementEdits.editedElements.isDisjoint(with: editor.selection))
                Button("Reset All Appearance Edits") { submit(.reset(nil)) }
                    .disabled(!ready || asset.elementEdits.editedElements.isEmpty)
            } label: {
                Image(systemName: "ellipsis.circle")
            }.menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Element actions")
            Spacer(minLength: 4)
            if !editor.selection.isEmpty {
                Text("\(editor.selection.count) selected").font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).accessibilityIdentifier("pathSelectionCount")
            }
            Button("Fit") { editor.zoom = 1; editor.fit += 1 }
            Slider(value: $editor.zoom, in: 0.25...5).frame(width: 65)
                .accessibilityLabel("Editing preview zoom")
                .help("Scroll or Option-drag to pan. Click Fit to centre the artwork.")
            Text(editor.zoom.formatted(.percent.precision(.fractionLength(0))))
                .monospacedDigit().font(.caption).frame(width: 36)
        }
        .padding(9)
    }

    private var sidePanel: some View {
        VSplitView {
            if showElements {
                ElementHierarchy(elements: editor.elements, selection: $editor.selection)
                    .frame(minHeight: 92, idealHeight: 175)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    if !selected.isEmpty {
                        properties(selected).disabled(!ready)
                        Divider()
                    }
                    palette
                }.padding(12)
            }.frame(minHeight: 100)
        }.background(.background)
    }

    private func properties(_ elements: [PathElement]) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(elements.count == 1 ? elements[0].title : "Selected Elements").font(.headline)
            if elements.contains(where: { $0.type == "g" }) {
                Text("Children can inherit group paint. Group opacity affects all artwork inside the group.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            classControls(elements)
            paintControl("Fill", .fill, elements)
            paintControl("Stroke", .stroke, elements)
            numberControl("Stroke width", .strokeWidth, elements)
            DisclosureGroup("Opacity") {
                VStack(spacing: 7) {
                    numberControl("Element", .opacity, elements)
                    numberControl("Fill", .fillOpacity, elements)
                    numberControl("Stroke", .strokeOpacity, elements)
                }.padding(.top, 6)
            }
            HStack {
                Text("Visibility")
                Spacer()
                let states = Set(elements.map(\.visible))
                Menu(states.count > 1 ? "Mixed" : states.contains(true) ? "Visible" : "Hidden") {
                    Button("Visible") { set(.visibility, "visible") }
                    Button("Hidden") { set(.visibility, "hidden") }
                    Button("Inherited") { set(.visibility, "inherit") }
                }.fixedSize()
            }.font(.callout)
        }.id(editor.selection)
    }

    private func classControls(_ elements: [PathElement]) -> some View {
        let classes = Set(elements.flatMap(\.classes)).sorted()
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("CSS Classes").font(.callout.weight(.medium))
                Spacer()
                if !classes.isEmpty {
                    Button("Remove All") { submit(.removeClasses(editor.selection, names: nil)) }
                        .controlSize(.small)
                        .help("Remove class attributes from the selected elements. Styling and scripts may depend on them.")
                }
            }
            if classes.isEmpty {
                Text("No classes assigned").font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(classes, id: \.self) { name in
                    let count = elements.count { $0.classes.contains(name) }
                    HStack {
                        Text(name).font(.system(.caption, design: .monospaced)).lineLimit(1).help(name)
                        if elements.count > 1 {
                            Text(count == elements.count ? "Shared" : "\(count) of \(elements.count)")
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            submit(.removeClasses(editor.selection, names: [name]))
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                        }.buttonStyle(.borderless)
                            .accessibilityLabel("Remove class \(name)")
                            .help("Remove \(name) from the selected elements that use it.")
                    }.padding(.horizontal, 6).padding(.vertical, 3)
                        .background(.quaternary, in: .rect(cornerRadius: 5))
                }
            }
        }
    }

    private func paintControl(_ title: String, _ property: Property, _ elements: [PathElement]) -> some View {
        let values = elements.compactMap { $0[property] }
        let first = uniform(values.map(\.display))
        let origin = uniform(values.map(\.origin)) ?? "Mixed sources"
        let reference = values.contains { $0.kind == "reference" }
        return PathPaintControl(title: title, value: first, detail: uniform(values.map(\.label)) ?? "Mixed colours",
                                origin: origin, hasReference: reference, onCommit: { set(property, $0) })
    }

    private func numberControl(_ title: String, _ property: Property, _ elements: [PathElement]) -> some View {
        PathValueField(title: title, value: uniform(elements.compactMap { $0[property]?.value })) { value in
            set(property, value)
        }
    }

    private var palette: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Document Colours").font(.headline)
            if editor.palette.isEmpty {
                Text(editor.data == nil ? "Waiting for preview…" : "No selectable elements use a paint colour.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(editor.palette) { paint in
                HStack(spacing: 6) {
                    paintSwatch(paint.hex, kind: paint.kind)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(paint.label).font(.system(.caption, design: .monospaced)).lineLimit(1)
                        if let qualifier = paint.qualifier {
                            Text(qualifier).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }.help(paint.label)
                    Spacer(minLength: 2)
                    Text(paint.targets.count.formatted()).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .accessibilityLabel("\(paint.targets.count) matching elements")
                    Menu {
                        Button("Select Matching Elements") {
                            editor.selection = Set(paint.targets.keys)
                            showElements = true
                        }
                        Button("Copy Colour Value") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(paint.hex ?? paint.label, forType: .string)
                        }
                        if paint.hex != nil {
                            Divider()
                            Button("Replace in Document…") { beginReplacement(paint, selectedOnly: false) }.disabled(!ready)
                            Button("Replace in Selection…") { beginReplacement(paint, selectedOnly: true) }
                                .disabled(!ready || editor.selection.isDisjoint(with: paint.targets.keys))
                            Button("Convert Matches to currentColor") { replace(paint, with: "currentColor", selectedOnly: false) }
                                .disabled(!ready)
                            Button("Convert Selected Matches to currentColor") { replace(paint, with: "currentColor", selectedOnly: true) }
                                .disabled(!ready || editor.selection.isDisjoint(with: paint.targets.keys))
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }.menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Actions for \(paint.label)")
                }
            }
        }
    }

    private func replacementSheet(_ paint: PalettePaint) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(selectedOnly ? "Replace Colour in Selection" : "Replace Document Colour").font(.headline)
            HStack {
                Text(paint.label)
                Image(systemName: "arrow.right")
                TextField("Replacement hex", text: $replacementHex).textFieldStyle(.roundedBorder)
            }
            HStack {
                Spacer()
                Button("Cancel") { replacement = nil }.keyboardShortcut(.cancelAction)
                Button("Replace") {
                    guard let hex = PathColour.hex(replacementHex) else { return }
                    replacement = nil
                    replace(paint, with: hex, selectedOnly: selectedOnly)
                }.keyboardShortcut(.defaultAction).disabled(PathColour.hex(replacementHex) == nil || !ready)
            }
        }.padding(20).frame(width: 370)
    }

    private func beginReplacement(_ paint: PalettePaint, selectedOnly: Bool) {
        self.selectedOnly = selectedOnly
        replacementHex = paint.hex ?? ""
        replacement = paint
    }

    private func replace(_ paint: PalettePaint, with value: String, selectedOnly: Bool) {
        submit(paint.replacing(with: value, within: selectedOnly ? editor.selection : nil))
    }

    private func set(_ property: Property, _ value: String) {
        submit(.set(Dictionary(uniqueKeysWithValues: editor.selection.map { ($0, [property: value]) })))
    }

    private func submit(_ edit: SVGElementEditing.Edit) {
        guard ready else { return }
        applying = true
        Task {
            defer { applying = false }
            do { try await model.editElements(edit, in: asset) }
            catch is CancellationError {}
            catch { model.report("Appearance edit failed", error) }
        }
    }

    private func uniform<Value: Equatable>(_ values: [Value]) -> Value? {
        guard let first = values.first, values.allSatisfy({ $0 == first }) else { return nil }
        return first
    }
}

struct PalettePaint: Identifiable {
    typealias Property = SVGElementEditing.Property
    let id: String
    let label: String
    let hex: String?
    var sources: Set<String> = []
    let kind: String
    var targets: [String: Set<Property>] = [:]

    var qualifier: String? { sources.isEmpty ? nil : sources.sorted().joined(separator: " · ") }

    func replacing(with value: String, within selection: Set<String>?) -> SVGElementEditing.Edit {
        let matches = selection.map { ids in targets.filter { ids.contains($0.key) } } ?? targets
        return .set(matches.mapValues { Dictionary(uniqueKeysWithValues: $0.map { ($0, value) }) })
    }

    static func colours(in elements: [PathElement]) -> [Self] {
        var colours: [String: Self] = [:]
        for element in elements where element.type != "g" {
            for property in [Property.fill, .stroke] {
                if property == .fill, element.type == "line" { continue }
                guard let paint = element[property], !["none", "other"].contains(paint.kind) else { continue }
                let variable = paint.origin.contains("CSS variable")
                let source: String? = switch paint.kind {
                case "reference": "Paint server"
                case "currentColor": paint.hex
                default: variable ? "CSS variable" : paint.origin == "Inherited / default" ? "Inherited / default" : nil
                }
                let code = paint.hex ?? paint.display
                let id = [paint.kind, paint.display, paint.kind == "currentColor" ? code : ""].joined(separator: "|")
                let solid = paint.kind == "solid" ? paint.hex : nil
                let swatch = Self(id: id, label: paint.kind == "currentColor" ? paint.display : code, hex: solid, kind: paint.kind)
                colours[id, default: swatch].targets[element.id, default: []].insert(property)
                if let source { colours[id]?.sources.insert(source) }
            }
        }
        return colours.values.sorted { ($0.label, $0.id) < ($1.label, $1.id) }
    }
}

private struct ElementHierarchy: View {
    private struct Row: Identifiable {
        let element: PathElement
        let depth: Int
        let hasChildren: Bool
        var id: String { element.id }
    }

    let elements: [PathElement]
    @Binding var selection: Set<String>
    @State private var expanded: Set<String> = []

    var body: some View {
        let groups = Dictionary(grouping: elements, by: \.parent)
        VStack(alignment: .leading, spacing: 0) {
            Text("Elements").font(.headline).padding(.horizontal, 12).padding(.vertical, 7)
            ScrollViewReader { proxy in
                List(selection: $selection) {
                    ForEach(rows(with: nil, depth: 0, groups: groups)) { row in
                        let item = row.element
                        HStack(spacing: 5) {
                            if row.hasChildren {
                                Button {
                                    expanded.formSymmetricDifference([row.id])
                                } label: {
                                    Image(systemName: expanded.contains(row.id) ? "chevron.down" : "chevron.right")
                                        .font(.system(size: 8, weight: .semibold)).frame(width: 12, height: 16)
                                }.buttonStyle(.borderless)
                                    .accessibilityLabel(expanded.contains(row.id) ? "Collapse \(item.title)" : "Expand \(item.title)")
                            } else {
                                Spacer().frame(width: 12)
                            }
                            Image(systemName: icon(item.type)).foregroundStyle(.secondary)
                            Text(item.title).lineLimit(1)
                            Spacer(minLength: 2)
                            if let fill = item[.fill] { paintSwatch(fill.hex, kind: fill.kind).help("Fill · " + fill.label) }
                            if let stroke = item[.stroke] { paintSwatch(stroke.hex, kind: stroke.kind).help("Stroke · " + stroke.label) }
                            Image(systemName: item.visible ? "eye" : "eye.slash").foregroundStyle(.secondary)
                        }
                        .font(.caption).padding(.leading, CGFloat(row.depth) * 10)
                        .tag(item.id).id(item.id)
                        .accessibilityLabel(item.name.isEmpty ? item.kind : "\(item.kind), \(item.name)")
                        .accessibilityValue(item.visible ? "Visible" : "Hidden")
                    }
                }.listStyle(.sidebar)
                    .onChange(of: selection, initial: true) {
                        let parents = Dictionary(uniqueKeysWithValues: elements.map { ($0.id, $0.parent) })
                        for id in selection {
                            var ancestor = parents[id] ?? nil
                            while let group = ancestor {
                                expanded.insert(group)
                                ancestor = parents[group] ?? nil
                            }
                        }
                        if selection.count == 1, let id = selection.first {
                            Task { @MainActor in proxy.scrollTo(id) }
                        }
                    }
            }
        }
    }

    private func rows(with parent: String?, depth: Int, groups: [String?: [PathElement]]) -> [Row] {
        (groups[parent] ?? []).flatMap { element in
            let row = Row(element: element, depth: depth, hasChildren: groups[element.id] != nil)
            return expanded.contains(element.id) ? [row] + rows(with: element.id, depth: depth + 1, groups: groups) : [row]
        }
    }

    private func icon(_ type: String) -> String {
        switch type {
        case "g": "folder"
        case "rect": "rectangle"
        case "circle", "ellipse": "circle"
        case "line": "line.diagonal"
        default: "point.topleft.down.to.point.bottomright.curvepath"
        }
    }
}

private struct PathPaintControl: View {
    let title: String
    let value: String?
    let detail: String
    let origin: String
    let hasReference: Bool
    let onCommit: (String) -> Void
    @State private var hex = ""
    @State private var picked = Color.black
    @State private var pickerTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title).font(.callout.weight(.medium))
                Spacer()
                Menu("Paint") {
                    Button("No \(title.lowercased())") { onCommit("none") }
                    Button("currentColor") { onCommit("currentColor") }
                    Button("Inherited") { onCommit("inherit") }
                }.fixedSize().controlSize(.small).accessibilityLabel("\(title) paint type")
            }
            Text(detail + " · " + origin).font(.caption).foregroundStyle(.secondary).lineLimit(2).help(detail)
            HStack(spacing: 6) {
                ColorPicker(title, selection: $picked, supportsOpacity: true)
                    .labelsHidden().accessibilityLabel("\(title) colour picker")
                TextField(value == nil ? "Mixed" : "Hex colour", text: $hex)
                    .textFieldStyle(.roundedBorder).font(.system(.caption, design: .monospaced))
                    .accessibilityLabel("\(title) hex colour")
                    .onSubmit(applyHex)
                Button {
                    applyHex()
                } label: {
                    Image(systemName: "checkmark")
                }.controlSize(.small).help(hasReference ? "Replace paint server with a solid colour" : "Apply hex colour")
                    .accessibilityLabel("Apply \(title.lowercased()) colour").disabled(PathColour.hex(hex) == nil)
            }
            if hasReference {
                Text("A solid colour replaces the paint server on the selected elements.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            DisclosureGroup("RGBA") {
                HStack(spacing: 4) {
                    ForEach(Array(["R", "G", "B", "A"].enumerated()), id: \.offset) { index, channel in
                        PathValueField(title: channel, value: PathColour.components(hex)?[index].formatted(),
                                       range: 0...255) { change in
                            var components = PathColour.components(hex) ?? [0, 0, 0, 255]
                            if let byte = Int(change), (0...255).contains(byte) {
                                components[index] = byte
                                hex = PathColour.encode(components)
                                onCommit(hex)
                            }
                        }
                    }
                }.padding(.top, 4)
            }.font(.caption)
        }
        .onChange(of: value, initial: true) {
            hex = value.flatMap(PathColour.hex) ?? ""
            if let colour = PathColour.color(hex) { picked = colour }
        }
        .onChange(of: picked) { choose(picked) }
        .onDisappear { pickerTask?.cancel() }
    }

    private func applyHex() {
        if let colour = PathColour.hex(hex) { onCommit(colour) }
    }

    private func choose(_ colour: Color) {
        guard let native = NSColor(colour).usingColorSpace(.sRGB) else { return }
        let value = PathColour.encode([native.redComponent, native.greenComponent, native.blueComponent, native.alphaComponent]
            .map { Int((min(1, max(0, $0)) * 255).rounded()) })
        guard PathColour.components(hex) != PathColour.components(value) else { return }
        hex = value
        pickerTask?.cancel()
        pickerTask = Task {
            do { try await Task.sleep(for: .milliseconds(110)) }
            catch { return }
            onCommit(value)
        }
    }
}

private struct PathValueField: View {
    let title: String
    let value: String?
    var range: ClosedRange<Int>? = nil
    let onCommit: (String) -> Void
    @State private var draft = ""

    var body: some View {
        HStack(spacing: 2) {
            Text(title).lineLimit(1)
            TextField(value == nil ? "Mixed" : title, text: $draft)
                .textFieldStyle(.roundedBorder).accessibilityLabel(title)
                .onSubmit {
                    let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                    if let range, Int(text).map(range.contains) != true { draft = value ?? ""; return }
                    if !text.isEmpty { onCommit(text) }
                }
        }
        .font(.caption)
        .onChange(of: value, initial: true) { draft = value ?? "" }
    }
}

private func paintSwatch(_ hex: String?, kind: String) -> some View {
    ZStack {
        RoundedRectangle(cornerRadius: 2).fill(hex.flatMap(PathColour.color) ?? .clear)
        RoundedRectangle(cornerRadius: 2).strokeBorder(.primary.opacity(0.28), lineWidth: 1)
        if hex == nil {
            Image(systemName: kind == "reference" ? "link" : "line.diagonal").font(.system(size: 7))
        }
    }.frame(width: 13, height: 13).accessibilityHidden(true)
}

private enum PathColour {
    static func hex(_ input: String) -> String? {
        var value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("#") { value.removeFirst() }
        guard value.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }) else { return nil }
        if [3, 4].contains(value.count) { value = value.map { String(repeating: String($0), count: 2) }.joined() }
        guard [6, 8].contains(value.count) else { return nil }
        return "#" + value.uppercased()
    }

    static func components(_ input: String) -> [Int]? {
        guard let hex = hex(input) else { return nil }
        let digits = Array(hex.dropFirst())
        var values = stride(from: 0, to: digits.count, by: 2)
            .compactMap { Int(String(digits[$0...$0+1]), radix: 16) }
        if values.count == 3 { values.append(255) }
        return values
    }

    static func encode(_ values: [Int]) -> String {
        "#" + (values.last == 255 ? values.dropLast() : values[...]).map { String(format: "%02X", $0) }.joined()
    }

    static func color(_ input: String) -> Color? {
        components(input).map { Color(.sRGB, red: Double($0[0]) / 255, green: Double($0[1]) / 255,
                                      blue: Double($0[2]) / 255, opacity: Double($0[3]) / 255) }
    }
}
