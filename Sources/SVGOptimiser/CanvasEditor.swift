import OptimiserCore
import SwiftUI

struct CanvasEditor: View {
    typealias Request = SVGCanvas.Request
    private enum Special: String, Equatable {
        case reset = "Reset to starting canvas", imported = "Restore imported canvas"
        case responsive = "Remove fixed dimensions", centred = "Centre artwork within the current canvas"
    }
    private struct AssetInput: Equatable {
        let id: UUID
        let working: Data
        let state: SVGCanvas.State?
    }
    private struct Input: Equatable {
        let workspaceID: UUID
        let assets: [AssetInput]
        let draft: CanvasFormValues
        let special: Special?
        let focused: UUID?
        let responsive: Set<UUID>
    }

    let model: WorkspaceModel
    let assets: [SVGAsset]
    var onApplied: (() -> Void)?
    @State private var draft: CanvasFormValues
    @State private var special: Special?
    @State private var session = CanvasEditSession()
    @State private var ready: Input?
    @State private var review: [CanvasReview] = []
    @State private var focused: UUID?
    @State private var issue: String?
    @State private var locked = false
    @State private var confirmation = false
    @State private var screenGuides = true
    @State private var artworkGuides = true
    @State private var centres = false
    @State private var compare = true
    @State private var zoom = 1.0
    @State private var pan = CGSize.zero
    @State private var naming = false
    @State private var presetID: UUID?
    @State private var presetName = ""

    init(model: WorkspaceModel, assets: [SVGAsset], onApplied: (() -> Void)? = nil) {
        self.model = model
        self.assets = assets
        self.onApplied = onApplied
        let saved = assets.first?.canvasEdit?.request
        let common = assets.allSatisfy { $0.canvasEdit?.request == saved } ? saved : nil
        _draft = State(initialValue: CanvasFormValues(common ?? model.workspace.canvasDefaults ?? .init()))
    }

    private var target: UUID? { focused ?? assets.first?.id }
    private var active: CanvasReview? { review.first { $0.id == target } }
    private var input: Input {
        Input(workspaceID: model.workspace.id, assets: assets.map { .init(id: $0.id, working: $0.working, state: $0.canvasEdit) },
              draft: draft, special: special, focused: target,
              responsive: Set(assets.filter { $0.configuration(in: model.workspace).plugins["removeDimensions"] != nil }.map(\.id)))
    }
    private var exact: Bool { draft.request.mode == .custom || draft.request.mode == .crop || draft.request.sizing == .common }
    private var preparing: Bool { ready != input }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            HStack(spacing: 0) {
                previewPane
                Divider()
                inspector.frame(width: 265)
            }
            Divider()
            footer
        }
        .task(id: input) { await prepare(input) }
        .onChange(of: draft) { special = nil }
        .onDisappear { session.close() }
        .confirmationDialog("Apply the proposed canvas?", isPresented: $confirmation) {
            Button("Apply Canvas", role: .destructive) { apply() }
        } message: {
            Text("The new viewport can clip artwork or change viewport-relative geometry. The SVG elements and imported original are preserved.")
        }
        .alert(presetID == nil ? "Save Canvas Preset" : "Rename Canvas Preset", isPresented: $naming) {
            TextField("Name", text: $presetName)
            Button("Cancel", role: .cancel) {}
            Button("Save") { savePreset() }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 9) {
            if assets.count > 1 {
                Picker("Preview file", selection: Binding(get: { target }, set: { focused = $0; pan = .zero })) {
                    ForEach(assets) { Text($0.name).tag(Optional($0.id)) }
                }.labelsHidden().frame(maxWidth: 180)
                Text("\(assets.count) SVGs").foregroundStyle(.secondary)
            }
            Spacer(minLength: 3)
            Menu {
                Toggle("Before and After", isOn: $compare)
                Toggle("Canvas Guides", isOn: $screenGuides)
                Toggle("Artwork Bounds", isOn: $artworkGuides)
                Toggle("Centre Guides", isOn: $centres)
            } label: {
                Label("Guides", systemImage: "viewfinder")
            }.fixedSize()
            Button("Fit") { zoom = 1; pan = .zero }
            Slider(value: $zoom, in: 0.25...4).frame(width: 65).accessibilityLabel("Canvas preview zoom")
            Text(zoom.formatted(.percent.precision(.fractionLength(0))))
                .monospacedDigit().frame(width: 34)
        }.font(.caption).padding(8)
    }

    private var previewPane: some View {
        VStack(spacing: 0) {
            if let active {
                CanvasComparison(review: active, compare: compare, guides: screenGuides, showsArtwork: artworkGuides,
                                 centres: centres, zoom: zoom, pan: $pan,
                                 resize: special == nil && !preparing && exact && (draft.request.mode == .custom || draft.request.mode == .crop)
                                    ? { edge, offset in resize(edge, by: offset, in: active) } : nil)
                if assets.count > 1 {
                    Divider()
                    bulkReview
                }
            } else if let issue {
                ContentUnavailableView(issue, systemImage: "viewfinder")
            } else {
                ProgressView("Preparing canvas…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var bulkReview: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 5) {
                ForEach(review) { row in
                    Button {
                        focused = row.id
                        pan = .zero
                    } label: {
                        HStack(spacing: 8) {
                            Text(row.asset.name).lineLimit(1)
                            Spacer(minLength: 4)
                            if row.requiresConfirmation {
                                Image(systemName: "exclamationmark.triangle")
                                    .foregroundStyle(.orange).help(row.warnings.joined(separator: "\n"))
                            }
                            Text(row.error ?? row.proposed?.box.map(CanvasComparison.dimensions) ?? "Original dimensions")
                                .foregroundStyle(row.error == nil ? Color.secondary : Color.orange)
                                .lineLimit(1).help(row.error ?? "")
                        }.contentShape(.rect)
                    }.buttonStyle(.plain).accessibilityValue(row.id == target ? "Selected" : "")
                }
            }.font(.caption).padding(8)
        }.frame(minHeight: 52, idealHeight: 86, maxHeight: 106)
    }

    private var inspector: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                presetActions
                quickActions
                Divider()
                canvasSize
                Divider()
                alignment
                Divider()
                paddingControls
                Divider()
                dimensions
                messages
            }.padding(12)
        }.background(.background)
    }

    private var presetActions: some View {
        Menu("Canvas Presets") {
            ForEach(SVGCanvas.Preset.builtIn) { preset in
                Button(preset.name) { draft = CanvasFormValues(preset.request); special = nil }
            }
            if !model.preferences.canvasPresets.isEmpty { Divider() }
            ForEach(model.preferences.canvasPresets) { preset in
                Menu(preset.name) {
                    Button("Apply") { draft = CanvasFormValues(preset.request); special = nil }
                    Button("Rename…") {
                        presetID = preset.id; presetName = preset.name; naming = true
                    }
                    Button("Delete Preset", role: .destructive) {
                        model.preferences.canvasPresets.removeAll { $0.id == preset.id }
                    }
                }
            }
            Divider()
            Button("Save Current Settings…") { presetID = nil; presetName = ""; naming = true }
                .disabled((try? draft.validated()) == nil)
            if model.workspace.isProject {
                Button("Set as Project Default") {
                    if let value = try? draft.validated() {
                        model.change("Set Canvas Defaults") { $0.canvasDefaults = value }
                    }
                }.disabled((try? draft.validated()) == nil)
                if let saved = model.workspace.canvasDefaults {
                    Button("Use Project Default") { draft = CanvasFormValues(saved); special = nil }
                    Button("Clear Project Default") { model.change("Clear Canvas Defaults") { $0.canvasDefaults = nil } }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var quickActions: some View {
        Menu("Quick Actions") {
            Button("Make Square") { use(.extend, aspect: .square, reference: .canvas) }
            Button("Centre Artwork") { special = .centred }
            Button("Fit to Artwork") { use(.fit, aspect: .natural, reference: .artwork) }
            Button("Remove Fixed Dimensions") { special = .responsive }
            Divider()
            Button("Reset Canvas") { special = .reset }.disabled(assets.allSatisfy { $0.canvasEdit == nil })
            Button("Restore Imported Canvas") { special = .imported }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var canvasSize: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Canvas Size").font(.headline)
            let snapshots = review.compactMap(\.current)
            LabeledContent("Canvas", value: uniform(snapshots.map { $0.attributes.box.map(CanvasComparison.dimensions) ?? "Unknown" }))
            LabeledContent("ViewBox", value: uniform(snapshots.map { $0.attributes.viewBox ?? "Missing" }))
            LabeledContent("Artwork", value: active?.artwork.box.map(CanvasComparison.dimensions) ?? "Unavailable")
            LabeledContent("Aspect Ratio", value: uniform(snapshots.map {
                $0.attributes.box.map { $0.ratio.formatted(.number.precision(.fractionLength(0...3))) + ":1" } ?? "Unknown"
            }))
            LabeledContent("Starting Canvas", value: active?.baseline?.box.map(CanvasComparison.dimensions) ?? "Unknown")
            Picker("Resizing", selection: $draft.request.mode) {
                ForEach(SVGCanvas.Mode.allCases) { Text($0.rawValue).tag($0) }
            }.onChange(of: draft.request.mode) { seedDimensions() }
            Picker("Aspect Ratio", selection: $draft.request.aspect) {
                ForEach(SVGCanvas.Aspect.allCases) { Text($0.rawValue).tag($0) }
            }
            if draft.request.aspect == .custom { field("Custom ratio", .ratio) }
            if assets.count > 1 || draft.request.sizing == .common {
                Picker("Bulk Sizing", selection: $draft.request.sizing) {
                    ForEach(SVGCanvas.Sizing.allCases) { Text($0.rawValue).tag($0) }
                }.onChange(of: draft.request.sizing) { seedDimensions() }
            }
            if exact {
                HStack {
                    field("Width", .width).onChange(of: draft[.width]) { adjustLocked(.width) }
                    field("Height", .height).onChange(of: draft[.height]) { adjustLocked(.height) }
                    Button { toggleLock() } label: { Image(systemName: locked ? "lock.fill" : "lock.open") }
                        .buttonStyle(.borderless).accessibilityLabel(locked ? "Unlock aspect ratio" : "Lock aspect ratio")
                }
                HStack {
                    field("ViewBox X", .x, placeholder: "Auto")
                    field("ViewBox Y", .y, placeholder: "Auto")
                }
            }
        }.font(.caption)
    }

    private var alignment: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Alignment").font(.headline)
            Picker("Align To", selection: $draft.request.reference) {
                ForEach(SVGCanvas.Reference.allCases) { Text($0.rawValue).tag($0) }
            }.disabled(draft.request.mode == .fit)
            HStack(alignment: .center, spacing: 8) {
                Grid(horizontalSpacing: 3, verticalSpacing: 3) {
                    ForEach(0..<3) { row in
                        GridRow {
                            ForEach(Array(SVGCanvas.Alignment.allCases.dropFirst(row * 3).prefix(3))) { point in
                                Button {
                                    draft.request.alignment = point
                                    draft[.x] = ""; draft[.y] = ""
                                } label: {
                                    Image(systemName: draft.request.alignment == point ? "circle.inset.filled" : "circle")
                                        .font(.system(size: 9)).frame(width: 19, height: 19)
                                        .background(.quaternary, in: .rect(cornerRadius: 4))
                                }
                                .buttonStyle(.plain).help(point.name).accessibilityLabel(point.name)
                                .accessibilityAddTraits(draft.request.alignment == point ? .isSelected : [])
                            }
                        }
                    }
                }
                VStack(spacing: 5) {
                    field("Horizontal offset", .offsetX)
                    field("Vertical offset", .offsetY)
                }
            }
        }.font(.caption)
    }

    private var paddingControls: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Padding").font(.headline)
            Picker("Units", selection: $draft.request.units) {
                ForEach(SVGCanvas.Units.allCases) { Text($0.rawValue).tag($0) }
            }
            HStack {
                Picker("Sides", selection: $draft.paddingMode) {
                    ForEach(CanvasFormValues.PaddingMode.allCases) { Text($0.rawValue).tag($0) }
                }
                Button { draft.linkPadding() } label: {
                    Image(systemName: draft.paddingMode == .uniform ? "link" : "link.badge.plus")
                }.buttonStyle(.borderless).accessibilityLabel(draft.paddingMode == .uniform ? "Unlink padding" : "Link all padding")
            }
            switch draft.paddingMode {
            case .uniform: field("All sides", .top)
            case .axes: HStack { field("Horizontal", .left); field("Vertical", .top) }
            case .sides:
                HStack { field("Top", .top); field("Right", .right) }
                HStack { field("Bottom", .bottom); field("Left", .left) }
            }
            if draft.request.units == .percent {
                let reference = draft.request.mode == .fit || draft.request.reference == .artwork ? "artwork bounds" : "starting canvas"
                Text("Left and right use the width of the \(reference). Top and bottom use its height.")
                    .foregroundStyle(.secondary)
            }
        }.font(.caption)
    }

    private var dimensions: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("SVG Width and Height Attributes").font(.headline)
            let attributes = review.compactMap { $0.current?.attributes }
            LabeledContent("Width", value: uniform(attributes.map { $0.width ?? "Omitted" }))
            LabeledContent("Height", value: uniform(attributes.map { $0.height ?? "Omitted" }))
            Picker("Output", selection: $draft.request.dimensionMode) {
                ForEach(SVGCanvas.DimensionMode.allCases) { Text($0.rawValue).tag($0) }
            }
            if draft.request.dimensionMode == .custom {
                TextField("Width attribute", text: $draft.request.attributeWidth)
                TextField("Height attribute", text: $draft.request.attributeHeight)
            }
            if let attr = active?.proposed {
                LabeledContent("Proposed", value: "\(attr.width ?? "Omitted") × \(attr.height ?? "Omitted")")
            }
        }.font(.caption).textFieldStyle(.roundedBorder)
    }

    private var messages: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let error = issue ?? active?.error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            if let active, let attributes = active.proposed {
                ForEach(Array(active.warnings.enumerated()), id: \.offset) { _, text in
                    Label(text, systemImage: "info.circle").foregroundStyle(.secondary)
                }
                if active.change?.state != nil, let conflict = model.canvasOptimisationConflict(for: active.asset, attributes: attributes) {
                    Label(conflict, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
            }
        }.font(.caption).fixedSize(horizontal: false, vertical: true)
    }

    private var footer: some View {
        let failures = review.filter { $0.error != nil }.count
        let changes = review.compactMap(\.change)
        return HStack(spacing: 9) {
            if preparing { ProgressView().controlSize(.mini) }
            if failures > 0 {
                Text("\(failures) \(failures == 1 ? "file needs" : "files need") a different canvas")
                    .foregroundStyle(.orange).lineLimit(1)
            } else if let special {
                Text(special.rawValue).foregroundStyle(.secondary)
            }
            Spacer()
            if onApplied != nil { Button("Cancel") { onApplied?() }.keyboardShortcut(.cancelAction) }
            Button(assets.count > 1 ? "Apply to \(changes.count) Files" : "Apply Canvas") {
                if review.contains(where: \.requiresConfirmation) { confirmation = true }
                else { apply() }
            }.buttonStyle(.borderedProminent)
                .disabled(preparing || failures > 0 || changes.isEmpty || issue != nil)
        }.font(.caption).padding(8)
    }

    private func field(_ title: String, _ key: CanvasFormValues.Field, placeholder: String = "") -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).foregroundStyle(.secondary)
            TextField(placeholder.isEmpty ? title : placeholder, text: Binding(get: { draft[key] }, set: { draft[key] = $0 }))
                .labelsHidden().textFieldStyle(.roundedBorder).accessibilityLabel(title)
        }
    }

    private func prepare(_ snapshot: Input) async {
        do {
            try await Task.sleep(for: .milliseconds(150))
            let action: CanvasEditAction
            switch snapshot.special {
            case .reset: action = .reset
            case .imported: action = .restoreImported
            case .responsive: action = .makeResponsive
            case .centred: action = .centreArtwork
            case nil: action = .adjust(try snapshot.draft.validated())
            }
            let results = try await session.review(action: action, assets: assets, focused: snapshot.focused,
                                                   responsive: snapshot.responsive)
            guard !Task.isCancelled else { return }
            issue = nil
            review = results
            ready = snapshot
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled else { return }
            issue = error.localizedDescription
            ready = snapshot
        }
    }

    private func apply() {
        guard ready == input else { return }
        do {
            try model.applyCanvas(review.compactMap(\.change), workspaceID: input.workspaceID)
            if let onApplied { onApplied() }
            else if special != nil {
                let saved = model.workspace.assets.first { $0.id == target }?.canvasEdit?.request
                draft = CanvasFormValues(saved ?? model.workspace.canvasDefaults ?? .init())
                special = nil
            }
        } catch {
            issue = error.localizedDescription
        }
    }

    private func use(_ mode: SVGCanvas.Mode, aspect: SVGCanvas.Aspect, reference: SVGCanvas.Reference) {
        special = nil
        draft.request.mode = mode
        draft.request.aspect = aspect
        draft.request.reference = reference
        draft.request.sizing = .individual
    }

    private func uniform(_ values: [String]) -> String {
        guard let first = values.first else { return "—" }
        return values.allSatisfy { $0 == first } ? first : "Mixed"
    }

    private func savePreset() {
        let name = presetName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        if let id = presetID, let index = model.preferences.canvasPresets.firstIndex(where: { $0.id == id }) {
            model.preferences.canvasPresets[index].name = name
        } else if let request = try? draft.validated() {
            model.preferences.canvasPresets.append(.init(name: name, request: request))
        }
    }

    private func seedDimensions() {
        guard exact, let box = active?.proposed?.box ?? active?.current?.attributes.box else { return }
        if draft[.width].isEmpty { draft[.width] = SVGCanvas.number(box.width) }
        if draft[.height].isEmpty { draft[.height] = SVGCanvas.number(box.height) }
    }

    private func toggleLock() {
        if locked { locked = false; return }
        guard let w = draft.positive(.width), let h = draft.positive(.height) else { return }
        draft.request.aspect = .custom
        draft[.ratio] = SVGCanvas.number(w / h)
        locked = true
    }

    private func adjustLocked(_ field: CanvasFormValues.Field) {
        guard locked, let ratio = draft.positive(.ratio), let value = draft.positive(field) else { return }
        let other: CanvasFormValues.Field = field == .width ? .height : .width
        let next = field == .width ? value / ratio : value * ratio
        if let current = draft.positive(other), abs(current / next - 1) < 0.000001 { return }
        draft[other] = SVGCanvas.number(next)
    }

    private func resize(_ edge: CanvasComparison.Edge, by offset: Double, in review: CanvasReview) {
        guard let box = review.proposed?.box else { return }
        var changed = box
        switch edge {
        case .left: changed.x += offset; changed.width -= offset
        case .right: changed.width += offset
        case .top: changed.y += offset; changed.height -= offset
        case .bottom: changed.height += offset
        }
        guard changed.isValid else { return }
        if locked, let ratio = draft.positive(.ratio) {
            if edge == .left || edge == .right { changed.height = changed.width / ratio }
            else { changed.width = changed.height * ratio }
        }
        draft[.width] = SVGCanvas.number(changed.width)
        draft[.height] = SVGCanvas.number(changed.height)
        draft[.x] = SVGCanvas.number(changed.x + draft.request.offsetX)
        draft[.y] = SVGCanvas.number(changed.y + draft.request.offsetY)
    }
}
