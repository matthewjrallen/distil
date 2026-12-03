import AppKit
import Foundation
import OptimiserCore
import SwiftUI
@testable import SVGOptimiser
import Testing

@MainActor
struct WorkspaceWorkflowTests {
    private static let artwork = Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="20" height="12"><!-- example --><path d="M.1234 0H12V7Z"/></svg>"#.utf8)

    @Test func sourceEditorScrollsToEndOfLongMinifiedLine() throws {
        let scroll = SourceEditor.makeScrollView(coordinator: .init(binding: .constant("")))
        scroll.frame = NSRect(x: 0, y: 0, width: 360, height: 160)
        scroll.layoutSubtreeIfNeeded()
        let editor = try #require(scroll.documentView as? NSTextView)
        let layout = try #require(editor.layoutManager)
        let container = try #require(editor.textContainer)
        editor.string = "<svg>" + String(repeating: "0123456789", count: 1_000) + "</svg>"
        layout.ensureLayout(for: container)
        scroll.layoutSubtreeIfNeeded()

        let endOfLine = layout.usedRect(for: container).maxX + editor.textContainerOrigin.x
        let width = scroll.contentView.bounds.width
        #expect(editor.frame.width > width)
        scroll.contentView.scroll(to: NSPoint(x: editor.frame.maxX - width, y: 0))
        #expect(scroll.documentVisibleRect.maxX >= endOfLine)
    }

    @Test func migratesLegacyPresetsAndPersistsStyleRemovalOptOut() throws {
        struct LegacyLibrary: Encodable {
            let version = 1
            let presets: [Preset]
        }

        let name = "DistilTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let plugin = Plugin.removeStyleElement.id
        var configuration = Optimisation()
        configuration.precision = 6
        configuration.plugins["removeComments"] = [:]
        let custom = Preset(name: "Brand", configuration: configuration)
        let data = try JSONEncoder().encode(custom)
        defaults.set(try JSONEncoder().encode(LegacyLibrary(presets: [custom])), forKey: "presets")
        for key in ["defaultPreset", "projectPreset", "lastQuickConfiguration"] {
            defaults.set(data, forKey: key)
        }

        let prefs = Preferences(storage: defaults)
        let migrated = try #require(prefs.customPresets.first)
        #expect(migrated.id == custom.id)
        #expect(migrated.name == custom.name)
        #expect(migrated.configuration.precision == 6)
        #expect(migrated.configuration.plugins["removeComments"] != nil)
        #expect(migrated.configuration.plugins[plugin] != nil)
        #expect(prefs.defaultPreset.configuration.plugins[plugin] != nil)
        #expect(prefs.projectPreset.configuration.plugins[plugin] != nil)
        #expect(prefs.lastQuickConfiguration?.configuration.plugins[plugin] != nil)

        prefs.customPresets[0].configuration.plugins[plugin] = nil
        prefs.defaultPreset.configuration.plugins[plugin] = nil
        let reloaded = Preferences(storage: defaults)
        #expect(reloaded.customPresets[0].configuration.plugins[plugin] == nil)
        #expect(reloaded.defaultPreset.configuration.plugins[plugin] == nil)
    }

    @Test func bulkSettingsLeaveOtherOverridesAndSupportUndo() throws {
        let preferences = Preferences(storage: nil)
        preferences.automatic = false
        let model = WorkspaceModel(preferences: preferences)
        var first = SVGAsset(name: "First.svg", data: Self.artwork)
        first.overrides.plugins["removeTitle"] = .enabled([:])
        let second = SVGAsset(name: "Second.svg", data: Self.artwork)
        let third = SVGAsset(name: "Third.svg", data: Self.artwork)
        model.workspace.assets = [first, second, third]
        model.selection = [first.id, second.id]
        #expect(model.configurations.map { $0.plugins["removeTitle"] != nil } == [true, false])
        model.editSettings({ $0.precision = 5 }, override: { override, _ in override.precision = 5 })
        #expect(model.configurations.map(\.precision) == [5, 5])
        #expect(model.workspace.assets[0].overrides.plugins["removeTitle"] == .enabled([:]))
        #expect(model.workspace.assets[2].overrides.isEmpty)
        model.undo.undo()
        #expect(model.configurations.map(\.precision) == [3, 3])
        model.undo.redo()
        #expect(model.configurations.map(\.precision) == [5, 5])
    }

    @Test func inspectorSettingsRefreshTheOptimisedSource() async throws {
        let model = WorkspaceModel(preferences: Preferences(storage: nil))
        let asset = SVGAsset(name: "Artwork.svg", data: Self.artwork)
        model.workspace.assets = [asset]
        model.selection = [asset.id]
        model.optimise([asset])
        try await waitUntil { model.processing.isEmpty }
        let first = try #require(model.focused?.data(for: .optimised))
        #expect(!String(decoding: first, as: UTF8.self).contains("<!--"))

        model.editSettings({ $0.plugins["removeComments"] = nil }, override: { overrides, _ in
            overrides.plugins["removeComments"] = .disabled
        })
        #expect(model.focused?.optimised?.data == first)
        try await waitUntil { model.processing.isEmpty }
        let updated = try #require(model.focused?.data(for: .optimised))
        #expect(model.focused?.id == asset.id)
        #expect(String(decoding: updated, as: UTF8.self).contains("<!--example-->"))
    }

    @Test func inspectorCheckboxRefreshesTheVisibleOptimisedEditor() async throws {
        let model = WorkspaceModel(preferences: Preferences(storage: nil))
        let asset = SVGAsset(name: "Artwork.svg", data: Self.artwork)
        model.workspace.assets = [asset]
        model.focus(asset.id)
        model.optimise([asset])
        try await waitUntil { model.processing.isEmpty }
        let initial = try #require(model.focused?.data(for: .optimised))
        let hosting = NSHostingView(rootView: InspectorAndSource(model: model))
        hosting.frame = NSRect(x: 0, y: 0, width: 900, height: 650)
        let window = NSWindow(contentRect: hosting.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = hosting
        defer { window.contentView = nil }

        try await waitUntil {
            hosting.layoutSubtreeIfNeeded()
            return self.descendant(of: hosting, type: NSTextView.self) { !$0.string.isEmpty } != nil
        }
        let editor = try #require(descendant(of: hosting, type: NSTextView.self) { !$0.string.isEmpty })
        try #require(!editor.isEditable, "Source should open on the read-only Optimised version.")
        #expect(editor.string == String(decoding: initial, as: UTF8.self))
        let pretty = try #require(descendant(of: hosting, type: NSButton.self) { $0.title == "Pretty-print output" })
        pretty.performClick(nil)
        try await waitUntil { model.processing.isEmpty }
        let result = try #require(model.focused?.data(for: .optimised))
        try #require(result != initial)
        try await waitUntil { editor.string == String(decoding: result, as: UTF8.self) }

        pretty.performClick(nil)
        try await waitUntil { model.processing.isEmpty }
        #expect(model.focused?.data(for: .optimised) == initial)
        try await waitUntil { editor.string == String(decoding: initial, as: UTF8.self) }
    }

    @Test func supersededOptimisationCannotOverwriteEditedSource() async throws {
        let engine = PausingEngine()
        let preferences = Preferences(storage: nil)
        let model = WorkspaceModel(preferences: preferences, engines: [engine])
        let asset = SVGAsset(name: "Artwork.svg", data: Self.artwork)
        model.workspace.assets = [asset]
        model.optimise([asset])
        try await waitUntil { await engine.started }
        let edited = try SVGDocument.editing(asset.working, with: .attribute(name: "width", value: "30"))
        model.setSource(edited, id: asset.id)
        try await waitUntil { model.processing.isEmpty }
        #expect(model.workspace.assets[0].optimised?.data == edited)
        await engine.releaseFirst()
        try await waitUntil { await engine.finishedFirst }
        #expect(model.workspace.assets[0].original == Self.artwork)
        #expect(model.workspace.assets[0].optimised?.data == edited)
    }

    @Test func quickWorkspaceBecomesAnAutosavedProject() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ProjectStore(directory: root.appending(path: "Projects"))
        let preferences = Preferences(storage: nil)
        preferences.automatic = false
        let model = WorkspaceModel(preferences: preferences, store: store)
        let asset = SVGAsset(name: "Draft.svg", data: Self.artwork)
        model.workspace.assets = [asset]
        model.startProject(from: [asset], inherit: true)
        var draft = try #require(model.projectDraft)
        draft.name = "Brand"
        await model.finishProject(draft)
        let id = model.workspace.id
        #expect(model.workspace.isProject)
        model.rename([asset.id: "Logo.svg"])
        try await waitUntil { model.saveState == .saved }
        let project = try await store.load(id)
        #expect(project.name == "Brand")
        #expect(project.assets.first?.name == "Logo.svg")
        #expect(project.assets.first?.original == Self.artwork)
        await model.openQuick()
        #expect(model.workspace.assets.first?.name == "Draft.svg")
        await model.openProject(id)
        #expect(model.workspace.assets.first?.name == "Logo.svg")
    }

    private func waitUntil(_ condition: () async -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(4)
        while !(await condition()) {
            guard clock.now < deadline else { throw SVGError.message("Timed out waiting for workspace state.") }
            try await Task.sleep(for: .milliseconds(15))
        }
    }

    private func descendant<View: NSView>(of root: NSView, type: View.Type, matching: (View) -> Bool) -> View? {
        if let view = root as? View, matching(view) { return view }
        for child in root.subviews {
            if let view = descendant(of: child, type: type, matching: matching) { return view }
        }
        return nil
    }
}

private struct InspectorAndSource: View {
    let model: WorkspaceModel

    var body: some View {
        HStack {
            if let asset = model.focused {
                AssetDetail(asset: asset, model: model, initialMode: .source)
            }
            OptimisationInspector(model: model).frame(width: 280)
        }
    }
}

private actor PausingEngine: SVGOptimising {
    var started = false
    var finishedFirst = false
    private var resumed: CheckedContinuation<Void, Never>?

    func optimise(_ source: Data, configuration: Optimisation, assetID: UUID) async throws -> OptimisedSVG {
        if !started {
            await withCheckedContinuation {
                resumed = $0
                started = true
            }
            finishedFirst = true
        }
        return OptimisedSVG(data: source, configuration: configuration, engineVersion: "Test")
    }

    func releaseFirst() {
        resumed?.resume()
        resumed = nil
    }
}
