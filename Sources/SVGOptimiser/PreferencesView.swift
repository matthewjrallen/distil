import AppKit
import OptimiserCore
import SwiftUI
import UniformTypeIdentifiers

struct PreferencesView: View {
    let model: WorkspaceModel
    @Bindable var preferences: Preferences
    @ObservedObject var updates: Updates
    @State private var selectedPreset: UUID?
    @State private var editingPreset: PresetDraft?

    var body: some View {
        TabView {
            general.tabItem { Label("General", systemImage: "gearshape") }
            projects.tabItem { Label("Projects", systemImage: "folder") }
            presets.tabItem { Label("Presets", systemImage: "slider.horizontal.3") }
            exports.tabItem { Label("Export", systemImage: "square.and.arrow.up") }
            updateSettings.tabItem { Label("Updates", systemImage: "arrow.triangle.2.circlepath") }
            advanced.tabItem { Label("Advanced", systemImage: "terminal") }
        }.frame(width: 560, height: 410)
        .sheet(item: $editingPreset) { draft in PresetEditor(preferences: preferences, draft: draft) }
    }

    private var general: some View {
        Form {
            Section("Import") {
                Toggle("Automatically optimise SVGs", isOn: $preferences.automatic)
                    .onChange(of: preferences.automatic) { if preferences.automatic { model.queuePending() } }
                Toggle("Include subfolders when importing folders", isOn: $preferences.recursive)
                Toggle("Keep byte-identical imports", isOn: $preferences.keepDuplicateImports)
                Toggle("Show optimisation summaries", isOn: $preferences.showBatchSummaries)
                defaultPicker("Default optimisation preset", selection: $preferences.defaultPreset)
            }
            Section("Appearance") {
                Picker("Appearance", selection: $preferences.appearance) {
                    ForEach(["System", "Light", "Dark"], id: \.self) { Text($0) }
                }
                Picker("Preview background", selection: $preferences.background) {
                    ForEach(["Checkerboard", "White", "Black"], id: \.self) { Text($0) }
                }
                Picker("Default layout", selection: $preferences.defaultLayout) {
                    ForEach([Layout.grid, .list]) { Text($0.rawValue).tag($0) }
                }
            }
        }.formStyle(.grouped)
    }

    private var projects: some View {
        Form {
            Section("Launch") {
                Toggle("Reopen last project", isOn: $preferences.reopenProject)
                Toggle("Restore the Quick Workspace", isOn: $preferences.restoreSession)
                    .onChange(of: preferences.restoreSession) {
                        if preferences.restoreSession { model.scheduleSave() } else { model.clearStoredSession() }
                    }
                Toggle("Remember Quick Workspace settings", isOn: $preferences.rememberQuickConfiguration)
                    .onChange(of: preferences.rememberQuickConfiguration) {
                        if preferences.rememberQuickConfiguration && !model.workspace.isProject { model.scheduleSave() }
                        if !preferences.rememberQuickConfiguration { preferences.lastQuickConfiguration = nil }
                    }
                Toggle("Automatically save projects", isOn: $preferences.autosaveProjects)
                    .onChange(of: preferences.autosaveProjects) {
                        if model.workspace.isProject && model.saveState != .saved { model.scheduleSave() }
                    }
                Toggle("Show project navigation", isOn: $preferences.sidebar)
                defaultPicker("Default project preset", selection: $preferences.projectPreset)
            }
            Section("Storage") {
                Button("Reveal Project Storage") { NSWorkspace.shared.activateFileViewerSelecting([model.store.directory]) }
                Button("Import Project Package…") { model.selectProjectPackages() }
                Button("Export All Projects…") { model.exportAllProjects() }.disabled(model.projects.isEmpty)
                Button("Clear Saved Quick Session") { model.clearStoredSession() }
                Button("Clear Thumbnail Cache") { SVGPreview.clearCache() }
            }
        }.formStyle(.grouped)
    }

    private var presets: some View {
        let selected = preferences.presets.first { $0.id == selectedPreset }
        return VStack(alignment: .leading, spacing: 12) {
            List(selection: $selectedPreset) {
                Section("Built-in") {
                    ForEach(Preset.builtIn) { preset in Text(preset.name).tag(preset.id) }
                }
                Section("Custom") {
                    ForEach(preferences.customPresets) { preset in Text(preset.name).tag(preset.id) }
                }
            }
            HStack {
                Menu("Preset Actions") {
                    Button("Create Preset…") {
                        editingPreset = PresetDraft(preset: .init(name: "", configuration: model.configurations.first ?? .init()))
                    }
                    Button("Duplicate…") {
                        if let selected { editingPreset = PresetDraft(preset: .init(name: selected.name + " Copy", configuration: selected.configuration)) }
                    }.disabled(selected == nil)
                    Button("Edit…") { if let selected { editingPreset = PresetDraft(preset: selected) } }.disabled(!isCustom)
                    Button("Move Up") { movePreset(-1) }.disabled(!isCustom)
                    Button("Move Down") { movePreset(1) }.disabled(!isCustom)
                    Button("Delete", role: .destructive) {
                        preferences.customPresets.removeAll { $0.id == selectedPreset }
                    }.disabled(!isCustom)
                }.fixedSize()
                Spacer()
                Button("Import JSON…") { importPresets() }
                Button("Export JSON…") { exportPresets(selected.map { [$0] } ?? preferences.customPresets) }
                    .disabled(selected == nil && preferences.customPresets.isEmpty)
            }
        }.padding(16)
    }

    private var exports: some View {
        Form {
            Picker("Default export mode", selection: $preferences.exportMode) {
                ForEach(["Automatic", ExportMode.save.rawValue, ExportMode.folder.rawValue, ExportMode.zip.rawValue], id: \.self) { mode in
                    Text(mode).tag(mode)
                }
            }
            TextField("Default filename suffix", text: $preferences.suffix)
            Toggle("Preserve source folder structure", isOn: $preferences.preserveFolders)
            Toggle("Use the original if smaller", isOn: $preferences.keepSmaller)
            Toggle("Back up originals before replacing", isOn: $preferences.backupOriginals)
            LabeledContent("Default folder", value: preferences.exportDirectory.isEmpty ? "Choose when exporting" : preferences.exportDirectory)
            Button("Choose Default Folder…") {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true
                panel.canChooseFiles = false
                if panel.runModal() == .OK, let url = panel.url { preferences.exportDirectory = url.path }
            }
        }.formStyle(.grouped)
    }

    private var updateSettings: some View {
        Form {
            if updates.configured {
                Toggle("Check for updates automatically", isOn: Binding(
                    get: { updates.updater.automaticallyChecksForUpdates },
                    set: { updates.updater.automaticallyChecksForUpdates = $0; updates.objectWillChange.send() }))
                Toggle("Download and install updates automatically", isOn: Binding(
                    get: { updates.updater.automaticallyDownloadsUpdates },
                    set: { updates.updater.automaticallyDownloadsUpdates = $0; updates.objectWillChange.send() }))
                    .disabled(!updates.updater.allowsAutomaticUpdates)
            } else {
                Text("This build uses manual updates.").foregroundStyle(.secondary)
                if let repo = Bundle.main.object(forInfoDictionaryKey: "ProjectRepositoryURL") as? String,
                   let url = URL(string: repo), url.scheme == "https", url.host == "github.com" {
                    Link("Open GitHub Releases", destination: url.appending(path: "releases"))
                }
            }
            Button("Check for Updates…") { updates.check() }.disabled(!updates.canCheck)
            LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Development")
            LabeledContent("Build", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—")
            LabeledContent("SVGO", value: SVGOEngine.version)
        }.formStyle(.grouped)
    }

    private var advanced: some View {
        Form {
            Section("Processing") {
                Toggle("Show advanced SVGO plugins", isOn: $preferences.advanced)
                Stepper("Optimisation workers: \(preferences.workers)", value: $preferences.workers, in: 1...4)
                Stepper("Import limit: \(preferences.limitMiB) MiB", value: $preferences.limitMiB, in: 1...16)
            }
            Section("Local settings") {
                LabeledContent("Project schema", value: "\(ProjectStore.schemaVersion)")
                Button("Copy Local Diagnostics") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString("macOS \(ProcessInfo.processInfo.operatingSystemVersionString) · SVGO \(SVGOEngine.version) · schema \(ProjectStore.schemaVersion)", forType: .string)
                }
                Button("Reset Application Settings…") {
                    if model.confirm("Reset application settings?", "Preferences will return to their defaults. Saved projects and custom presets will remain available.", action: "Reset") {
                        preferences.reset()
                        model.clearStoredSession()
                    }
                }
            }
        }.formStyle(.grouped)
    }

    private func defaultPicker(_ title: String, selection: Binding<Preset>) -> some View {
        Picker(title, selection: Binding(get: { selection.wrappedValue.id }, set: { id in
            if let preset = preferences.presets.first(where: { $0.id == id }) { selection.wrappedValue = preset }
        })) {
            if !preferences.presets.contains(where: { $0.id == selection.wrappedValue.id }) {
                Text(selection.wrappedValue.name).tag(selection.wrappedValue.id)
            }
            ForEach(preferences.presets) { Text($0.name).tag($0.id) }
        }
    }

    private var isCustom: Bool { preferences.customPresets.contains { $0.id == selectedPreset } }

    private func movePreset(_ offset: Int) {
        guard let index = preferences.customPresets.firstIndex(where: { $0.id == selectedPreset }),
              preferences.customPresets.indices.contains(index + offset) else { return }
        preferences.customPresets.swapAt(index, index + offset)
    }

    private func importPresets() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            guard data.count <= 10_000_000 else { throw SVGError.message("The preset file is too large.") }
            let decoder = JSONDecoder()
            if let library = try? decoder.decode(PresetLibrary.self, from: data) {
                for preset in try library.upgradedPresets() {
                    preferences.customPresets.append(.init(name: preset.name, configuration: preset.configuration))
                }
            } else {
                let configuration = try SVGOJSON.decode(data)
                preferences.customPresets.append(.init(name: url.deletingPathExtension().lastPathComponent, configuration: configuration))
            }
        } catch { model.report("Presets could not be imported", error) }
    }

    private func exportPresets(_ presets: [Preset]) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = presets.count == 1 ? presets[0].name + ".json" : "Distil Presets.json"
        let accessory = NSButton(checkboxWithTitle: "Export SVGO configuration JSON", target: nil, action: nil)
        panel.accessoryView = presets.count == 1 ? accessory : nil
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = accessory.state == .on && presets.count == 1
                ? try SVGOJSON.encode(presets[0].configuration, includingPluginDependencies: true)
                : try encoder.encode(PresetLibrary(presets: presets))
            try data.write(to: url, options: .atomic)
        } catch { model.report("Presets could not be exported", error) }
    }
}

private struct PresetDraft: Identifiable {
    var preset: Preset
    var id: UUID { preset.id }
}

private struct PresetEditor: View {
    let preferences: Preferences
    @State var draft: PresetDraft
    @Environment(\.dismiss) private var dismiss
    @State private var json = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Edit Preset").font(.title2.bold())
            TextField("Preset name", text: $draft.preset.name).textFieldStyle(.roundedBorder)
            Text("SVGO settings (JSON)").font(.callout.weight(.medium))
            SourceEditor(text: $json, editable: true).frame(height: 240)
            if let error { Text(error).foregroundStyle(.orange) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    do {
                        let configuration = try SVGOJSON.decode(Data(json.utf8))
                        draft.preset.name = draft.preset.name.trimmingCharacters(in: .whitespacesAndNewlines)
                        draft.preset.configuration = configuration
                        if let index = preferences.customPresets.firstIndex(where: { $0.id == draft.id }) {
                            preferences.customPresets[index] = draft.preset
                        } else { preferences.customPresets.append(draft.preset) }
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }.keyboardShortcut(.defaultAction)
                    .disabled(draft.preset.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(22).frame(width: 470)
        .onAppear {
            if let data = try? SVGOJSON.encode(draft.preset.configuration) { json = String(decoding: data, as: UTF8.self) }
        }
    }
}
