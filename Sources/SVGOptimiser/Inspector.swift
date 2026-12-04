import AppKit
import OptimiserCore
import SwiftUI

struct OptimisationInspector: View {
    let model: WorkspaceModel
    @State private var search = ""
    @State private var expanded: Set<String> = ["Document", "Dimensions", "References"]
    @State private var parameters: Plugin?
    @State private var tab = "Optimise"
    @State private var namingPreset = false
    @State private var name = ""
    @State private var tags = ""

    private var configs: [Optimisation] { model.configurations }
    private var current: Optimisation { configs.first ?? model.workspace.configuration }
    private var presetLabel: String {
        let labels = Set(model.selected.map { $0.overrides.presetName ?? model.workspace.presetName })
        return labels.count > 1 ? "Mixed presets" : labels.first ?? model.workspace.presetName
    }
    private var plugins: [Plugin] {
        Plugin.catalog.filter { plugin in
            (search.isEmpty ? (!plugin.advanced || model.preferences.advanced || current.plugins[plugin.id] != nil)
                : "\(plugin.label) \(plugin.id) \(plugin.group)".localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if tab == "Optimise" { optimisationControls }
                    else { properties }
                }.padding(15)
            }
            Divider()
            footer
        }
        .sheet(item: $parameters) { plugin in
            ParameterSheet(plugin: plugin, config: current) { values in
                model.editSettings({ $0.plugins[plugin.id] = values },
                                   override: { overrides, _ in overrides.plugins[plugin.id] = .enabled(values) })
            }
        }
        .alert("Save Optimisation Preset", isPresented: $namingPreset) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty { model.preferences.customPresets.append(.init(name: value, configuration: current)) }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Inspector").font(.headline)
                Spacer()
                Image(systemName: "slider.horizontal.3").foregroundStyle(.secondary)
            }
            Picker("Inspector tab", selection: $tab) {
                Text("Optimise").tag("Optimise")
                Text("Properties").tag("Properties")
            }.pickerStyle(.segmented).labelsHidden()
            if model.selection.isEmpty {
                Label("Workspace defaults", systemImage: "tray").font(.caption).foregroundStyle(.secondary)
            } else if model.selection.count == 1, let asset = model.selected.first {
                Label(asset.overrides.isEmpty ? "Inherits workspace defaults" : "File overrides", systemImage: "doc")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Label("\(model.selection.count) files selected", systemImage: "square.stack")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.padding(15)
    }

    private var optimisationControls: some View {
        Group {
            HStack {
                Text("Preset").font(.callout.weight(.medium))
                Spacer()
                Menu {
                    ForEach(model.preferences.presets) { preset in
                        Button(preset.name) { model.applyPreset(preset) }
                    }
                } label: {
                    let saved = model.preferences.presets.first { $0.name == presetLabel }
                    Text(saved.map { $0.configuration == current } == false ? presetLabel + " · Edited" : presetLabel)
                        .lineLimit(1)
                }.fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 11) {
                HStack {
                    Text("Precision")
                    Spacer()
                    Menu {
                        ForEach(0...8, id: \.self) { value in
                            Button("\(value) decimal places") { model.editSettings({ $0.precision = value }, override: { $0.precision = value; _ = $1 }) }
                        }
                    } label: { Text(uniform(\.precision).map(String.init) ?? "Mixed") }.fixedSize()
                    .help("Lower precision can change curves and positions.")
                }
                mixed("Multipass", value: uniform(\.multipass)) { newValue in
                    model.editSettings({ $0.multipass = newValue }, override: { $0.multipass = newValue; _ = $1 })
                }.help("Repeat optimisation while the output gets smaller.")
                mixed("Pretty-print output", value: uniform(\.pretty)) { newValue in
                    model.editSettings({ $0.pretty = newValue }, override: { $0.pretty = newValue; _ = $1 })
                }
                if current.pretty {
                    HStack {
                        Text("Indent")
                        Spacer()
                        Menu {
                            ForEach([" ", "  ", "    ", "\t"], id: \.self) { indent in
                                Button(indent == "\t" ? "Tab" : "\(indent.count) spaces") {
                                    model.editSettings({ $0.indent = indent }, override: { $0.indent = indent; _ = $1 })
                                }
                            }
                        } label: { Text(uniform(\.indent).map { $0 == "\t" ? "Tab" : "\($0.count) spaces" } ?? "Mixed") }.fixedSize()
                    }
                }
                mixed("Final newline", value: uniform(\.finalNewline)) { newValue in
                    model.editSettings({ $0.finalNewline = newValue }, override: { $0.finalNewline = newValue; _ = $1 })
                }
            }
            Divider()
            TextField("Find a setting", text: $search)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Filter optimisation settings")
            ForEach(pluginGroups, id: \.self) { group in
                DisclosureGroup(isExpanded: Binding(get: { expanded.contains(group) || !search.isEmpty },
                                                     set: { if $0 { expanded.insert(group) } else { expanded.remove(group) } })) {
                    VStack(alignment: .leading, spacing: 9) {
                        if group == "References", search.isEmpty || "preserve ids".localizedCaseInsensitiveContains(search) {
                            mixed("Preserve IDs", value: inverted("cleanupIds")) { value in setPlugin("cleanupIds", enabled: !value) }
                                .help("Keep element IDs and existing external references.")
                        }
                        if group == "Dimensions", search.isEmpty || "preserve viewBox".localizedCaseInsensitiveContains(search) {
                            mixed("Preserve viewBox", value: inverted("removeViewBox")) { value in setPlugin("removeViewBox", enabled: !value) }
                                .help("Keeps the SVG coordinate system for responsive scaling.")
                        }
                        ForEach(plugins.filter { $0.group == group }) { plugin in
                            HStack(spacing: 4) {
                                mixed(plugin.label, value: enabled(plugin.id)) { setPlugin(plugin.id, enabled: $0) }
                                    .help(plugin.help + " (" + plugin.id + ")")
                                Spacer(minLength: 0)
                                if model.preferences.advanced || ["cleanupIds", "prefixIds"].contains(plugin.id) {
                                    Button { parameters = plugin } label: { Image(systemName: "ellipsis.circle") }
                                        .buttonStyle(.borderless)
                                        .help("Parameters for \(plugin.id)")
                                }
                            }
                        }
                    }.padding(.top, 8)
                } label: {
                    Text(group).font(.callout.weight(.semibold))
                }
            }
        }
    }

    private var properties: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let asset = model.selected.first, model.selection.count == 1 {
                LabeledContent("Dimensions", value: asset.inspection.dimensions)
                LabeledContent("viewBox", value: asset.inspection.viewBox ?? "—")
                LabeledContent("Filename", value: asset.name)
                if let result = asset.optimised {
                    LabeledContent("Result engine", value: "SVGO " + result.engineVersion)
                }
            }
            Group {
                Button("Edit SVG Properties…") { model.showingProperties = true }
                Button("Edit Canvas and Artwork…") { model.showingCanvas = true }
                Button("Rename…") { model.showingRename = true }
                TextField("Tags, separated by commas", text: $tags).onSubmit { model.assignTags(tags) }
                Button("Set Tags") { model.assignTags(tags) }
            }.disabled(model.selection.isEmpty)
            Divider()
            Button("Reset to Original") { model.requestReset(.allEdits, for: model.selected) }
                .disabled(!model.canReset(.allEdits, in: model.selected))
            Menu("Reset Selected Edits") { SVGResetActions(model: model, assets: model.selected) }
            Menu("Reset Across Workspace") { SVGResetActions(model: model, assets: model.workspace.assets) }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Menu("Settings Actions") {
                    Button("Save as Preset…") { name = ""; namingPreset = true }
                    Button("Set as Application Default") { model.preferences.defaultPreset = .init(name: presetLabel, configuration: current) }
                    if !model.selection.isEmpty {
                        Button("Apply These Settings to All Files…") {
                            model.applyPreset(.init(name: presetLabel, configuration: current), toAll: true)
                        }
                    }
                    Divider()
                    if model.selection.isEmpty {
                        Button("Reset Workspace Defaults") { model.clearOverrides() }
                            .disabled(model.workspace.configuration == model.preferences.defaultPreset.configuration &&
                                      model.workspace.presetName == model.preferences.defaultPreset.name)
                    } else {
                        Button("Reset Optimisation Settings") { model.requestReset(.optimisation, for: model.selected) }
                            .disabled(!model.canReset(.optimisation, in: model.selected))
                    }
                }.menuStyle(.borderlessButton)
                Spacer()
                if !model.preferences.automatic { Text("Manual").font(.caption).foregroundStyle(.secondary) }
            }
            if !model.preferences.automatic || !model.workspace.assets.isEmpty {
                HStack {
                    Button("Apply to Selected") { model.optimise(model.selected) }.disabled(model.selection.isEmpty)
                    Button("Apply to All") { model.optimise(model.workspace.assets) }.disabled(model.workspace.assets.isEmpty)
                }.controlSize(.small)
            }
        }.padding(12)
    }

    private var pluginGroups: [String] {
        var seen = Set<String>()
        return plugins.map(\.group).filter { seen.insert($0).inserted }
    }

    private func uniform<T: Equatable>(_ key: KeyPath<Optimisation, T>) -> T? {
        guard let first = configs.first?[keyPath: key], configs.allSatisfy({ $0[keyPath: key] == first }) else { return nil }
        return first
    }

    private func enabled(_ id: String) -> Bool? {
        let values = Set(configs.map { $0.plugins[id] != nil })
        return values.count == 1 ? values.first : nil
    }

    private func inverted(_ id: String) -> Bool? { enabled(id).map { !$0 } }

    private func setPlugin(_ id: String, enabled: Bool) {
        model.editSettings({ config in
            config.plugins[id] = enabled ? (config.plugins[id] ?? [:]) : nil
        }, override: { overrides, effective in
            overrides.plugins[id] = enabled ? .enabled(effective.plugins[id] ?? [:]) : .disabled
        })
    }

    private func mixed(_ title: String, value: Bool?, action: @escaping (Bool) -> Void) -> some View {
        MixedCheckbox(title: title, value: value, action: action).frame(height: 18)
    }
}

private struct MixedCheckbox: NSViewRepresentable {
    let title: String
    let value: Bool?
    let action: (Bool) -> Void

    @MainActor final class Coordinator: NSObject {
        var action: (Bool) -> Void
        var mixed = false
        init(action: @escaping (Bool) -> Void) { self.action = action }

        @objc func changed(_ sender: NSButton) {
            action(mixed || sender.state == .on)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(action: action) }

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(checkboxWithTitle: title, target: context.coordinator, action: #selector(Coordinator.changed(_:)))
        button.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        button.setContentHuggingPriority(.defaultLow, for: .horizontal)
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        button.lineBreakMode = .byTruncatingTail
        return button
    }

    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.action = action
        context.coordinator.mixed = value == nil
        button.title = title
        button.allowsMixedState = value == nil
        button.state = value == nil ? .mixed : value == true ? .on : .off
        button.setAccessibilityLabel(title)
    }
}

private struct ParameterSheet: View {
    let plugin: Plugin
    let config: Optimisation
    let apply: ([String: JSONValue]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = "{}"

    private var values: [String: JSONValue]? {
        try? JSONDecoder().decode([String: JSONValue].self, from: Data(text.utf8))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(plugin.label).font(.title2.bold())
            Text(plugin.help)
            Text(plugin.id).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
            if plugin.id == "cleanupIds" {
                Text("Use minify, remove, preserve or preservePrefixes.").foregroundStyle(.secondary)
            } else if plugin.id == "prefixIds" {
                Text("Set prefix, delim, prefixIds or prefixClassNames. An empty object uses a stable per-file prefix.")
                    .foregroundStyle(.secondary)
            }
            SourceEditor(text: $text, editable: true).frame(height: 180)
            if values == nil { Label("Enter a JSON object.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply Parameters") {
                    if let values { apply(values); dismiss() }
                }.keyboardShortcut(.defaultAction).disabled(values == nil)
            }
        }
        .padding(22)
        .frame(width: 460)
        .onAppear {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? encoder.encode(config.plugins[plugin.id] ?? [:]) { text = String(decoding: data, as: UTF8.self) }
        }
    }
}
