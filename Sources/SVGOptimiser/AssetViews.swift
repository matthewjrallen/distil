import AppKit
import OptimiserCore
import SwiftUI

struct AssetCard: View {
    let asset: SVGAsset
    let model: WorkspaceModel
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    var body: some View {
        let selected = model.selection.contains(asset.id)
        let running = model.processing.contains(asset.id)
        let version = model.previewOverrides[asset.id] ?? model.previewVersion
        let data = asset.data(for: version) ?? asset.working
        VStack(alignment: .leading, spacing: 0) {
            SVGPreview(data: data, assetName: asset.name, thumbnail: true, background: model.preferences.background)
                .frame(height: model.preferences.thumbnailSize * 0.56)
                .overlay(alignment: .topTrailing) {
                    if running { ProgressView().controlSize(.small).padding(8) }
                    else if asset.error != nil || model.hasWarning(asset) {
                        Image(systemName: asset.error == nil ? "exclamationmark.triangle.fill" : "exclamationmark.circle.fill")
                            .font(.system(size: 12)).foregroundStyle(.orange)
                            .padding(6).background(.thickMaterial, in: .circle).padding(6)
                            .help(asset.error ?? "Review active content, references or output size")
                    }
                }
            Divider().opacity(0.7)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(asset.name).lineLimit(1).truncationMode(.middle).font(.callout.weight(.semibold))
                    Spacer(minLength: 3)
                    if !asset.overrides.isEmpty {
                        Image(systemName: "slider.horizontal.3").foregroundStyle(.secondary).help("File-specific optimisation")
                    }
                }
                HStack(spacing: 6) {
                    Text(Format.bytes(data.count)).foregroundStyle(.secondary)
                    Spacer(minLength: 3)
                    if let ratio = asset.reduction {
                        Text(Format.percent(ratio))
                            .fontWeight(.semibold)
                            .foregroundStyle(ratio < 0 ? Color.orange : Color.accentColor)
                    } else {
                        Text(asset.error == nil ? "Pending" : "Failed").foregroundStyle(.secondary)
                    }
                }.font(.caption.monospacedDigit())
            }.padding(.horizontal, 11).padding(.vertical, 9)
        }
        .background(selected ? Color.accentColor.opacity(0.10) : Color(nsColor: .controlBackgroundColor))
        .clipShape(.rect(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(hovering ? 0.24 : 0.12), lineWidth: selected ? 2 : 1)
        }
        .shadow(color: .black.opacity(scheme == .dark ? 0.12 : 0.045), radius: 3, y: 1)
        .onHover { hovering = $0 }
        .contentShape(.rect(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }
}

struct AssetTable: View {
    struct Row: Identifiable {
        let asset: SVGAsset
        let status: String
        let preset: String
        var id: UUID { asset.id }
        var name: String { asset.name }
        var dimensions: String { asset.inspection.dimensions }
        var original: Int { asset.original.count }
        var optimised: Int { asset.data(for: .optimised)?.count ?? -1 }
        var saved: Int { asset.savings ?? Int.min }
        var percent: Double { asset.reduction ?? -Double.infinity }
        var imported: Date { asset.importedAt }
        var modified: Date { asset.modifiedAt }
    }

    @Bindable var model: WorkspaceModel
    @State private var sort = [KeyPathComparator(\Row.name, comparator: .localizedStandard)]
    @SceneStorage("AssetColumns") private var columns = TableColumnCustomization<Row>()

    private var rows: [Row] {
        model.visible.map { asset in
            Row(asset: asset,
                status: model.processing.contains(asset.id) ? "Processing" : asset.error != nil ? "Failed" :
                    model.hasWarning(asset) ? "Review" : asset.needsOptimisation ? "Pending" : "Ready",
                preset: asset.overrides.presetName ?? model.workspace.presetName)
        }.sorted(using: sort)
    }

    @TableColumnBuilder<Row, KeyPathComparator<Row>>
    private var optionalColumns: some TableColumnContent<Row, KeyPathComparator<Row>> {
        TableColumn("Bytes Saved", value: \Row.saved) { row in
            Text(row.saved == Int.min ? "—" : Format.bytes(row.saved)).monospacedDigit()
        }.customizationID("saved").defaultVisibility(.hidden)
        TableColumn("Preset", value: \Row.preset).customizationID("preset").defaultVisibility(.hidden)
        TableColumn("Imported", value: \Row.imported) { row in
            Text(row.imported, format: .dateTime.day().month().year())
        }.customizationID("imported").defaultVisibility(.hidden)
        TableColumn("Modified", value: \Row.modified) { row in
            Text(row.modified, format: .dateTime.day().month().year())
        }.customizationID("modified").defaultVisibility(.hidden)
    }

    var body: some View {
        Table(of: Row.self, selection: $model.selection, sortOrder: $sort, columnCustomization: $columns) {
            TableColumn("Filename", value: \.name).width(min: 100, ideal: 180)
            TableColumn("Preview") { row in
                SVGPreview(data: row.asset.data(for: model.previewOverrides[row.id] ?? model.previewVersion) ?? row.asset.working,
                           assetName: row.name, thumbnail: true, background: model.preferences.background)
                    .frame(width: 36, height: 25).clipShape(.rect(cornerRadius: 3))
            }.width(44).customizationID("thumbnail")
            TableColumn("Dimensions", value: \.dimensions).width(min: 70, ideal: 88).customizationID("size")
            TableColumn("Original", value: \.original) { Text(Format.bytes($0.original)).monospacedDigit() }
                .width(min: 60, ideal: 73).customizationID("original")
            TableColumn("Optimised", value: \.optimised) { Text($0.optimised < 0 ? "—" : Format.bytes($0.optimised)).monospacedDigit() }
                .width(min: 60, ideal: 73).customizationID("optimised")
            TableColumn("Saved %", value: \.percent) { Text($0.saved == Int.min ? "—" : Format.percent($0.percent)).monospacedDigit() }
                .width(min: 65, ideal: 70).customizationID("percent")
            TableColumn("Status", value: \.status).width(min: 65, ideal: 76).customizationID("status")
            optionalColumns
        } rows: {
            ForEach(rows) { row in
                TableRow(row)
            }
        }
        .contextMenu(forSelectionType: UUID.self) { ids in
            if let asset = rows.first(where: { ids.contains($0.id) })?.asset { AssetActions(asset: asset, model: model) }
        } primaryAction: { ids in
            if let id = rows.first(where: { ids.contains($0.id) })?.id { model.focus(id); model.setLayout(.detail) }
        }
        .onKeyPress(.delete) { model.removeSelection(); return .handled }
        .onKeyPress(.space) { model.maximisePreview = true; return .handled }
    }
}

struct AssetActions: View {
    let asset: SVGAsset
    let model: WorkspaceModel

    private var affected: [SVGAsset] { model.selection.contains(asset.id) ? model.selected : [asset] }

    var body: some View {
        Button("Open Detail") { model.focus(asset.id); model.setLayout(.detail) }
        Button("Re-optimise") { model.optimise(affected) }
        Menu("Copy SVG") {
            ForEach(SVGVersion.allCases) { version in
                Button(version.rawValue) { model.copy(version, asset: asset) }.disabled(asset.data(for: version) == nil)
            }
            Button("Optimised Data URI") { model.copy(.optimised, uri: true, asset: asset) }
                .disabled(asset.data(for: .optimised) == nil)
        }
        Button("Export…") { selectIfNeeded(); model.requestExport(.selection) }
        Divider()
        Button("Edit Properties…") { selectIfNeeded(); model.showingProperties = true }
        Button("Edit Canvas and Artwork…") { selectIfNeeded(); model.showingCanvas = true }
        Button("Reset to Original") { model.requestReset(.allEdits, for: affected) }
            .disabled(!model.canReset(.allEdits, in: affected))
        Menu("Reset Edits") { SVGResetActions(model: model, assets: affected) }
        Button("Rename…") { selectIfNeeded(); model.showingRename = true }
        Button("Save as New Project…") { model.startProject(from: affected, inherit: true) }
        if model.workspace.isProject || !model.projects.isEmpty {
            Menu("Copy to Workspace") {
                if model.workspace.isProject { Button("Quick Workspace") { model.transfer(affected, to: nil, moving: false) } }
                ForEach(model.projects.filter { $0.id != model.workspace.id }) { project in
                    Button(project.name) { model.transfer(affected, to: project.id, moving: false) }
                }
            }
            Menu("Move to Workspace") {
                if model.workspace.isProject { Button("Quick Workspace") { model.transfer(affected, to: nil, moving: true) } }
                ForEach(model.projects.filter { $0.id != model.workspace.id }) { project in
                    Button(project.name) { model.transfer(affected, to: project.id, moving: true) }
                }
            }
        }
        if let path = asset.sourcePath {
            Button("Reveal Original in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
        }
        Divider()
        Button("Remove from Workspace", role: .destructive) { selectIfNeeded(); model.removeSelection() }
    }

    private func selectIfNeeded() {
        if !model.selection.contains(asset.id) { model.focus(asset.id) }
    }
}

struct SVGResetActions: View {
    let model: WorkspaceModel
    let assets: [SVGAsset]

    var body: some View {
        ForEach(WorkspaceModel.Reset.allCases, id: \.self) { reset in
            Button(reset.rawValue) { model.requestReset(reset, for: assets) }
                .disabled(!model.canReset(reset, in: assets))
        }
    }
}
