import AppKit
import OptimiserCore
import SwiftUI
import UniformTypeIdentifiers

enum ExportScope: String, CaseIterable, Identifiable {
    case selection = "Selected files", all = "All files", filtered = "Filtered files", optimised = "Optimised files"
    var id: Self { self }
}

enum ExportMode: String, CaseIterable, Identifiable {
    case save = "Save As", folder = "Folder", zip = "ZIP archive", alongside = "Alongside originals", replace = "Replace originals"
    var id: Self { self }
}

extension WorkspaceModel {
    func requestExport(_ scope: ExportScope) {
        exportScope = scope == .selection && selection.isEmpty ? .all : scope
        showExport = true
    }

    func assets(in scope: ExportScope) -> [SVGAsset] {
        switch scope {
        case .selection: selected
        case .all: workspace.assets
        case .filtered: visible
        case .optimised: workspace.assets.filter { $0.data(for: .optimised) != nil }
        }
    }

    func copy(_ version: SVGVersion = .optimised, uri: Bool = false, asset: SVGAsset? = nil) {
        guard let data = (asset ?? focused)?.data(for: version), let source = try? SVGDocument.text(data) else {
            status = "Run optimisation to copy the resulting SVG."
            return
        }
        let text = uri ? "data:image/svg+xml;base64," + data.base64EncodedString() : source
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        status = uri ? "Copied SVG data URI" : "Copied \(version.rawValue.lowercased()) SVG"
    }

    func export(_ assets: [SVGAsset], mode: ExportMode, options: AssetExport.Options) {
        let items: [AssetExport.Item]
        do { items = try AssetExport.plan(assets, options: options) }
        catch { report("Export could not be prepared", error); return }
        guard !items.isEmpty, !exporting else { return }
        let snapshotID = workspace.id
        let defaultDirectory = workspace.exportDirectory ?? preferences.exportDirectory
        var destination: URL?
        var replace = false
        switch mode {
        case .folder:
            let panel = NSOpenPanel()
            panel.title = "Choose Export Folder"
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.canCreateDirectories = true
            if !defaultDirectory.isEmpty { panel.directoryURL = URL(fileURLWithPath: defaultDirectory) }
            guard panel.runModal() == .OK else { return }
            destination = panel.url
        case .save, .zip:
            let panel = NSSavePanel()
            panel.allowedContentTypes = mode == .zip ? [.zip] : [.svg]
            panel.nameFieldStringValue = mode == .zip ? workspace.name + ".zip" : items[0].components.last ?? "Asset.svg"
            if !defaultDirectory.isEmpty { panel.directoryURL = URL(fileURLWithPath: defaultDirectory) }
            guard panel.runModal() == .OK else { return }
            destination = panel.url
            replace = panel.url.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        case .alongside:
            break
        case .replace:
            guard confirm("Replace original SVG files?", "This writes to the original Finder locations. The workspace retains the imported bytes.", action: "Replace Originals") else { return }
        }

        let backup = preferences.backupOriginals
        let output = destination
        let replaceExisting = replace
        let assetsByID = Dictionary(uniqueKeysWithValues: assets.map { ($0.id, $0) })
        showExport = false
        exporting = true
        let task = Task.detached(priority: .userInitiated) { () throws -> AssetExport.Report in
            if let output {
                let scoped = output.startAccessingSecurityScopedResource()
                defer { if scoped { output.stopAccessingSecurityScopedResource() } }
                if mode == .folder { return try AssetExport.write(items, to: output, conflict: options.conflict) }
                if mode == .zip { return try AssetExport.zip(items, to: output, replace: replaceExisting) }
                try AssetExport.writeFile(items[0].data, to: output, replace: replaceExisting)
                var report = AssetExport.Report()
                report.exported = [items[0].id]
                report.files = [output]
                return report
            }
            var report = AssetExport.Report()
            for item in items {
                guard let asset = assetsByID[item.id], let path = asset.sourcePath else { continue }
                let original = URL(fileURLWithPath: path)
                let folder = original.deletingLastPathComponent()
                do {
                    if mode == .alongside {
                        let suffix = options.suffix.isEmpty ? "-optimized" : options.suffix
                        let copyOptions: AssetExport.Options = {
                            var value = options
                            value.suffix = suffix
                            value.preserveFolders = false
                            return value
                        }()
                        let plan = try AssetExport.plan([asset], options: copyOptions)
                        let result = try AssetExport.write(plan, to: folder, conflict: options.conflict == .replace ? .rename : options.conflict)
                        report.exported += result.exported
                        report.files += result.files
                        report.errors += result.errors
                        report.skipped += result.skipped
                    } else {
                        let attributes = try original.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                        guard attributes.isRegularFile == true, attributes.isSymbolicLink != true,
                              attributes.fileSize == asset.original.count else {
                            throw SVGError.message("The Finder file changed after import.")
                        }
                        let current = try Data(contentsOf: original)
                        guard current == asset.original else {
                            throw SVGError.message("The Finder file changed after import.")
                        }
                        if backup {
                            let backupURL = original.appendingPathExtension("backup")
                            try AssetExport.writeFile(current, to: backupURL, replace: false)
                        }
                        try AssetExport.writeFile(item.data, to: original, replace: true)
                        report.exported.append(item.id)
                        report.files.append(original)
                    }
                } catch { report.errors.append("\(asset.name) · \(error.localizedDescription)") }
            }
            return report
        }
        Task {
            defer { exporting = false }
            do {
                let result = try await task.value
                if workspace.id == snapshotID {
                    let exported = Set(result.exported)
                    // A concurrent edit must still be considered unexported.
                    for index in workspace.assets.indices where exported.contains(workspace.assets[index].id) {
                        let id = workspace.assets[index].id
                        let asset = workspace.assets[index]
                        if asset.modifiedAt == assetsByID[id]?.modifiedAt &&
                            (options.version != .original || asset.edited == nil) {
                            workspace.assets[index].lastExported = .now
                        }
                    }
                    if let output {
                        let directory = mode == .folder ? output : output.deletingLastPathComponent()
                        preferences.exportDirectory = directory.path
                        if workspace.isProject {
                            workspace.exportDirectory = directory.path
                            workspace.exportSuffix = options.suffix
                        }
                    }
                    scheduleSave()
                }
                lastExport = result.files.first
                status = "Exported \(result.exported.count) · \(result.skipped.count + assets.count - items.count) skipped · \(result.errors.count) failed"
                if !result.errors.isEmpty {
                    message = .init(title: "Some files could not be exported", detail: result.errors.prefix(12).joined(separator: "\n"))
                }
            } catch { report("Export failed", error) }
        }
    }
}

struct ExportSheet: View {
    let model: WorkspaceModel
    @Environment(\.dismiss) private var dismiss
    @State private var scope: ExportScope
    @State private var mode: ExportMode
    @State private var options = AssetExport.Options()

    init(model: WorkspaceModel) {
        self.model = model
        let scope = model.exportScope
        _scope = State(initialValue: scope)
        let count = model.assets(in: scope).count
        let preferred = ExportMode(rawValue: model.preferences.exportMode)
        _mode = State(initialValue: preferred == .save && count != 1 ? .folder
                      : preferred ?? (count == 1 ? .save : .folder))
        var defaults = AssetExport.Options()
        defaults.suffix = model.workspace.exportSuffix ?? model.preferences.suffix
        defaults.preserveFolders = model.preferences.preserveFolders
        defaults.keepSmallerOriginal = model.preferences.keepSmaller
        _options = State(initialValue: defaults)
    }

    private var assets: [SVGAsset] { model.assets(in: scope) }
    private var usableSourceLocations: Bool {
        assets.allSatisfy { asset in
            guard let path = asset.sourcePath else { return false }
            return FileManager.default.isReadableFile(atPath: path)
        }
    }

    private var effectiveOptions: AssetExport.Options {
        var output = options
        if mode == .alongside {
            output.suffix = options.suffix.isEmpty ? "-optimized" : options.suffix
            output.preserveFolders = false
        } else if mode == .replace {
            output.suffix = ""
            output.preserveFolders = false
        }
        return output
    }

    private var plan: [AssetExport.Item] { (try? AssetExport.plan(assets, options: effectiveOptions)) ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Export SVGs").font(.title2.bold())
            Form {
                Picker("Scope", selection: $scope) { ForEach(ExportScope.allCases) { Text($0.rawValue).tag($0) } }
                Picker("Version", selection: $options.version) { ForEach(SVGVersion.allCases) { Text($0.rawValue).tag($0) } }
                Picker("Destination", selection: $mode) {
                    ForEach(ExportMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode).disabled(
                            (mode == .save && assets.count != 1) ||
                            ((mode == .alongside || mode == .replace) && !usableSourceLocations))
                    }
                }
                if mode != .replace { TextField("Filename suffix", text: $options.suffix) }
                if mode == .folder || mode == .zip { Toggle("Preserve source folders", isOn: $options.preserveFolders) }
                if mode == .folder || mode == .alongside {
                    Picker("Existing files", selection: $options.conflict) {
                        ForEach(mode == .alongside ? [.rename, .skip] : AssetExport.Conflict.allCases) { Text($0.rawValue).tag($0) }
                    }
                }
                if options.version == .optimised { Toggle("Use the original if smaller", isOn: $options.keepSmallerOriginal) }
            }
            .formStyle(.grouped)
            if assets.contains(where: { !$0.inspection.references.isEmpty }) {
                Label("External references may need the original folder structure.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            List(plan.prefix(100), id: \.id) { item in
                LabeledContent(mode == .replace ? (assets.first { $0.id == item.id }?.sourcePath ?? item.relativePath) : item.relativePath,
                               value: ByteCountFormatter.string(fromByteCount: Int64(item.data.count), countStyle: .file))
                    .font(.callout)
            }
            .frame(minHeight: 90, maxHeight: 160)
            HStack {
                Text("\(plan.count) ready · \(assets.count - plan.count) unavailable").foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Export…") { model.export(assets, mode: mode, options: effectiveOptions) }.keyboardShortcut(.defaultAction)
                    .disabled(plan.isEmpty || (mode == .save && assets.count != 1) ||
                              ((mode == .alongside || mode == .replace) && !usableSourceLocations))
            }
        }
        .padding(22)
        .frame(width: 510)
        .onChange(of: scope) { if mode == .save && assets.count != 1 { mode = .folder } }
    }
}
