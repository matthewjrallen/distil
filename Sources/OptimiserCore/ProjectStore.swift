import Foundation

/// A commit consists of immutable, content-addressed blobs followed by one atomic manifest write.
public actor ProjectStore {
    public static let extensionName = "svgproject"
    public static let schemaVersion = 1
    public static let maximumAssets = 50_000
    private static let maximumContentBytes = 1024 * 1024 * 1024
    private static let maximumManifestBytes = 64 * 1024 * 1024
    public nonisolated let directory: URL

    public struct Summary: Identifiable, Equatable, Sendable {
        public let id: UUID
        public let name: String
        public let modifiedAt: Date
        public let count: Int
        public let icon: String
    }

    public init(directory: URL) { self.directory = directory }

    public nonisolated static func applicationDirectory() -> URL {
        let support = URL.applicationSupportDirectory
        // Distil uses the same project and session directory across the rename.
        return support.appending(path: "SVG Optimiser", directoryHint: .isDirectory)
    }

    public nonisolated func url(for id: UUID) -> URL {
        directory.appending(path: id.uuidString + "." + Self.extensionName, directoryHint: .isDirectory)
    }

    private var sessionURL: URL {
        directory.deletingLastPathComponent().appending(path: "Quick Session.svgproject", directoryHint: .isDirectory)
    }

    public func save(_ workspace: Workspace) throws {
        guard workspace.isProject else { throw SVGError.message("Choose Save as Project for this workspace.") }
        try Task.checkCancellation()
        try write(workspace, to: url(for: workspace.id))
    }

    public func saveSession(_ workspace: Workspace) throws {
        guard !workspace.isProject else { return }
        try Task.checkCancellation()
        try write(workspace, to: sessionURL)
    }

    public func loadSession() throws -> Workspace? {
        guard FileManager.default.fileExists(atPath: sessionURL.path) else { return nil }
        return try read(sessionURL, portable: false)
    }

    public func clearSession() throws {
        if FileManager.default.fileExists(atPath: sessionURL.path) { try FileManager.default.removeItem(at: sessionURL) }
    }

    public func load(_ id: UUID) throws -> Workspace {
        let workspace = try read(url(for: id), portable: false)
        guard workspace.id == id, workspace.isProject else { throw SVGError.message("Project identity is invalid.") }
        return workspace
    }

    public func list() throws -> [Summary] {
        let entries: [URL]
        do {
            entries = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return []
        }
        return entries.compactMap { url in
            guard url.pathExtension == Self.extensionName,
                  let record = try? manifest(at: url),
                  record.isProject, self.url(for: record.id).lastPathComponent == url.lastPathComponent
            else { return nil }
            return Summary(id: record.id, name: record.name, modifiedAt: record.modifiedAt,
                           count: record.assets.count, icon: record.icon)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public func duplicate(_ source: Workspace, name: String) throws -> Workspace {
        var workspace = source
        workspace.id = UUID()
        workspace.name = name
        workspace.isProject = true
        workspace.createdAt = .now
        workspace.modifiedAt = .now
        try save(workspace)
        return workspace
    }

    public func trash(_ id: UUID) throws {
        _ = try FileManager.default.trashItem(at: url(for: id), resultingItemURL: nil)
    }

    public func importPackage(_ package: URL) throws -> Workspace {
        let snapshot = try read(package, portable: true)
        return try duplicate(snapshot, name: snapshot.name)
    }

    public func exportPackage(_ workspace: Workspace, to destination: URL) throws {
        let staging = destination.deletingLastPathComponent().appending(path: ".svg-project-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: staging) }
        try write(workspace, to: staging, portable: true)
        try FileManager.default.moveItem(at: staging, to: destination)
    }

    private struct Manifest: Codable {
        var schema = ProjectStore.schemaVersion
        var id: UUID
        var name: String
        var isProject: Bool
        var notes: String
        var icon: String
        var colour: String?
        var createdAt: Date
        var modifiedAt: Date
        var configuration: Optimisation
        var presetName: String
        var presetID: UUID?
        var layout: String?
        var exportDirectory: String?
        var exportSuffix: String?
        var canvasDefaults: SVGCanvas.Request?
        var assets: [Record]

        struct Record: Codable {
            var id: UUID
            var originalName: String
            var name: String
            var original: String
            var edited: String?
            var elementEdits: SVGElementEditing.History?
            var canvasEdit: SVGCanvas.State?
            var artworkEdit: SVGArtwork.Transform?
            var sizing: SVGArtwork.Sizing?
            var optimised: String?
            var optimisedWith: Optimisation?
            var engineVersion: String?
            var optimisationWarnings: [String]?
            var overrides: Overrides
            var sourcePath: String?
            var relativeDirectory: [String]
            var importedAt: Date
            var modifiedAt: Date
            var tags: [String]
            var lastExported: Date?
            var error: String?
            var needsOptimisation: Bool

            var hashes: [String] { [original, edited, optimised].compactMap { $0 } }
        }
    }

    private func write(_ workspace: Workspace, to root: URL, portable: Bool = false) throws {
        guard workspace.assets.count <= Self.maximumAssets,
              Set(workspace.assets.map(\.id)).count == workspace.assets.count,
              !workspace.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw SVGError.message("The project name or asset collection exceeds the storage format limits.") }
        try workspace.configuration.validate()
        let fileManager = FileManager.default
        let blobs = root.appending(path: "Assets", directoryHint: .isDirectory)
        try fileManager.createDirectory(at: blobs, withIntermediateDirectories: true)
        try Self.checkDirectory(root)
        try Self.checkDirectory(blobs)
        let previous = try? manifest(at: root)
        var writtenHashes = Set<String>()
        var bytes = 0

        func saveBlob(_ data: Data, hash: String? = nil) throws -> String {
            let hash = hash ?? SVGAsset.digest(data)
            guard data.count <= SVGDocument.maximumInputBytes else {
                throw SVGError.message("A project SVG exceeds the per-file storage limit.")
            }
            if writtenHashes.insert(hash).inserted {
                bytes += data.count
                guard bytes <= Self.maximumContentBytes else {
                    throw SVGError.message("The project exceeds the 1 GiB storage limit.")
                }
            }
            let url = blobs.appending(path: hash + ".svg")
            if !FileManager.default.fileExists(atPath: url.path) {
                try data.write(to: url, options: .atomic)
            }
            return hash
        }

        let records = try workspace.assets.map { asset in
            guard FileNames.valid(asset.name), FileNames.valid(asset.originalName),
                  asset.relativeDirectory.allSatisfy(FileNames.validComponent)
            else { throw SVGError.message("The project contains an invalid filename.") }
            try asset.overrides.applying(to: workspace.configuration).validate()
            try asset.optimised?.configuration.validate()
            return try Manifest.Record(
                id: asset.id, originalName: asset.originalName, name: asset.name,
                original: saveBlob(asset.original, hash: asset.fingerprint),
                edited: asset.edited.map { try saveBlob($0) },
                elementEdits: asset.elementEdits.isEmpty ? nil : asset.elementEdits,
                canvasEdit: asset.canvasEdit, artworkEdit: asset.artworkEdit, sizing: asset.sizing,
                optimised: asset.optimised.map { try saveBlob($0.data) },
                optimisedWith: asset.optimised?.configuration, engineVersion: asset.optimised?.engineVersion,
                optimisationWarnings: asset.optimised?.warnings,
                overrides: asset.overrides, sourcePath: portable ? nil : asset.sourcePath,
                relativeDirectory: asset.relativeDirectory, importedAt: asset.importedAt,
                modifiedAt: asset.modifiedAt, tags: asset.tags, lastExported: asset.lastExported,
                error: asset.error, needsOptimisation: asset.needsOptimisation
            )
        }
        let manifest = Manifest(id: workspace.id, name: workspace.name, isProject: workspace.isProject,
            notes: workspace.notes, icon: workspace.icon, colour: workspace.colour, createdAt: workspace.createdAt,
            modifiedAt: workspace.modifiedAt, configuration: workspace.configuration, presetName: workspace.presetName,
            presetID: workspace.presetID,
            layout: workspace.layout, exportDirectory: portable ? nil : workspace.exportDirectory,
            exportSuffix: workspace.exportSuffix, canvasDefaults: workspace.canvasDefaults, assets: records)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let encoded = try encoder.encode(manifest)
        guard encoded.count <= Self.maximumManifestBytes else {
            throw SVGError.message("Project metadata exceeds the storage limit.")
        }
        try encoded.write(to: root.appending(path: "Project.json"), options: .atomic)

        if let previous {
            let live = Set(records.flatMap(\.hashes))
            for hash in Set(previous.assets.flatMap(\.hashes)).subtracting(live) where Self.isHash(hash) {
                try? fileManager.removeItem(at: blobs.appending(path: hash + ".svg"))
            }
        }
    }

    private struct Schema: Decodable { let schema: Int }

    private func manifest(at root: URL) throws -> Manifest {
        try Self.checkDirectory(root)
        let data = try Self.readFile(root.appending(path: "Project.json"), max: Self.maximumManifestBytes)
        let decoder = JSONDecoder()
        let header = try decoder.decode(Schema.self, from: data)
        switch header.schema {
        case 1: return try decoder.decode(Manifest.self, from: data)
        default: throw SVGError.message("Project format \(header.schema) is unsupported. Keep the package and open it with a compatible version.")
        }
    }

    private func read(_ root: URL, portable: Bool) throws -> Workspace {
        let record = try manifest(at: root)
        try record.configuration.validate()
        let blobs = root.appending(path: "Assets", directoryHint: .isDirectory)
        try Self.checkDirectory(blobs)
        guard record.assets.count <= Self.maximumAssets, Set(record.assets.map(\.id)).count == record.assets.count,
              !record.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw SVGError.message("Invalid project metadata.") }

        var loaded: [String: Data] = [:]
        var total = 0
        func loadBlob(_ hash: String) throws -> Data {
            guard Self.isHash(hash) else { throw SVGError.message("Invalid project asset identifier.") }
            if let existing = loaded[hash] { return existing }
            let data = try Self.readFile(blobs.appending(path: hash + ".svg"), max: SVGDocument.maximumInputBytes)
            total += data.count
            guard total <= Self.maximumContentBytes, SVGAsset.digest(data) == hash else {
                throw SVGError.message("The project exceeds its size limit or contains a damaged asset.")
            }
            loaded[hash] = data
            return data
        }

        var workspace = Workspace(id: record.id, name: record.name, isProject: record.isProject,
                                  preset: .init(name: record.presetName, configuration: record.configuration))
        workspace.presetID = record.presetID
        workspace.notes = record.notes
        workspace.icon = record.icon
        workspace.colour = record.colour
        workspace.createdAt = record.createdAt
        workspace.modifiedAt = record.modifiedAt
        workspace.layout = record.layout
        workspace.exportDirectory = portable ? nil : record.exportDirectory
        workspace.exportSuffix = record.exportSuffix
        workspace.canvasDefaults = record.canvasDefaults
        workspace.assets = try record.assets.map { item in
            guard FileNames.valid(item.name), FileNames.valid(item.originalName),
                  item.relativeDirectory.allSatisfy(FileNames.validComponent)
            else { throw SVGError.message("The package contains an unsafe filename.") }
            try item.overrides.applying(to: record.configuration).validate()
            let original = try loadBlob(item.original)
            let edited = try item.edited.map(loadBlob)
            let inspection = (try? SVGDocument.inspect(edited ?? original)) ?? .unavailable
            var asset = SVGAsset(id: item.id, name: item.originalName, data: original,
                                 sourcePath: portable ? nil : item.sourcePath, relativeDirectory: item.relativeDirectory,
                                 importedAt: item.importedAt, inspection: edited == nil ? inspection : nil)
            asset.inspection = inspection
            asset.name = item.name
            asset.edited = edited
            asset.elementEdits = item.elementEdits ?? SVGElementEditing.History()
            asset.canvasEdit = item.canvasEdit
            asset.artworkEdit = item.artworkEdit
            asset.sizing = item.sizing
            if let hash = item.optimised, let config = item.optimisedWith, let version = item.engineVersion {
                try config.validate()
                asset.optimised = .init(data: try loadBlob(hash), configuration: config, engineVersion: version, warnings: item.optimisationWarnings)
            } else if item.optimised != nil || item.optimisedWith != nil || item.engineVersion != nil {
                throw SVGError.message("An optimised asset is missing its version or settings.")
            }
            asset.overrides = item.overrides
            asset.tags = item.tags
            asset.modifiedAt = item.modifiedAt
            asset.lastExported = item.lastExported
            asset.error = item.error
            asset.needsOptimisation = item.needsOptimisation
            return asset
        }
        return workspace
    }

    private static func checkDirectory(_ url: URL) throws {
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true
        else { throw SVGError.message("A project directory must be a real folder.") }
    }

    private static func readFile(_ url: URL, max: Int) throws -> Data {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true, let size = values.fileSize, size <= max
        else { throw SVGError.message("The package contains an invalid or oversized file.") }
        let data = try Data(contentsOf: url)
        guard data.count <= max else { throw SVGError.message("Project file is too large.") }
        return data
    }

    private static func isHash(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}
