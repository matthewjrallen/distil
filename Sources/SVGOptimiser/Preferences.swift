import Foundation
import Observation
import OptimiserCore

enum Layout: String, CaseIterable, Identifiable {
    case grid = "Grid", list = "List", detail = "Detail"
    var id: Self { self }
    var symbol: String {
        switch self {
        case .grid: "square.grid.2x2"
        case .list: "list.bullet"
        case .detail: "rectangle.split.2x1"
        }
    }
}

@MainActor @Observable
final class Preferences {
    private let storage: UserDefaults?

    var automatic = true { didSet { storage?.set(automatic, forKey: "automatic") } }
    var keepDuplicateImports = false { didSet { storage?.set(keepDuplicateImports, forKey: "keepDuplicateImports") } }
    var recursive = true { didSet { storage?.set(recursive, forKey: "recursive") } }
    var rememberQuickConfiguration = false { didSet { storage?.set(rememberQuickConfiguration, forKey: "rememberQuickConfiguration") } }
    var lastQuickConfiguration: Preset? { didSet { store(lastQuickConfiguration, key: "lastQuickConfiguration") } }
    var showBatchSummaries = true { didSet { storage?.set(showBatchSummaries, forKey: "showBatchSummaries") } }
    var autosaveProjects = true { didSet { storage?.set(autosaveProjects, forKey: "autosaveProjects") } }
    var restoreSession = false { didSet { storage?.set(restoreSession, forKey: "restoreSession") } }
    var reopenProject = false { didSet { storage?.set(reopenProject, forKey: "reopenProject") } }
    var sidebar = true { didSet { storage?.set(sidebar, forKey: "sidebar") } }
    var inspector = true { didSet { storage?.set(inspector, forKey: "inspector") } }
    var appearance = "System" { didSet { storage?.set(appearance, forKey: "appearance") } }
    var background = "Checkerboard" { didSet { storage?.set(background, forKey: "background") } }
    var defaultLayout = Layout.grid { didSet { storage?.set(defaultLayout.rawValue, forKey: "layout") } }
    var thumbnailSize = 202.0 { didSet { storage?.set(thumbnailSize, forKey: "thumbnailSize") } }
    var advanced = false { didSet { storage?.set(advanced, forKey: "advanced") } }
    var workers = 2 { didSet { storage?.set(workers, forKey: "workers") } }
    var limitMiB = 16 { didSet { storage?.set(limitMiB, forKey: "limitMiB") } }
    var suffix = "" { didSet { storage?.set(suffix, forKey: "suffix") } }
    var exportMode = "Automatic" { didSet { storage?.set(exportMode, forKey: "exportMode") } }
    var exportDirectory = "" { didSet { storage?.set(exportDirectory, forKey: "exportDirectory") } }
    var preserveFolders = true { didSet { storage?.set(preserveFolders, forKey: "preserveFolders") } }
    var keepSmaller = false { didSet { storage?.set(keepSmaller, forKey: "keepSmaller") } }
    var backupOriginals = true { didSet { storage?.set(backupOriginals, forKey: "backupOriginals") } }
    var recent: [UUID] = [] { didSet { storage?.set(recent.map(\.uuidString), forKey: "recent") } }
    var defaultPreset: Preset = .balanced { didSet { store(defaultPreset, key: "defaultPreset") } }
    var projectPreset: Preset = .balanced { didSet { store(projectPreset, key: "projectPreset") } }
    var customPresets: [Preset] = [] { didSet { store(PresetLibrary(presets: customPresets), key: "presets") } }
    var canvasPresets: [SVGCanvas.Preset] = [] { didSet { store(canvasPresets, key: "canvasPresets") } }

    init(storage: UserDefaults? = .standard) {
        self.storage = storage
        guard let storage else { return }
        storage.register(defaults: [
            "automatic": true, "recursive": true, "sidebar": true, "inspector": true,
            "autosaveProjects": true, "showBatchSummaries": true,
            "thumbnailSize": 202.0, "workers": 2, "limitMiB": 16, "preserveFolders": true, "backupOriginals": true
        ])
        automatic = storage.bool(forKey: "automatic")
        keepDuplicateImports = storage.bool(forKey: "keepDuplicateImports")
        recursive = storage.bool(forKey: "recursive")
        rememberQuickConfiguration = storage.bool(forKey: "rememberQuickConfiguration")
        lastQuickConfiguration = load(Preset.self, key: "lastQuickConfiguration")
        showBatchSummaries = storage.bool(forKey: "showBatchSummaries")
        autosaveProjects = storage.bool(forKey: "autosaveProjects")
        restoreSession = storage.bool(forKey: "restoreSession")
        reopenProject = storage.bool(forKey: "reopenProject")
        sidebar = storage.bool(forKey: "sidebar")
        inspector = storage.bool(forKey: "inspector")
        appearance = storage.string(forKey: "appearance") ?? "System"
        background = storage.string(forKey: "background") ?? "Checkerboard"
        defaultLayout = Layout(rawValue: storage.string(forKey: "layout") ?? "") ?? .grid
        thumbnailSize = min(max(storage.double(forKey: "thumbnailSize"), 140), 300)
        advanced = storage.bool(forKey: "advanced")
        workers = min(max(storage.integer(forKey: "workers"), 1), 4)
        limitMiB = min(max(storage.integer(forKey: "limitMiB"), 1), 16)
        suffix = storage.string(forKey: "suffix") ?? ""
        exportMode = storage.string(forKey: "exportMode") ?? "Automatic"
        exportDirectory = storage.string(forKey: "exportDirectory") ?? ""
        preserveFolders = storage.bool(forKey: "preserveFolders")
        keepSmaller = storage.bool(forKey: "keepSmaller")
        backupOriginals = storage.bool(forKey: "backupOriginals")
        recent = (storage.stringArray(forKey: "recent") ?? []).compactMap(UUID.init(uuidString:))
        defaultPreset = load(Preset.self, key: "defaultPreset") ?? .balanced
        projectPreset = load(Preset.self, key: "projectPreset") ?? .balanced
        canvasPresets = load([SVGCanvas.Preset].self, key: "canvasPresets") ?? []
        if let library = load(PresetLibrary.self, key: "presets"), let presets = try? library.upgradedPresets() {
            customPresets = presets.filter { preset in !Preset.builtIn.contains(where: { $0.id == preset.id }) }
            if library.version < PresetLibrary.currentVersion {
                store(PresetLibrary(presets: customPresets), key: "presets")
            }
        }
        if !storage.bool(forKey: "styleElementRemovalPresetDefaultsMigrated") {
            defaultPreset = defaultPreset.enablingStyleElementRemoval()
            projectPreset = projectPreset.enablingStyleElementRemoval()
            lastQuickConfiguration = lastQuickConfiguration?.enablingStyleElementRemoval()
            store(defaultPreset, key: "defaultPreset")
            store(projectPreset, key: "projectPreset")
            if let lastQuickConfiguration { store(lastQuickConfiguration, key: "lastQuickConfiguration") }
            storage.set(true, forKey: "styleElementRemovalPresetDefaultsMigrated")
        }
    }

    var presets: [Preset] { Preset.builtIn + customPresets }

    private func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        storage?.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    private func store<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) { storage?.set(data, forKey: key) }
    }

    func reset() {
        automatic = true
        recursive = true
        keepDuplicateImports = false
        rememberQuickConfiguration = false
        lastQuickConfiguration = nil
        showBatchSummaries = true
        autosaveProjects = true
        restoreSession = false
        reopenProject = false
        sidebar = true
        inspector = true
        appearance = "System"
        background = "Checkerboard"
        defaultLayout = .grid
        advanced = false
        thumbnailSize = 202
        workers = 2
        limitMiB = 16
        suffix = ""
        exportMode = "Automatic"
        exportDirectory = ""
        preserveFolders = true
        keepSmaller = false
        backupOriginals = true
        defaultPreset = .balanced
        projectPreset = .balanced
    }
}
