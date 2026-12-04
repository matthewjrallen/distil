import OptimiserCore
import SwiftUI

struct PropertySheet: View {
    enum Property: String, CaseIterable, Identifiable {
        case width = "Width", height = "Height", dimensions = "Remove width and height", viewBox = "viewBox"
        case aspect = "Preserve aspect ratio", fill = "Root fill", stroke = "Root stroke", paint = "Replace explicit colour"
        case title = "Title", description = "Description", attribute = "Root attribute", classes = "Add CSS classes"
        var id: Self { self }
    }

    let model: WorkspaceModel
    let assets: [SVGAsset]
    @Environment(\.dismiss) private var dismiss
    @State private var property = Property.width
    @State private var value = ""
    @State private var name = ""
    @State private var remove = false
    @State private var throughout = false
    @State private var preview: [UUID: Data] = [:]
    @State private var error: String?
    @State private var busy = false

    private var operation: SVGDocument.Edit {
        let replacement: String? = remove ? nil : value
        switch property {
        case .width: return .attribute(name: "width", value: replacement)
        case .height: return .attribute(name: "height", value: replacement)
        case .dimensions: return .removeDimensions
        case .viewBox: return .attribute(name: "viewBox", value: replacement)
        case .aspect: return .attribute(name: "preserveAspectRatio", value: replacement)
        case .fill: return .attribute(name: "fill", value: replacement)
        case .stroke: return .attribute(name: "stroke", value: replacement)
        case .paint: return .replacePaint(old: name, new: value, throughout: throughout)
        case .title: return .element(name: "title", value: replacement)
        case .description: return .element(name: "desc", value: replacement)
        case .attribute: return .attribute(name: name, value: replacement)
        case .classes: return .classes(value)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Edit SVG Properties").font(.title2.bold())
            Text("\(assets.count) selected").foregroundStyle(.secondary)
            Picker("Property", selection: $property) {
                ForEach(Property.allCases) { Text($0.rawValue).tag($0) }
            }
            if property == .paint {
                TextField("Exact colour to replace", text: $name)
                TextField("New colour", text: $value)
                HStack {
                    Toggle("Throughout the SVG", isOn: $throughout)
                    Spacer()
                    Button("Use currentColor") { value = "currentColor" }
                }
                Text("Matches explicit fill and stroke attributes. Gradients, references and stylesheets are preserved.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if property != .dimensions {
                if property == .attribute { TextField("Attribute name", text: $name) }
                if property != .classes { Toggle("Remove value", isOn: $remove) }
                if !remove || property == .classes {
                    TextField(property == .classes ? "Classes separated by spaces" : "New value", text: $value)
                }
            }
            Label(property == .width || property == .height || property == .dimensions
                  ? "Dimensions change the viewport. Vector coordinates are preserved."
                  : "Review appearance and accessibility before applying these changes.", systemImage: "info.circle")
                .font(.caption).foregroundStyle(.secondary)
            if let first = assets.first, let result = preview[first.id] {
                HStack {
                    VStack(alignment: .leading) {
                        Text("Before").font(.caption)
                        SVGPreview(data: first.working, assetName: first.name)
                    }
                    VStack(alignment: .leading) {
                        Text("After").font(.caption)
                        SVGPreview(data: result, assetName: first.name)
                    }
                }.frame(height: 150)
            }
            if let error { Text(error).foregroundStyle(.orange) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Preview") {
                    let edit = operation
                    busy = true
                    Task {
                        defer { busy = false }
                        do { preview = try await model.prepareEdit(edit, for: assets); error = nil }
                        catch { preview = [:]; self.error = error.localizedDescription }
                    }
                }.disabled(busy || assets.isEmpty)
                Button("Apply to \(assets.count) Files") {
                    model.applyEdits(preview, originals: assets, edit: operation)
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(preview.isEmpty || busy)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(22)
        .frame(width: 500)
        .onChange(of: property) { remove = false; clear() }
        .onChange(of: value) { clear() }
        .onChange(of: name) { clear() }
        .onChange(of: remove) { clear() }
        .onChange(of: throughout) { clear() }
        .interactiveDismissDisabled(busy)
        .disabled(busy)
    }

    private func clear() { preview = [:]; error = nil }
}

struct RenameSheet: View {
    let model: WorkspaceModel
    let assets: [SVGAsset]
    @Environment(\.dismiss) private var dismiss
    @State private var exactName = ""
    @State private var rule = RenameRule()

    private var names: [UUID: String] {
        Dictionary(uniqueKeysWithValues: assets.enumerated().map { index, asset in
            let name = assets.count == 1 ? FileNames.stem(exactName) + ".svg" : rule.name(for: asset.name, index: index)
            return (asset.id, name)
        })
    }

    private var valid: Bool {
        var seen = Set<String>()
        return model.workspace.assets.allSatisfy { asset in
            let value = names[asset.id] ?? asset.name
            return FileNames.valid(value) && seen.insert(FileNames.folded(value)).inserted
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(assets.count == 1 ? "Rename SVG" : "Rename \(assets.count) SVGs").font(.title2.bold())
            if assets.count == 1 {
                TextField("Filename", text: $exactName)
            } else {
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                    GridRow { TextField("Prefix", text: $rule.prefix); TextField("Suffix", text: $rule.suffix) }
                    GridRow { TextField("Find", text: $rule.find); TextField("Replace with", text: $rule.replacement) }
                    GridRow { Toggle("Lowercase", isOn: $rule.lowercase); Toggle("Replace spaces with hyphens", isOn: $rule.hyphens) }
                    GridRow { Toggle("Web-friendly", isOn: $rule.webSafe); Toggle("Sequential numbers", isOn: $rule.numbered) }
                }
                if rule.numbered { Stepper("Start at \(rule.start)", value: $rule.start, in: 0...999_999) }
            }
            List(assets) { asset in
                HStack {
                    Text(asset.name).foregroundStyle(.secondary)
                    Spacer()
                    Image(systemName: "arrow.right").foregroundStyle(.tertiary)
                    Text(names[asset.id] ?? asset.name)
                }.font(.callout)
            }.frame(height: 140)
            Label(valid ? "Renaming may break references from other assets." : "The preview contains duplicate or invalid names.",
                  systemImage: "exclamationmark.triangle")
                .font(.caption).foregroundStyle(valid ? Color.secondary : Color.orange)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Rename") { model.rename(names); dismiss() }.keyboardShortcut(.defaultAction)
                    .disabled(!valid || assets.isEmpty || assets.allSatisfy { names[$0.id] == $0.name })
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(22)
        .frame(width: 510)
        .onAppear { exactName = assets.first?.name ?? "" }
    }
}

struct ProjectSheet: View {
    let model: WorkspaceModel
    @State var draft: WorkspaceModel.ProjectDraft
    @Environment(\.dismiss) private var dismiss
    @FocusState private var nameFocus: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(draft.existing == nil ? "New Project" : "Edit Project").font(.title2.bold())
            TextField("Project name", text: $draft.name).focused($nameFocus)
            TextField("Description (optional)", text: $draft.notes)
            HStack {
                Picker("Icon", selection: $draft.icon) {
                    ForEach(["folder", "square.stack", "paintpalette", "point.topleft.down.to.point.bottomright.curvepath", "shippingbox"], id: \.self) {
                        Image(systemName: $0).tag($0).accessibilityLabel($0)
                    }
                }.fixedSize()
                Spacer()
                Picker("Colour", selection: $draft.colour) {
                    Text("System Accent").tag(nil as String?)
                    ForEach(["Teal", "Blue", "Purple", "Orange", "Green"], id: \.self) { Text($0).tag(Optional($0)) }
                }.fixedSize()
            }
            if !draft.assets.isEmpty { Text("Includes \(draft.assets.count) SVGs").foregroundStyle(.secondary) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(draft.existing == nil ? "Create Project" : "Save") {
                    let edited = draft
                    dismiss()
                    Task { await model.finishProject(edited) }
                }.keyboardShortcut(.defaultAction)
                .disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding(22)
        .frame(width: 380)
        .onAppear { nameFocus = true }
    }
}
