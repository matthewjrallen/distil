import AppKit
import OptimiserCore
import SwiftUI

struct OptimisationInspector: View {
    let model: WorkspaceModel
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
        .alert("Save Optimisation Preset", isPresented: $namingPreset) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
                do { try model.preferences.savePreset(.init(name: value, configuration: current)) }
                catch { model.report("Preset could not be saved", error) }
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
                    Divider()
                    Button("Manage Presets…") { model.presetManager.show() }
                } label: {
                    let ids = Set(model.selected.map { $0.overrides.presetID ?? model.workspace.presetID })
                    let identifier = ids.isEmpty ? model.workspace.presetID : ids.count == 1 ? ids.first ?? nil : nil
                    let saved = model.preferences.presets.first { $0.id == identifier }
                    let label = saved?.name ?? presetLabel
                    Text(saved.map { $0.configuration == current } == false ? label + " · Edited" : label)
                        .lineLimit(1)
                }.fixedSize(horizontal: false, vertical: true)
            }
            OptimisationSettings(configs: configs, showAdvanced: model.preferences.advanced, warnings: classWarnings) { body, overrides in
                model.editSettings(body, override: overrides)
            }
        }
    }

    private var classWarnings: [String] {
        guard configs.contains(where: { $0.classOptions.mode != .preserve }) else { return [] }
        let assets = model.selection.isEmpty ? model.workspace.assets : model.selected
        return Set(assets.filter { !$0.needsOptimisation }.flatMap { $0.optimised?.warnings ?? [] }).sorted()
    }

    private var properties: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(classWarnings, id: \.self) { warning in
                Label(warning, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
            }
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
                    Button("Save Current Settings as Application Default…") {
                        model.presetManager.show(startingFrom: current, makeDefault: true)
                    }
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

}
