import AppKit
import Observation
import OptimiserCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor @Observable
final class PresetDraftSession {
    let preferences: Preferences
    private(set) var saved: Preset?
    var draft: Preset?
    var dirty: Bool { draft != saved }

    init(preferences: Preferences) {
        self.preferences = preferences
        select(preferences.defaultPreset.id)
    }

    func select(_ id: UUID?) {
        saved = preferences.presets.first { $0.id == id }
        draft = saved
    }

    func start(configuration: Optimisation) {
        saved = nil
        draft = .init(name: "", configuration: configuration)
    }

    func discard() { draft = saved }

    @discardableResult
    func save() throws -> Preset? {
        guard let draft else { return nil }
        try preferences.savePreset(draft)
        select(draft.id)
        return saved
    }
}

@MainActor
final class PresetManagerController: NSObject, NSWindowDelegate {
    private weak var model: WorkspaceModel?
    let session: PresetDraftSession
    private var window: NSWindow?
    private var makeDefault = false

    init(model: WorkspaceModel) {
        self.model = model
        self.session = PresetDraftSession(preferences: model.preferences)
    }

    func show(startingFrom configuration: Optimisation? = nil, makeDefault: Bool = false) {
        guard let model else { return }
        if window == nil {
            session.select(model.preferences.defaultPreset.id)
            let controller = NSHostingController(rootView: PresetManagerView(model: model, controller: self, session: session))
            let window = NSWindow(contentViewController: controller)
            window.title = "Preset Manager"
            window.styleMask.insert([.closable, .miniaturizable, .resizable, .titled])
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 820, height: 640))
            window.center()
            window.delegate = self
            self.window = window
        }
        window?.makeKeyAndOrderFront(nil)
        if let configuration, resolveDraft() {
            session.start(configuration: configuration)
            self.makeDefault = makeDefault
        }
    }

    func save() {
        do {
            if let saved = try session.save(), makeDefault { session.preferences.defaultPreset = saved }
            makeDefault = false
        } catch { present(error) }
    }

    func resolveDraft() -> Bool {
        guard session.dirty else { return true }
        let alert = NSAlert()
        alert.messageText = "Save changes to this preset?"
        alert.informativeText = "Save your changes before continuing, or discard this draft."
        alert.addButton(withTitle: "Save Changes")
        alert.addButton(withTitle: "Discard Changes")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            save()
            return !session.dirty
        case .alertSecondButtonReturn:
            session.discard()
            makeDefault = false
            return true
        default: return false
        }
    }

    func revert() {
        session.discard()
        makeDefault = false
    }

    func close() { window?.performClose(nil) }
    func windowShouldClose(_ sender: NSWindow) -> Bool { resolveDraft() }
    func windowWillClose(_ notification: Notification) { window = nil }

    func present(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = "Preset Manager"
        alert.informativeText = error.localizedDescription
        if let window { alert.beginSheetModal(for: window) }
        else { alert.runModal() }
    }
}

private struct PresetManagerView: View {
    let model: WorkspaceModel
    let controller: PresetManagerController
    @Bindable var session: PresetDraftSession
    @State private var deleting: Preset?
    @State private var replacement: UUID?

    private var preferences: Preferences { session.preferences }
    private var selected: Preset? { session.saved }
    private var factory: Preset? { selected.flatMap { Preferences.factoryPreset($0.id) } }

    var body: some View {
        VStack(spacing: 0) {
            actionBar
            Divider()
            HSplitView {
                List(selection: Binding(get: { selected?.id }, set: { id in
                    if id != selected?.id, controller.resolveDraft() { session.select(id) }
                })) {
                    Section("Built-in Presets") { ForEach(preferences.builtInPresets, content: row) }
                    Section("Custom Presets") { ForEach(preferences.customPresets, content: row) }
                }.listStyle(.sidebar).frame(minWidth: 200, idealWidth: 235, maxWidth: 295)
                if let draft = session.draft {
                    editor(draft).id(draft.id)
                } else {
                    ContentUnavailableView("Select or Add a Preset", systemImage: "slider.horizontal.3")
                }
            }
            Divider()
            footer
        }
        .frame(minWidth: 680, minHeight: 480)
        .preferredColorScheme(preferences.appearance == "Light" ? .light : preferences.appearance == "Dark" ? .dark : nil)
        .sheet(item: $deleting) { deletionSheet($0) }
    }

    private var actionBar: some View {
        HStack(spacing: 12) {
            Menu {
                Button("Default Optimisation Settings") { create(Preset.balanced.configuration) }
                Button("Current Workspace Settings") { create(model.workspace.configuration) }
                Menu("Use Existing Preset") {
                    ForEach(preferences.presets) { preset in Button(preset.name) { create(preset.configuration) } }
                }
            } label: { Label("Add Preset", systemImage: "plus") }
                .fixedSize()
            Button { if let selected { duplicate(selected) } } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
                .disabled(selected == nil)
            Button { if let selected { requestDeletion(selected) } } label: { Label("Delete", systemImage: "trash") }
                .disabled(selected == nil || factory != nil)
            Spacer()
            Menu("Import & Export") {
                Button("Import JSON…") { importPresets() }
                Button("Export Selected…") { if let selected { export([selected]) } }.disabled(selected == nil)
                Button("Export All Presets…") { export(preferences.presets) }
            }.fixedSize()
        }.padding(12).background(.bar)
    }

    private func row(_ preset: Preset) -> some View {
        HStack(spacing: 6) {
            Text(preset.name).lineLimit(1)
            Spacer(minLength: 2)
            if Preferences.factoryPreset(preset.id).map({ $0 != preset }) == true {
                Image(systemName: "slider.horizontal.3").help("Customised built-in preset")
                    .accessibilityLabel("Customised")
            }
            if preferences.defaultPreset.id == preset.id {
                Image(systemName: "star.fill").foregroundStyle(.secondary)
                    .help("Application default").accessibilityLabel("Application default")
            }
        }.tag(preset.id)
            .contextMenu {
                Button("Duplicate") { duplicate(preset) }
                Button("Set as Application Default") { preferences.defaultPreset = preset }
                    .disabled(preferences.defaultPreset.id == preset.id)
                if Preferences.factoryPreset(preset.id) == nil {
                    Button("Move Up") { preferences.movePreset(preset.id, by: -1) }
                    Button("Move Down") { preferences.movePreset(preset.id, by: 1) }
                    Button("Delete…", role: .destructive) { requestDeletion(preset) }
                } else {
                    Button("Restore Factory Defaults") { restore(preset) }
                        .disabled(Preferences.factoryPreset(preset.id) == preset)
                }
            }
    }

    private func editor(_ draft: Preset) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                TextField("Preset name", text: Binding(get: { session.draft?.name ?? "" },
                    set: { session.draft?.name = $0 })).textFieldStyle(.roundedBorder).accessibilityIdentifier("presetName")
                TextField("Description (optional)", text: Binding(get: { session.draft?.description ?? "" },
                    set: { session.draft?.description = $0 }), axis: .vertical)
                    .lineLimit(2...4).textFieldStyle(.roundedBorder)
                if let selected, let factory, selected != factory {
                    Label("Customised built-in preset", systemImage: "slider.horizontal.3").font(.caption)
                        .foregroundStyle(.secondary)
                }
                OptimisationSettings(configs: [draft.configuration], showAdvanced: true) { body, _ in
                    guard var updated = session.draft else { return }
                    body(&updated.configuration)
                    session.draft = updated
                }
            }.padding(18).frame(maxWidth: 630, alignment: .leading)
        }.frame(minWidth: 420, maxWidth: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if session.dirty {
                Text("Unsaved Changes").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Menu("Preset Actions") {
                Button("Set as Application Default") { if let selected { preferences.defaultPreset = selected } }
                    .disabled(selected == nil || preferences.defaultPreset.id == selected?.id || session.dirty)
                Button("Apply to Selected SVGs") { if let selected { model.applyPreset(selected) } }
                    .disabled(selected == nil || model.selection.isEmpty || session.dirty)
                Button("Use as Workspace Default") { if let selected { model.applyPreset(selected, workspaceDefault: true) } }
                    .disabled(selected == nil || session.dirty)
                if let selected, let factory {
                    Button("Restore Factory Defaults") { restore(selected) }.disabled(factory == selected)
                }
                if !preferences.customisedBuiltIns.isEmpty {
                    Button("Restore All Built-in Presets") {
                        guard controller.resolveDraft() else { return }
                        for preset in preferences.customisedBuiltIns { preferences.restoreFactoryPreset(preset.id) }
                        session.select(selected?.id)
                    }
                }
            }.fixedSize()
            Button("Revert Changes") { controller.revert() }.disabled(!session.dirty)
            Button("Save Changes") { controller.save() }
                .buttonStyle(.borderedProminent)
                .disabled(!session.dirty || session.draft.map { !preferences.nameIsAvailable($0.name, for: $0.id) } != false)
            Button("Done") { controller.close() }
        }.padding(12).background(.bar)
    }

    private func create(_ configuration: Optimisation) {
        if controller.resolveDraft() { session.start(configuration: configuration) }
    }

    private func duplicate(_ preset: Preset) {
        guard controller.resolveDraft() else { return }
        do {
            let source = preferences.presets.first { $0.id == preset.id } ?? preset
            session.select(try preferences.duplicatePreset(source).id)
        } catch { controller.present(error) }
    }

    private func restore(_ preset: Preset) {
        guard controller.resolveDraft() else { return }
        preferences.restoreFactoryPreset(preset.id)
        if selected?.id == preset.id { session.select(preset.id) }
    }

    private func requestDeletion(_ preset: Preset) {
        guard controller.resolveDraft() else { return }
        replacement = nil
        deleting = preset
    }

    private func deletionSheet(_ preset: Preset) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Delete “\(preset.name)”?").font(.headline)
            Text("Existing SVGs and projects keep their saved settings.").foregroundStyle(.secondary)
            if preferences.defaultPreset.id == preset.id {
                Picker("Replacement default", selection: $replacement) {
                    Text("Choose a preset").tag(Optional<UUID>.none)
                    ForEach(preferences.presets.filter { $0.id != preset.id }) { Text($0.name).tag(Optional($0.id)) }
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { deleting = nil }.keyboardShortcut(.cancelAction)
                Button("Delete", role: .destructive) {
                    do {
                        try preferences.deletePreset(preset.id, replacement: replacement)
                        if selected?.id == preset.id { session.select(preferences.defaultPreset.id) }
                        deleting = nil
                    } catch { controller.present(error) }
                }.disabled(preferences.defaultPreset.id == preset.id && replacement == nil)
            }
        }.padding(22).frame(minWidth: 365)
    }

    private func importPresets() {
        guard controller.resolveDraft() else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            guard data.count <= 10_000_000 else { throw SVGError.message("The preset file is too large.") }
            let imported: [Preset]
            if let library = try? JSONDecoder().decode(PresetLibrary.self, from: data) {
                imported = try library.upgradedPresets()
            } else {
                imported = [.init(name: url.deletingPathExtension().lastPathComponent, configuration: try SVGOJSON.decode(data))]
            }
            var last: UUID?
            for preset in imported {
                let copy = Preset(name: preferences.availableName(preset.name), description: preset.description,
                                  configuration: preset.configuration)
                try preferences.savePreset(copy)
                last = copy.id
            }
            if let last { session.select(last) }
        } catch { controller.present(error) }
    }

    private func export(_ presets: [Preset]) {
        guard controller.resolveDraft() else { return }
        let presets = presets.map { preset in preferences.presets.first { $0.id == preset.id } ?? preset }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = (presets.count == 1 ? presets[0].name : "Distil Presets") + ".json"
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
        } catch { controller.present(error) }
    }
}
