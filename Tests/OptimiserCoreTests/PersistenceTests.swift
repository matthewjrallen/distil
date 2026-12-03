import Foundation
import Testing
import OptimiserCore

struct PersistenceTests {
    @Test func importsFolderAndPreservesEncodingAndRelativeLocations() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "Brand")
        let icons = folder.appending(path: "Icons")
        try FileManager.default.createDirectory(at: icons, withIntermediateDirectories: true)
        let data = try #require("""
        <?xml version="1.0" encoding="UTF-16"?>
        <svg xmlns="http://www.w3.org/2000/svg"><title>Éclat</title></svg>
        """.data(using: .utf16))
        try data.write(to: folder.appending(path: "Root.svg"))
        try data.write(to: icons.appending(path: "Icon.svg"))
        try FileManager.default.createSymbolicLink(at: icons.appending(path: "Loop"), withDestinationURL: folder)
        let recursive = AssetImport.load([folder], recursive: true)
        let flat = AssetImport.load([folder], recursive: false)
        #expect(recursive.assets.count == 2)
        #expect(flat.assets.count == 1)
        #expect(recursive.assets.first(where: { $0.name == "Icon.svg" })?.relativeDirectory == ["Brand", "Icons"])
        for asset in recursive.assets {
            #expect(asset.original == data)
            #expect(asset.error == nil)
            let source = try SVGDocument.text(asset.original)
            #expect(source.contains("Éclat"))
            #expect(source.contains("encoding=\"UTF-8\""))
        }
    }

    @Test func restoresSessionAndOpensLargeProjectAfterInterruptedWrite() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ProjectStore(directory: root.appending(path: "Projects"))
        var quick = Workspace()
        let svg = Data(#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"/>"#.utf8)
        quick.assets = (0..<512).map { SVGAsset(name: "Asset \($0).svg", data: svg) }
        try await store.saveSession(quick)
        #expect(try await store.loadSession() == quick)
        let project = try await store.duplicate(quick, name: "Large Project")
        let blobs = store.url(for: project.id).appending(path: "Assets")
        let before = try FileManager.default.contentsOfDirectory(atPath: blobs.path)
        #expect(before.count == 1)
        // Simulate an interrupted write by leaving a staged blob next to the last valid manifest.
        let abandoned = Data("<svg viewBox=\"0 0 1 1\"/>".utf8)
        try abandoned.write(to: blobs.appending(path: SVGAsset.digest(abandoned) + ".svg"), options: .atomic)
        let reopened = try await store.load(project.id)
        #expect(reopened == project)
        #expect(reopened.assets.count == 512)
        #expect(try await store.list().count == 1)
        try await store.clearSession()
        #expect(try await store.loadSession() == nil)
    }

    @Test func exportReplacementIsExplicitAndRejectsSymlinkFolders() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let destination = root.appending(path: "Output")
        let different = root.appending(path: "Other")
        for folder in [destination, different] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try FileManager.default.createSymbolicLink(at: destination.appending(path: "Brand"), withDestinationURL: different)
        let source = Data("<svg/>".utf8)
        let asset = SVGAsset(name: "asset.svg", data: source, relativeDirectory: ["Brand"])
        var options = AssetExport.Options()
        options.version = .original
        options.preserveFolders = true
        let attempted = try AssetExport.write(AssetExport.plan([asset], options: options), to: destination, conflict: .replace)
        #expect(attempted.exported.isEmpty)
        #expect(attempted.errors.count == 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: different.path).isEmpty)
        let existing = destination.appending(path: "exists.svg")
        try Data("old".utf8).write(to: existing)
        #expect(throws: (any Error).self) { try AssetExport.writeFile(source, to: existing, replace: false) }
        #expect(try Data(contentsOf: existing) == Data("old".utf8))
        try AssetExport.writeFile(source, to: existing, replace: true)
        #expect(try Data(contentsOf: existing) == source)
    }
}
