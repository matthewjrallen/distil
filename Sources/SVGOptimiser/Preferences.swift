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
    private var applicationDefault: Preset = .balanced { didSet { store(applicationDefault, key: "defaultPreset") } }
    private var projectDefault: Preset = .balanced { didSet { store(projectDefault, key: "projectPreset") } }
    var defaultPreset: Preset {
        get { presets.first { $0.id == applicationDefault.id } ?? applicationDefault }
        set { applicationDefault = newValue }
    }
    var projectPreset: Preset {
        get { presets.first { $0.id == projectDefault.id } ?? projectDefault }
        set { projectDefault = newValue }
    }
    private(set) var customisedBuiltIns: [Preset] = [] {
        didSet { store(customisedBuiltIns, key: "customisedBuiltIns") }
    }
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
        applicationDefault = load(Preset.self, key: "defaultPreset") ?? .balanced
        projectDefault = load(Preset.self, key: "projectPreset") ?? .balanced
        customisedBuiltIns = (load([Preset].self, key: "customisedBuiltIns") ?? []).filter { preset in
            Self.factoryPreset(preset.id) != nil && (try? preset.configuration.validate()) != nil
        }
        canvasPresets = load([SVGCanvas.Preset].self, key: "canvasPresets") ?? []
        if let library = load(PresetLibrary.self, key: "presets"), let presets = try? library.upgradedPresets() {
            var names = Set((builtInPresets + Preset.builtIn).map { FileNames.folded($0.name) })
            customPresets = presets.filter { Self.factoryPreset($0.id) == nil }.map {
                var preset = $0
                preset.name = Self.reserveName(preset.name, using: &names)
                return preset
            }
            if library.version < PresetLibrary.currentVersion || presets != customPresets {
                store(PresetLibrary(presets: customPresets), key: "presets")
            }
        }
        if !storage.bool(forKey: "styleElementRemovalPresetDefaultsMigrated") {
            applicationDefault = applicationDefault.enablingStyleElementRemoval()
            projectDefault = projectDefault.enablingStyleElementRemoval()
            lastQuickConfiguration = lastQuickConfiguration?.enablingStyleElementRemoval()
            store(applicationDefault, key: "defaultPreset")
            store(projectDefault, key: "projectPreset")
            if let lastQuickConfiguration { store(lastQuickConfiguration, key: "lastQuickConfiguration") }
            storage.set(true, forKey: "styleElementRemovalPresetDefaultsMigrated")
        }
        for saved in [applicationDefault, projectDefault] where !presets.contains(where: { $0.id == saved.id }) {
            var preset = saved
            preset.name = availableName(preset.name)
            if (try? savePreset(preset)) == nil { continue }
        }
    }

    var builtInPresets: [Preset] {
        Preset.builtIn.map { factory in customisedBuiltIns.first { $0.id == factory.id } ?? factory }
    }

    var presets: [Preset] { builtInPresets + customPresets }

    static func factoryPreset(_ id: UUID) -> Preset? { Preset.builtIn.first { $0.id == id } }

    func nameIsAvailable(_ name: String, for id: UUID? = nil) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && !(presets + Preset.builtIn).contains {
            $0.id != id && FileNames.folded($0.name) == FileNames.folded(trimmed)
        }
    }

    func availableName(_ base: String) -> String {
        var names = Set((presets + Preset.builtIn).map { FileNames.folded($0.name) })
        return Self.reserveName(base, using: &names)
    }

    private static func reserveName(_ base: String, using names: inout Set<String>) -> String {
        let clean = base.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = clean.isEmpty ? "Untitled Preset" : clean
        var candidate = name
        var index = 2
        while !names.insert(FileNames.folded(candidate)).inserted {
            candidate = "\(name) \(index)"
            index += 1
        }
        return candidate
    }

    func savePreset(_ draft: Preset) throws {
        var preset = draft
        preset.name = preset.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let notes = preset.description?.trimmingCharacters(in: .whitespacesAndNewlines)
        preset.description = notes?.isEmpty == false ? notes : nil
        guard nameIsAvailable(preset.name, for: preset.id) else {
            throw SVGError.message("Enter a nonempty, unique preset name.")
        }
        try preset.configuration.validate()
        if let factory = Self.factoryPreset(preset.id) {
            customisedBuiltIns.removeAll { $0.id == preset.id }
            if factory != preset { customisedBuiltIns.append(preset) }
        } else if let index = customPresets.firstIndex(where: { $0.id == preset.id }) {
            customPresets[index] = preset
        } else {
            customPresets.append(preset)
        }
    }

    func duplicatePreset(_ preset: Preset) throws -> Preset {
        let copy = Preset(name: availableName(preset.name + " Copy"), description: preset.description,
                          configuration: preset.configuration)
        try savePreset(copy)
        return copy
    }

    func restoreFactoryPreset(_ id: UUID) {
        customisedBuiltIns.removeAll { $0.id == id }
    }

    func deletePreset(_ id: UUID, replacement: UUID? = nil) throws {
        guard customPresets.contains(where: { $0.id == id }) else { return }
        if defaultPreset.id == id {
            guard let replacement, replacement != id, let next = presets.first(where: { $0.id == replacement }) else {
                throw SVGError.message("Choose a replacement application default.")
            }
            defaultPreset = next
        }
        if projectPreset.id == id { projectPreset = defaultPreset }
        customPresets.removeAll { $0.id == id }
    }

    func movePreset(_ id: UUID, by offset: Int) {
        guard let index = customPresets.firstIndex(where: { $0.id == id }),
              customPresets.indices.contains(index + offset) else { return }
        customPresets.swapAt(index, index + offset)
    }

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
