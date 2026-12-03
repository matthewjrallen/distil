import Foundation

public enum AssetImport {
    public struct Result: Sendable {
        public var assets: [SVGAsset] = []
        public var issues: [String] = []
    }

    public static func load(_ urls: [URL], recursive: Bool, limit: Int = SVGDocument.maximumInputBytes) -> Result {
        var result = Result()
        let manager = FileManager.default
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]

        func walk(_ url: URL, relative: [String], scanDirectory: Bool) {
            guard !Task.isCancelled else { return }
            do {
                let values = try url.resourceValues(forKeys: keys)
                guard values.isSymbolicLink != true else { return }
                if values.isDirectory == true, scanDirectory {
                    let children = try manager.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(keys),
                                                                   options: [.skipsHiddenFiles, .skipsPackageDescendants])
                    for child in children.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
                        walk(child, relative: relative + [url.lastPathComponent], scanDirectory: recursive)
                    }
                } else if values.isRegularFile == true, url.pathExtension.lowercased() == "svg" {
                    guard FileNames.valid(url.lastPathComponent), relative.allSatisfy(FileNames.validComponent),
                          let size = values.fileSize, size <= limit
                    else { throw SVGError.message("Unsupported filename or file exceeds the processing limit.") }
                    let data = try Data(contentsOf: url)
                    guard data.count <= limit else { throw SVGError.message("File exceeds the processing limit.") }
                    result.assets.append(make(name: url.lastPathComponent, data: data, path: url.path, relative: relative))
                } else if relative.isEmpty && values.isDirectory != true {
                    throw SVGError.message("Choose an SVG file or folder.")
                }
            } catch {
                result.issues.append("\(url.lastPathComponent) · \(error.localizedDescription)")
            }
        }

        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            walk(url, relative: [], scanDirectory: true)
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
        return result
    }

    public static func make(name: String, data: Data, path: String? = nil, relative: [String] = []) -> SVGAsset {
        do {
            let inspection = try SVGDocument.inspect(data)
            return SVGAsset(name: name, data: data, sourcePath: path, relativeDirectory: relative, inspection: inspection)
        } catch {
            var asset = SVGAsset(name: name, data: data, sourcePath: path, relativeDirectory: relative, inspection: .unavailable)
            asset.error = error.localizedDescription
            return asset
        }
    }
}
