import Foundation

public enum AssetExport {
    public enum Conflict: String, CaseIterable, Identifiable, Sendable {
        case rename = "Keep both"
        case skip = "Skip"
        case replace = "Replace"
        public var id: Self { self }
    }

    public struct Options: Sendable {
        public var version: SVGVersion = .optimised
        public var suffix = ""
        public var preserveFolders = false
        public var keepSmallerOriginal = false
        public var conflict: Conflict = .rename
        public init() {}
    }

    public struct Item: Sendable {
        public let id: UUID
        public let components: [String]
        public let data: Data
        public var relativePath: String { components.joined(separator: "/") }
    }

    public struct Report: Sendable {
        public var exported: [UUID] = []
        public var files: [URL] = []
        public var skipped: [String] = []
        public var errors: [String] = []

        public init(exported: [UUID] = [], files: [URL] = [], skipped: [String] = [], errors: [String] = []) {
            self.exported = exported
            self.files = files
            self.skipped = skipped
            self.errors = errors
        }
    }

    public static func plan(_ assets: [SVGAsset], options: Options) throws -> [Item] {
        var used: [String: Set<String>] = [:]
        return try assets.compactMap { asset in
            guard var data = asset.data(for: options.version) else { return nil }
            if options.version == .optimised, options.keepSmallerOriginal, data.count > asset.original.count {
                data = asset.original
            }
            let name = FileNames.stem(asset.name) + options.suffix + ".svg"
            let path = options.preserveFolders ? asset.relativeDirectory : []
            guard FileNames.valid(name), path.allSatisfy(FileNames.validComponent) else {
                throw SVGError.message("Invalid export filename: \(name)")
            }
            let key = path.map(FileNames.folded).joined(separator: "/")
            let unique = FileNames.unique(name, excluding: &used[key, default: []])
            return Item(id: asset.id, components: path + [unique], data: data)
        }
    }

    public static func write(_ items: [Item], to folder: URL, conflict: Conflict) throws -> Report {
        var report = Report()
        var namesByFolder: [URL: Set<String>] = [:]
        for item in items {
            try Task.checkCancellation()
            do {
                var directory = folder
                for component in item.components.dropLast() {
                    directory = directory.appending(path: component, directoryHint: .isDirectory)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    let values = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                    guard values.isDirectory == true, values.isSymbolicLink != true else {
                        throw SVGError.message("The destination contains a linked or invalid folder.")
                    }
                }
                guard let name = item.components.last else { continue }
                var destination = directory.appending(path: name)
                if conflict == .rename {
                    if namesByFolder[directory] == nil {
                        namesByFolder[directory] = Set(try FileManager.default.contentsOfDirectory(atPath: directory.path)
                            .map(FileNames.folded))
                    }
                    let available = FileNames.unique(name, excluding: &namesByFolder[directory, default: []])
                    destination = directory.appending(path: available)
                }

                do {
                    try writeFile(item.data, to: destination, replace: conflict == .replace)
                } catch let error as CocoaError where error.code == .fileWriteFileExists && conflict == .skip {
                    report.skipped.append(item.relativePath)
                    continue
                }
                report.files.append(destination)
                report.exported.append(item.id)
            } catch {
                report.errors.append("\(item.relativePath) · \(error.localizedDescription)")
            }
        }
        return report
    }

    public static func writeFile(_ data: Data, to url: URL, replace: Bool) throws {
        if replace {
            if let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) {
                guard values.isRegularFile == true, values.isSymbolicLink != true else {
                    throw SVGError.message("An existing folder or symbolic link cannot be replaced.")
                }
            }
            try data.write(to: url, options: .atomic)
        } else {
            let staging = url.deletingLastPathComponent().appending(path: ".svg-export-" + UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: staging) }
            try data.write(to: staging, options: .atomic)
            // Linking publishes the fully written file and fails if a concurrent writer has taken the name.
            try FileManager.default.linkItem(at: staging, to: url)
        }
    }

    public static func zip(_ items: [Item], to url: URL, replace: Bool) throws -> Report {
        let staging = FileManager.default.temporaryDirectory.appending(path: "svg-export-" + UUID().uuidString)
        let folder = staging.appending(path: "Files")
        let archive = staging.appending(path: "Assets.zip")
        defer { try? FileManager.default.removeItem(at: staging) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let report = try write(items, to: folder, conflict: .rename)
        guard report.errors.isEmpty else { throw SVGError.message(report.errors.joined(separator: "\n")) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--norsrc", folder.path, archive.path]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw SVGError.message("The ZIP archive could not be created.") }
        try writeFile(Data(contentsOf: archive, options: .mappedIfSafe), to: url, replace: replace)
        return Report(exported: report.exported, files: [url], skipped: report.skipped, errors: [])
    }
}
