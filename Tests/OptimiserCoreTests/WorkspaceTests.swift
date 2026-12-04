import Foundation
import Testing
@testable import OptimiserCore

struct WorkspaceTests {
    private let svg = Data(##"<svg xmlns="http://www.w3.org/2000/svg" width="24" height="16" viewBox="0 0 24 16"><title>Initial title</title><defs><linearGradient id="g"><stop stop-color="#00ff00"/></linearGradient></defs><rect fill="url(#g)" width="24" height="16"/><path fill="#00ff00" stroke="#00ff00" d="M0 0H10V16Z"/></svg>"##.utf8)

    @Test func duplicateNamesReserveCaseFoldedCopyNumbersAndFitTheFilenameLimit() {
        var used = Set(["icon.svg", "ICON-COPY.SVG", "icon-copy-2.svg"].map(FileNames.folded))
        #expect(FileNames.duplicate("icon.svg", excluding: &used) == "icon-copy-3.svg")
        #expect(FileNames.duplicate("icon-copy-3.svg", excluding: &used) == "icon-copy-4.svg")
        let long = String(repeating: "é", count: 125) + ".SVG"
        let first = FileNames.duplicate(long, excluding: &used)
        let second = FileNames.duplicate(long, excluding: &used)
        #expect(FileNames.valid(first) && first.hasSuffix("-copy.svg"))
        #expect(FileNames.valid(second) && second.hasSuffix("-copy-2.svg"))
    }

    @Test func overrideChangesOnePropertyAndHonoursDefaults() throws {
        let base = Preset.balanced.configuration
        var first = Overrides()
        first.plugins["cleanupIds"] = .enabled(["remove": .bool(false)])
        var second = Overrides()
        second.plugins["removeMetadata"] = .disabled
        first.precision = 6
        second.precision = 6
        #expect(first.applying(to: base).precision == 6)
        #expect(first.applying(to: base).plugins["cleanupIds"]?["remove"] == .bool(false))
        #expect(second.applying(to: base).plugins["removeMetadata"] == nil)
        let replacement = Overrides(replacingWith: .init(), presetName: "Empty")
        #expect(replacement.applying(to: base).plugins.isEmpty)
    }

    @Test func selectionHonoursAnchorAndCommand() {
        let ids = (0..<5).map { _ in UUID() }
        #expect(Selection.clicking(ids[1], ordered: ids, current: [ids[4]], anchor: ids[3], extending: true, toggling: false) == Set(ids[1...3]))
        #expect(Selection.clicking(ids[2], ordered: ids, current: [ids[2], ids[4]], anchor: nil, extending: false, toggling: true) == [ids[4]])
    }

    @Test func editPaintLeavesGradientReferencesAndOriginalIntact() throws {
        let result = try SVGDocument.editing(svg, with: .replacePaint(old: "#00ff00", new: "currentColor", throughout: true))
        let text = try SVGDocument.text(result)
        #expect(text.contains("fill=\"currentColor\""))
        #expect(text.contains("stroke=\"currentColor\""))
        #expect(text.contains("stop-color=\"#00ff00\""))
        #expect(text.contains("url(#g)"))
        let width = try SVGDocument.editing(result, with: .attribute(name: "width", value: "50%"))
        #expect(try SVGDocument.inspect(width).width == "50%")
        #expect(try SVGDocument.inspect(svg).width == "24")
        #expect(throws: SVGError.self) { try SVGDocument.editing(svg, with: .attribute(name: "viewBox", value: "0 0 -5 7")) }
    }

    @Test func marksUnsafeAndExternalReferences() throws {
        let data = Data(##"<svg xmlns="http://www.w3.org/2000/svg" onload="noop()"><style>@import "theme.css";</style><image href="images/texture.png"/><use href="#local"/></svg>"##.utf8)
        let info = try SVGDocument.inspect(data)
        #expect(info.hasActiveContent)
        #expect(info.requiresWebPreview)
        #expect(info.references == ["images/texture.png", "theme.css"])
        let entity = Data(#"<!DOCTYPE svg [<!ENTITY ref SYSTEM "file:///private/tmp/never-read">]><svg>&ref;</svg>"#.utf8)
        #expect(throws: SVGError.self) { try SVGDocument.inspect(entity) }
    }

    @Test func roundTripsPresetAndSupportedJSON() throws {
        let configuration = Preset.builtIn[2].configuration
        let encoded = try SVGOJSON.encode(configuration)
        #expect(try SVGOJSON.decode(encoded) == configuration)
        let library = PresetLibrary(presets: [.init(name: "My preset", configuration: configuration)])
        let roundTrip = try JSONDecoder().decode(PresetLibrary.self, from: JSONEncoder().encode(library))
        try roundTrip.validate()
        #expect(roundTrip.presets == library.presets)
        for json in [#"{"plugins":["removeComments","removeComments"]}"#, #"{"plugins":["customPlugin"]}"#,
                     #"{"plugins":["removeDimensions","removeViewBox"]}"#] {
            #expect(throws: SVGError.self) { try SVGOJSON.decode(Data(json.utf8)) }
        }
    }

    @Test func reportsWeightedStatistics() {
        var small = SVGAsset(name: "small.svg", data: Data(repeating: 120, count: 100), inspection: .unavailable)
        small.optimised = .init(data: Data(repeating: 120, count: 50), configuration: .init(), engineVersion: "1")
        small.needsOptimisation = false
        var large = SVGAsset(name: "large.svg", data: Data(repeating: 120, count: 900), inspection: .unavailable)
        large.optimised = .init(data: Data(repeating: 120, count: 810), configuration: .init(), engineVersion: "1")
        large.needsOptimisation = false
        let counts = ByteStatistics([small, large])
        #expect(counts.savings == 140)
        #expect(counts.ratio == 0.14)
    }

    @Test func namingRulesAndCaseFoldedCollisions() {
        var rule = RenameRule()
        rule.webSafe = true
        rule.numbered = true
        #expect(rule.name(for: "Crème Icon.svg", index: 0) == "creme-icon-01.svg")
        var used = Set([FileNames.folded("Icon.svg")])
        #expect(FileNames.unique("icon.svg", excluding: &used) == "icon (2).svg")
        #expect(!FileNames.valid("../escape.svg"))
    }

    @Test func projectsRetainIndependentVersionsAndRejectCorruption() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ProjectStore(directory: directory.appending(path: "Projects"))
        var project = Workspace(name: "Illustrations", isProject: true, preset: .balanced)
        var asset = SVGAsset(name: "icon.svg", data: svg, sourcePath: "/tmp/missing-svg-asset.svg", relativeDirectory: ["Brand"])
        asset.edited = try SVGDocument.editing(svg, with: .element(name: "title", value: "Edited"))
        let configuration = project.configuration
        asset.optimised = try await SVGOEngine().optimise(asset.working, configuration: configuration, assetID: asset.id)
        asset.needsOptimisation = false
        project.assets = [asset]
        try await store.save(project)
        let reopened = try await store.load(project.id)
        #expect(reopened.assets == project.assets)
        #expect(reopened.configuration == configuration)
        #expect(reopened.assets.first?.optimised?.engineVersion == SVGOEngine.version)
        let exported = directory.appending(path: "Portable.svgproject")
        try await store.exportPackage(project, to: exported)
        let imported = try await store.importPackage(exported)
        #expect(imported.id != project.id)
        #expect(imported.assets.first?.sourcePath == nil)
        #expect(imported.assets.first?.original == svg)
        #expect(imported.assets.first?.relativeDirectory == ["Brand"])
        let manifest = exported.appending(path: "Project.json")
        let json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: manifest)) as? [String: Any])
        var future = json
        future["schema"] = 900
        try JSONSerialization.data(withJSONObject: future).write(to: manifest, options: .atomic)
        await #expect(throws: SVGError.self) { try await store.importPackage(exported) }
        let path = store.url(for: project.id).appending(path: "Assets/\(asset.fingerprint).svg")
        try Data("damaged".utf8).write(to: path, options: .atomic)
        await #expect(throws: SVGError.self) { try await store.load(project.id) }
    }

    @Test func exportDoesNotOverwriteWithoutPolicyAndArchivesFolders() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let asset = SVGAsset(name: "one.svg", data: svg, relativeDirectory: ["Brand", "Icons"])
        var options = AssetExport.Options()
        options.version = .original
        options.preserveFolders = true
        let items = try AssetExport.plan([asset], options: options)
        #expect(items.first?.relativePath == "Brand/Icons/one.svg")
        let first = try AssetExport.write(items, to: folder, conflict: .skip)
        #expect(first.exported == [asset.id])
        let second = try AssetExport.write(items, to: folder, conflict: .skip)
        #expect(second.exported.isEmpty)
        #expect(second.skipped.count == 1)
        let third = try AssetExport.write(items, to: folder, conflict: .rename)
        #expect(third.files.first?.lastPathComponent == "one (2).svg")
        let archive = folder.appending(path: "icons.zip")
        let zipped = try AssetExport.zip(items, to: archive, replace: false)
        #expect(zipped.exported == [asset.id])
        #expect((try Data(contentsOf: archive)).starts(with: [0x50, 0x4B]))
    }
}
