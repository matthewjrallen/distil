import AppKit
import OptimiserCore
import SwiftUI
import Testing
@testable import SVGOptimiser

@MainActor
struct PresetManagerWorkflowTests {
    private let svg = Data(#"<svg xmlns="http://www.w3.org/2000/svg" class="root"><rect class="art debug" width="10" height="6"/></svg>"#.utf8)

    @Test func draftsAreExplicitAndPresetsRetainIndependentValuesAndOrder() throws {
        let preferences = Preferences(storage: nil)
        let session = PresetDraftSession(preferences: preferences)
        let original = Preset.balanced
        session.start(configuration: original.configuration)
        session.draft?.name = "Website"
        session.draft?.description = "Responsive logo"
        session.draft?.configuration.precision = 6
        #expect(session.dirty)
        #expect(preferences.customPresets.isEmpty)
        let committed = try session.save()
        let saved = try #require(committed)
        #expect(!session.dirty && saved.description == "Responsive logo")
        session.draft?.name = "Unused Change"
        session.draft?.configuration.precision = 4
        session.discard()
        #expect(session.draft == saved && !session.dirty)

        let duplicate = try preferences.duplicatePreset(saved)
        let another = try preferences.duplicatePreset(saved)
        #expect(duplicate.name == "Website Copy" && another.name == "Website Copy 2")
        #expect(duplicate.id != saved.id && duplicate.configuration == saved.configuration)
        session.select(duplicate.id)
        session.draft?.name = "Print"
        session.draft?.configuration.precision = 8
        try session.save()
        #expect(preferences.customPresets.first { $0.id == saved.id }?.configuration.precision == 6)
        #expect(preferences.customPresets.first { $0.id == duplicate.id }?.configuration.precision == 8)
        preferences.movePreset(duplicate.id, by: -1)
        #expect(preferences.customPresets.first?.id == duplicate.id)
        #expect(throws: SVGError.self) {
            try preferences.savePreset(.init(name: " website ", configuration: original.configuration))
        }
        #expect(throws: SVGError.self) {
            try preferences.savePreset(.init(name: "", configuration: original.configuration))
        }
    }

    @Test func defaultsBuiltInsAndCustomDescriptionsPersistAndRestoreByID() throws {
        let key = "Distil.PresetTests.\(UUID())"
        let storage = try #require(UserDefaults(suiteName: key))
        defer { storage.removePersistentDomain(forName: key) }
        let preferences = Preferences(storage: storage)
        var builtIn = Preset.balanced
        builtIn.name = "My Balanced"
        builtIn.configuration.cssClasses = .init(mode: .selected, remove: ["debug"])
        try preferences.savePreset(builtIn)
        preferences.defaultPreset = builtIn
        var custom = try preferences.duplicatePreset(builtIn)
        custom.description = "Stored description"
        try preferences.savePreset(custom)
        let reopened = Preferences(storage: storage)
        #expect(reopened.defaultPreset == builtIn)
        #expect(reopened.customPresets == [custom])
        #expect(reopened.customisedBuiltIns == [builtIn])
        reopened.defaultPreset = custom
        #expect(throws: SVGError.self) { try reopened.deletePreset(custom.id) }
        try reopened.deletePreset(custom.id, replacement: builtIn.id)
        try reopened.deletePreset(builtIn.id)
        #expect(reopened.presets.contains(builtIn))
        reopened.restoreFactoryPreset(builtIn.id)
        let restored = Preferences(storage: storage)
        #expect(restored.defaultPreset == Preset.balanced)
        #expect(restored.customisedBuiltIns.isEmpty && restored.customPresets.isEmpty)
    }

    @Test func legacyDuplicatesMigrateWithStableIdentifiersAndAStandaloneDefault() throws {
        let key = "Distil.LegacyPresets.\(UUID())"
        let storage = try #require(UserDefaults(suiteName: key))
        defer { storage.removePersistentDomain(forName: key) }
        let first = Preset(name: "Web", configuration: .init())
        let second = Preset(name: "web", configuration: .init())
        let oldDefault = Preset(name: "Web", configuration: Preset.balanced.configuration)
        storage.set(try JSONEncoder().encode(PresetLibrary(presets: [first, second])), forKey: "presets")
        storage.set(try JSONEncoder().encode(oldDefault), forKey: "defaultPreset")
        let upgraded = Preferences(storage: storage)
        #expect(upgraded.customPresets.map(\.id) == [first.id, second.id, oldDefault.id])
        #expect(upgraded.customPresets.map(\.name) == ["Web", "web 2", "Web 3"])
        #expect(upgraded.defaultPreset.id == oldDefault.id)
        #expect(Preferences(storage: storage).customPresets == upgraded.customPresets)
    }

    @Test func editingAndDeletingAPresetDoesNotMutateTheProjectSnapshot() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ProjectStore(directory: root)
        let preferences = Preferences(storage: nil)
        preferences.automatic = false
        let model = WorkspaceModel(preferences: preferences, store: store, engines: [])
        var preset = Preset(name: "Site", configuration: .init())
        preset.configuration.cssClasses = .init(mode: .unused)
        try preferences.savePreset(preset)
        let original = preset
        model.workspace.assets = [.init(name: "Icon.svg", data: svg)]
        model.applyPreset(preset, workspaceDefault: true)
        model.startProject(from: model.workspace.assets, inherit: true)
        var draft = try #require(model.projectDraft)
        draft.name = "Design"
        await model.finishProject(draft)
        let snapshot = model.workspace
        preset.configuration.cssClasses = .init(mode: .all)
        try preferences.savePreset(preset)
        #expect(model.workspace.configuration == original.configuration)
        let persisted = try await store.load(snapshot.id)
        #expect(persisted.configuration == original.configuration && persisted.presetID == original.id)
        model.applyPreset(preset, workspaceDefault: true)
        #expect(model.workspace.configuration == preset.configuration)
        try preferences.deletePreset(preset.id)
        #expect(model.workspace.configuration == preset.configuration && model.workspace.presetID == original.id)
    }

    @Test func bulkClassRemovalAndManualUndoRedoAndResetKeepSourcesIndependent() async throws {
        let preferences = Preferences(storage: nil)
        preferences.automatic = false
        let model = WorkspaceModel(preferences: preferences)
        let first = SVGAsset(name: "A.svg", data: svg)
        let second = SVGAsset(name: "B.svg", data: svg)
        let third = SVGAsset(name: "C.svg", data: svg)
        model.workspace.assets = [first, second, third]
        model.selection = [first.id, second.id]
        let options = CSSClassOptions(mode: .all)
        model.editSettings({ $0.cssClasses = options }, override: { $0.cssClasses = options; _ = $1 })
        try await model.editElements(.removeClasses(["0"], names: ["debug"]), in: model.workspace.assets[0])
        #expect(try SVGDocument.text(model.workspace.assets[0].working).contains("class=\"art\""))
        model.undo.undo()
        #expect(model.workspace.assets[0].working == svg)
        model.undo.redo()
        #expect(try SVGDocument.text(model.workspace.assets[0].working).contains("class=\"art\""))
        model.optimise(model.selected)
        try await wait { model.processing.isEmpty }
        for asset in model.selected {
            let optimised = try #require(asset.data(for: .optimised))
            #expect(try !SVGDocument.text(optimised).contains("class="))
            #expect(asset.optimised?.warnings?.isEmpty == false)
            #expect(asset.original == svg)
        }
        #expect(model.workspace.assets[2] == third)
        try await model.reset(.allEdits, in: [model.workspace.assets[0]])
        try await wait { model.processing.isEmpty }
        #expect(model.workspace.assets[0].working == svg)
        #expect(model.workspace.assets[0].configuration(in: model.workspace).classOptions == options)
    }

    @Test func inspectorAndPresetControlsExposeTheSameNativeTooltipAndRemainClickable() async throws {
        let preferences = Preferences(storage: nil)
        let model = WorkspaceModel(preferences: preferences, engines: [])
        let draft = PresetDraftSession(preferences: preferences)
        let host = NSHostingView(rootView: HStack {
            OptimisationInspector(model: model).frame(width: 305)
            OptimisationSettings(configs: [draft.draft?.configuration ?? .init()], showAdvanced: true) { body, _ in
                if var value = draft.draft {
                    body(&value.configuration)
                    draft.draft = value
                }
            }.frame(width: 305)
        })
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 640, height: 900),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        try await wait {
            host.layoutSubtreeIfNeeded()
            return buttons(in: host).filter { $0.title == "Remove metadata" }.count == 2
        }
        let metadata = buttons(in: host).filter { $0.title == "Remove metadata" }
        let help = try #require(Plugin.catalog.first { $0.id == "removeMetadata" }?.help)
        #expect(metadata.allSatisfy { $0.toolTip == help && $0.accessibilityHelp() == help })
        let workspaceButton = try #require(metadata.min { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX })
        workspaceButton.performClick(nil)
        #expect((model.workspace.configuration.plugins["removeMetadata"] != nil) !=
                (draft.draft?.configuration.plugins["removeMetadata"] != nil))
    }

    private func buttons(in view: NSView) -> [NSButton] {
        if let button = view as? NSButton { return [button] }
        return view.subviews.flatMap { buttons(in: $0) }
    }

    private func wait(_ test: () -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(8)
        while !test() {
            guard ContinuousClock.now < end else { throw SVGError.message("Timed out waiting for preset workflow.") }
            try await Task.sleep(for: .milliseconds(15))
        }
    }
}
