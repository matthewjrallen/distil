import CryptoKit
import Foundation

public enum SVGError: LocalizedError, Sendable {
    case message(String)
    public var errorDescription: String? {
        switch self { case .message(let text): text }
    }
}

public enum SVGVersion: String, CaseIterable, Codable, Sendable, Identifiable {
    case original = "Original"
    case edited = "Edited"
    case optimised = "Optimised"
    public var id: Self { self }
}

public struct OptimisedSVG: Equatable, Codable, Sendable {
    public let data: Data
    public let configuration: Optimisation
    public let engineVersion: String
    public let warnings: [String]?

    public init(data: Data, configuration: Optimisation, engineVersion: String, warnings: [String]? = nil) {
        self.data = data
        self.configuration = configuration
        self.engineVersion = engineVersion
        self.warnings = warnings
    }
}

public struct SVGAsset: Identifiable, Equatable, Sendable {
    public var id: UUID
    public let originalName: String
    public var name: String
    public let original: Data
    public var edited: Data?
    public var elementEdits = SVGElementEditing.History()
    public var canvasEdit: SVGCanvas.State?
    public var artworkEdit: SVGArtwork.Transform?
    public var sizing: SVGArtwork.Sizing?
    public var optimised: OptimisedSVG?
    public var overrides = Overrides()
    public var tags: [String] = []
    public private(set) var sourcePath: String?
    public let relativeDirectory: [String]
    public private(set) var importedAt: Date
    public var modifiedAt: Date
    public var lastExported: Date?
    public var error: String?
    public var needsOptimisation = true
    public let fingerprint: String
    public let originalInspection: SVGInspection
    public var inspection: SVGInspection

    public init(id: UUID = UUID(), name: String, data: Data, sourcePath: String? = nil,
                relativeDirectory: [String] = [], importedAt: Date = .now,
                inspection: SVGInspection? = nil) {
        self.id = id
        self.name = name
        self.originalName = name
        self.original = data
        self.sourcePath = sourcePath
        self.relativeDirectory = relativeDirectory
        self.importedAt = importedAt
        self.modifiedAt = importedAt
        self.fingerprint = Self.digest(data)
        let originalInspection = inspection ?? ((try? SVGDocument.inspect(data)) ?? .unavailable)
        self.originalInspection = originalInspection
        self.inspection = originalInspection
    }

    public func duplicated(named name: String, at date: Date = .now) -> Self {
        var copy = self
        copy.id = UUID()
        copy.name = name
        copy.importedAt = date
        copy.modifiedAt = date
        // The duplicate owns its export history and has no external source to replace.
        copy.sourcePath = nil
        copy.lastExported = nil
        return copy
    }

    public var working: Data { edited ?? original }

    public var hasManualEdits: Bool {
        edited != nil || canvasEdit != nil || artworkEdit != nil || !elementEdits.isEmpty
    }

    public func data(for version: SVGVersion) -> Data? {
        switch version {
        case .original: original
        case .edited: working
        case .optimised: needsOptimisation ? nil : optimised?.data
        }
    }

    public func configuration(in workspace: Workspace) -> Optimisation {
        overrides.applying(to: workspace.configuration)
    }

    public var hasUnexportedChanges: Bool { lastExported.map { $0 < modifiedAt } ?? true }

    public var savings: Int? { data(for: .optimised).map { original.count - $0.count } }
    public var reduction: Double? { savings.map { original.isEmpty ? 0 : Double($0) / Double(original.count) } }

    public static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

public struct Workspace: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var isProject: Bool
    public var notes = ""
    public var icon = "folder"
    public var colour: String?
    public var createdAt = Date.now
    public var modifiedAt = Date.now
    public var configuration: Optimisation
    public var presetName: String
    public var presetID: UUID?
    public var assets: [SVGAsset] = []
    public var layout: String?
    public var exportDirectory: String?
    public var exportSuffix: String?
    public var canvasDefaults: SVGCanvas.Request?

    public init(id: UUID = UUID(), name: String = "Quick Workspace", isProject: Bool = false,
                preset: Preset = .balanced) {
        self.id = id
        self.name = name
        self.isProject = isProject
        self.configuration = preset.configuration
        self.presetName = preset.name
        self.presetID = preset.id
    }
}

public struct ByteStatistics: Equatable, Sendable {
    public var files = 0
    public var optimisedFiles = 0
    public var original = 0
    public var output = 0
    public var savings: Int { original - output }
    public var ratio: Double { original == 0 ? 0 : Double(savings) / Double(original) }

    public init(_ assets: [SVGAsset]) {
        for asset in assets {
            files += 1
            original += asset.original.count
            if let result = asset.data(for: .optimised) {
                optimisedFiles += 1
                output += result.count
            } else {
                output += asset.original.count
            }
        }
    }
}

public enum Selection {
    public static func clicking(_ id: UUID, ordered: [UUID], current: Set<UUID>, anchor: UUID?,
                                extending: Bool, toggling: Bool) -> Set<UUID> {
        if extending, let anchor, let start = ordered.firstIndex(of: anchor), let end = ordered.firstIndex(of: id) {
            let range = Set(ordered[min(start, end)...max(start, end)])
            return toggling ? current.union(range) : range
        }
        if toggling { return current.symmetricDifference([id]) }
        return [id]
    }
}
