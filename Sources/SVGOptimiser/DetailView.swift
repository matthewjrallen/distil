import AppKit
import OptimiserCore
import SwiftUI

struct AssetDetail: View {
    let asset: SVGAsset
    let model: WorkspaceModel

    enum Mode: String, CaseIterable, Identifiable {
        case original = "Original", edited = "Edited", optimised = "Optimised", edit = "Edit Paths", canvas = "Canvas"
        case compare = "Compare", source = "Source", diff = "Diff"
        var id: Self { self }
    }

    @State private var mode: Mode
    @State private var scale = 1.0
    @State private var actualSize = false
    @State private var sourceVersion = SVGVersion.optimised
    @State private var draft = ""
    @State private var diff: [LineDifference.Row] = []
    @State private var optimisedDimensions = "—"
    @State private var originalDimensions = "—"
    @State private var showNavigation = false
    @State private var leftVersion = SVGVersion.original
    @State private var customBackground = Color(white: 0.44)
    @State private var useCustomBackground = false

    init(asset: SVGAsset, model: WorkspaceModel, initialMode: Mode = .compare) {
        self.asset = asset
        self.model = model
        _mode = State(initialValue: initialMode)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            titleBar
            Divider()
            if mode == .source { sourcePanel }
            else if mode == .diff { differencePanel }
            else if mode == .edit { PathEditor(asset: asset, model: model).id(asset.id) }
            else if mode == .canvas { CanvasEditor(model: model, assets: [asset]).id(asset.id) }
            else { previewPanel }
        }
        .onChange(of: asset.id, initial: true) { resetDraft() }
        .onChange(of: asset.working) { resetDraft() }
        .onChange(of: mode, initial: true) { model.showingDetailEditor = mode == .edit || mode == .canvas }
        .onDisappear { model.showingDetailEditor = false }
        .task(id: asset.id) {
            let data = asset.original
            let dimensions = await Task.detached { (try? SVGDocument.inspect(data).dimensions) ?? "—" }.value
            if !Task.isCancelled { originalDimensions = dimensions }
        }
        .task(id: asset.optimised?.data) {
            let data = asset.optimised?.data
            let dimensions = await Task.detached { data.flatMap { try? SVGDocument.inspect($0).dimensions } ?? "—" }.value
            if !Task.isCancelled { optimisedDimensions = dimensions }
        }
        .task(id: mode == .diff ? DiffInput(left: asset.data(for: leftVersion), right: asset.data(for: .optimised)) : nil) {
            guard mode == .diff else { return }
            let left = asset.data(for: leftVersion)
            let right = asset.data(for: .optimised)
            let rows = await Task.detached { LineDifference.compare(left, right) }.value
            if !Task.isCancelled { diff = rows }
        }
    }

    private var titleBar: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Button { model.setLayout(.grid) } label: { Image(systemName: "chevron.left") }
                    .help("Back to grid")
                VStack(alignment: .leading, spacing: 3) {
                    Text(asset.name).font(.headline).lineLimit(1).truncationMode(.middle)
                    Text(asset.inspection.dimensions).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button { showNavigation.toggle() } label: { Image(systemName: "list.bullet") }
                    .help("Browse workspace files")
                    .popover(isPresented: $showNavigation, arrowEdge: .bottom) {
                        List(model.visible) { file in
                            Button {
                                model.focus(file.id)
                                showNavigation = false
                            } label: {
                                HStack {
                                    Text(file.name).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    if file.id == asset.id { Image(systemName: "checkmark") }
                                }
                            }.buttonStyle(.plain)
                        }.frame(width: 263, height: 245)
                    }
                ControlGroup {
                    Button { model.step(-1) } label: { Image(systemName: "chevron.up") }.help("Previous SVG")
                    Button { model.step(1) } label: { Image(systemName: "chevron.down") }.help("Next SVG")
                }
            }
            Picker("Preview mode", selection: $mode) {
                ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if let error = asset.error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.caption)
                    .textSelection(.enabled)
            } else if !asset.inspection.references.isEmpty || asset.inspection.hasActiveContent {
                Menu {
                    if asset.inspection.hasActiveContent { Text("Scripts and interactive behaviour are restricted in previews.") }
                    ForEach(asset.inspection.references, id: \.self) { Text($0) }
                } label: {
                    Label(asset.inspection.references.isEmpty ? "Interactive SVG" : "External references", systemImage: "exclamationmark.triangle")
                }
                .font(.caption)
                .foregroundStyle(.orange)
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 15)
    }

    private var previewPanel: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                if mode == .compare {
                    Picker("Compare with", selection: $leftVersion) {
                        Text("Original").tag(SVGVersion.original)
                        Text("Edited").tag(SVGVersion.edited)
                    }
                    .fixedSize()
                }
                Spacer()
                Button("Fit") { actualSize = false; scale = 1 }.help("Fit image to the preview area")
                Button("Actual Size") { actualSize = true; scale = 1 }
                Slider(value: $scale, in: 0.25...3).frame(width: 80).accessibilityLabel("Preview zoom")
                Text(scale.formatted(.percent.precision(.fractionLength(0))))
                    .font(.caption.monospacedDigit()).frame(width: 40)
                Menu {
                    ForEach(["Checkerboard", "White", "Black"], id: \.self) { value in
                        Button(value) { model.preferences.background = value; useCustomBackground = false }
                    }
                    Button("Custom Colour") { useCustomBackground = true }
                } label: { Image(systemName: "circle.lefthalf.filled") }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Preview background")
                if useCustomBackground { ColorPicker("Custom preview colour", selection: $customBackground).labelsHidden() }
            }.padding(12)
            GeometryReader { geometry in
                ScrollView([.horizontal, .vertical]) {
                    let columns: CGFloat = mode == .compare ? 2 : 1
                    let width = max(140, (geometry.size.width - 24 - (columns - 1) * 12) / columns)
                    let height = max(140, geometry.size.height - 70)
                    HStack(alignment: .top, spacing: 12) {
                        if mode == .compare {
                            pane(leftVersion, width: width, height: height)
                            pane(.optimised, width: width, height: height)
                        } else {
                            pane(mode == .original ? .original : mode == .edited ? .edited : .optimised, width: width, height: height)
                        }
                    }.padding(.horizontal, 12)
                }
            }
        }
    }

    private func pane(_ version: SVGVersion, width: CGFloat, height: CGFloat) -> some View {
        let data = asset.data(for: version)
        let dimensions = switch version {
        case .original: originalDimensions
        case .edited: asset.inspection.dimensions
        case .optimised: data == nil ? "—" : optimisedDimensions
        }
        let values = dimensions.components(separatedBy: " × ").compactMap(Double.init)
        let targetWidth = actualSize && values.count == 2 ? CGFloat(min(max(values[0], 1), 4096)) : width
        let targetHeight = actualSize && values.count == 2 ? CGFloat(min(max(values[1], 1), 4096)) : height
        return VStack(alignment: .leading, spacing: 8) {
            Text(version.rawValue).font(.callout.weight(.medium))
            SVGPreview(data: data, assetName: asset.name, background: model.preferences.background, transparent: useCustomBackground)
                .background(useCustomBackground ? customBackground : .clear)
                .frame(width: targetWidth * scale, height: targetHeight * scale)
                .clipShape(.rect(cornerRadius: 10))
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.08)) }
            Text("\(dimensions)  ·  \(data.map { Format.bytes($0.count) } ?? "—")")
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
    }

    private var sourcePanel: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Source version", selection: $sourceVersion) {
                    ForEach(SVGVersion.allCases) { Text($0.rawValue).tag($0) }
                }.fixedSize()
                Spacer()
                Button("Copy") { model.copy(sourceVersion, asset: asset) }
                    .disabled(asset.data(for: sourceVersion) == nil)
                if sourceVersion == .edited {
                    Button("Apply Source Edit") { model.setSource(Data(draft.utf8), id: asset.id) }
                        .disabled(draft == ((try? SVGDocument.text(asset.working)) ?? ""))
                }
            }.padding(12)
            Divider()
            SourceEditor(text: sourceBinding, editable: sourceVersion == .edited)
                .accessibilityLabel("\(sourceVersion.rawValue) SVG source")
        }
    }

    private var differencePanel: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Compare with", selection: $leftVersion) {
                    Text("Original").tag(SVGVersion.original)
                    Text("Edited").tag(SVGVersion.edited)
                }.fixedSize()
                Spacer()
                Text("Optimised SVG").foregroundStyle(.secondary)
            }.padding(12)
            Divider()
            if asset.data(for: .optimised) == nil {
                ContentUnavailableView("Optimisation pending", systemImage: "text.line.last.and.arrowtriangle.forward")
            } else {
                ScrollView([.vertical, .horizontal]) {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(diff.enumerated()), id: \.offset) { _, row in
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Text(row.sign).frame(width: 14)
                                Text(row.text).textSelection(.enabled)
                            }
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(row.sign == "+" ? Color.green : row.sign == "−" ? Color.red : Color.primary)
                        }
                    }.padding(12)
                }
            }
        }
    }

    private var sourceBinding: Binding<String> {
        if sourceVersion == .edited { return $draft }
        // Keep the previous result visible while a fresh optimisation is in flight.
        let data = sourceVersion == .original ? asset.original : asset.optimised?.data
        return .constant(data.flatMap { try? SVGDocument.text($0) } ?? "")
    }

    private func resetDraft() { draft = (try? SVGDocument.text(asset.working)) ?? "" }
}

private struct DiffInput: Equatable {
    let left: Data?
    let right: Data?
}

private enum LineDifference {
    struct Row: Sendable { let sign: String; let text: String }

    static func compare(_ left: Data?, _ right: Data?) -> [Row] {
        guard let left, let right else { return [] }
        let before = ((try? SVGDocument.text(left)) ?? "").components(separatedBy: .newlines)
        let after = ((try? SVGDocument.text(right)) ?? "").components(separatedBy: .newlines)
        guard before.count + after.count <= 5_000 else {
            return [.init(sign: "", text: "This document has more than 5,000 lines. Compare the two versions in Source.")]
        }
        let difference = after.difference(from: before)
        var removed = Set<Int>()
        var inserted = Set<Int>()
        for change in difference {
            switch change {
            case .remove(let index, _, _): removed.insert(index)
            case .insert(let index, _, _): inserted.insert(index)
            }
        }
        var i = 0
        var j = 0
        var result: [Row] = []
        while i < before.count || j < after.count {
            if removed.contains(i) {
                result.append(.init(sign: "−", text: before[i])); i += 1
            } else if inserted.contains(j) {
                result.append(.init(sign: "+", text: after[j])); j += 1
            } else if i < before.count && j < after.count {
                result.append(.init(sign: " ", text: before[i])); i += 1; j += 1
            } else { break }
        }
        return result
    }
}
