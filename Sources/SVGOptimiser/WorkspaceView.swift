import AppKit
import OptimiserCore
import SwiftUI
import UniformTypeIdentifiers

enum Format {
    static func bytes(_ value: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .file)
    }

    static func percent(_ value: Double) -> String {
        value.formatted(.percent.precision(.fractionLength(0...1)))
    }
}

struct WorkspaceView: View {
    @Bindable var model: WorkspaceModel
    @State private var dropTarget = false
    @State private var sortProjectsByDate = false
    @State private var projectQuery = ""
    @FocusState private var searchFocus: Bool
    @FocusState private var assetFocus: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationSplitView(columnVisibility: Binding(
            get: { model.preferences.sidebar ? .all : .detailOnly },
            set: { model.preferences.sidebar = $0 != .detailOnly }
        )) {
            sidebar
                .navigationSplitViewColumnWidth(min: 168, ideal: 195, max: 270)
        } detail: {
            content
        }
        .navigationSplitViewStyle(.balanced)
        .navigationTitle("Distil")
        .inspector(isPresented: Binding(
            get: { model.preferences.inspector && !model.showingDetailEditor },
            set: { if !model.showingDetailEditor { model.preferences.inspector = $0 } }
        )) {
            OptimisationInspector(model: model).inspectorColumnWidth(min: 245, ideal: 277, max: 350)
        }
        .toolbar { toolbar }
        .frame(minWidth: 750, minHeight: 555)
        .preferredColorScheme(model.preferences.appearance == "Light" ? .light : model.preferences.appearance == "Dark" ? .dark : nil)
        .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty else { return false }
            model.importFiles(urls)
            return true
        } isTargeted: { targeted in
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) { dropTarget = targeted }
        }
        .sheet(item: $model.projectDraft) { ProjectSheet(model: model, draft: $0) }
        .sheet(isPresented: $model.showExport) { ExportSheet(model: model) }
        .sheet(isPresented: $model.showingRename) { RenameSheet(model: model, assets: model.selected) }
        .sheet(isPresented: $model.showingProperties) { PropertySheet(model: model, assets: model.selected) }
        .sheet(isPresented: $model.showingCanvas) {
            CanvasEditor(model: model, assets: model.selected) { model.showingCanvas = false }
                .frame(minWidth: 730, idealWidth: 850, minHeight: 530, idealHeight: 620)
        }
        .sheet(isPresented: $model.maximisePreview) {
            if let asset = model.focused {
                VStack(spacing: 10) {
                    HStack {
                        Text(asset.name).font(.headline)
                        Spacer()
                        Button("Done") { model.maximisePreview = false }.keyboardShortcut(.cancelAction)
                    }
                    SVGPreview(data: asset.data(for: model.previewVersion) ?? asset.working, assetName: asset.name,
                               background: model.preferences.background)
                        .clipShape(.rect(cornerRadius: 12))
                }.padding(18).frame(minWidth: 560, minHeight: 430)
            }
        }
        .alert(item: $model.message) { Alert(title: Text($0.title), message: Text($0.detail), dismissButton: .default(Text("OK"))) }
        .onChange(of: model.searchRequested) { searchFocus = true }
        .task { await model.initialise() }
    }

    private var sidebar: some View {
        let projects = model.projects.filter { projectQuery.isEmpty || $0.name.localizedCaseInsensitiveContains(projectQuery) }
        let ordered = sortProjectsByDate ? projects.sorted { $0.modifiedAt > $1.modifiedAt } : projects
        let recent = model.preferences.recent.prefix(4).compactMap { id in ordered.first { $0.id == id } }
        return VStack(spacing: 0) {
            List(selection: Binding<UUID?>(
                get: { model.workspace.isProject ? model.workspace.id : nil },
                set: { if let id = $0 { Task { await model.openProject(id) } } }
            )) {
                Section {
                    Button { Task { await model.openQuick() } } label: {
                        Label("Quick Workspace", systemImage: "bolt.circle")
                            .fontWeight(model.workspace.isProject ? .regular : .semibold)
                            .foregroundStyle(model.workspace.isProject ? .primary : Color.accentColor)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 4)
                    }.buttonStyle(.plain)
                } header: { Text("Workspace") }
                if !recent.isEmpty {
                    Section("Recent Projects") {
                        ForEach(recent) { project in
                            Button { Task { await model.openProject(project.id) } } label: {
                                Label(project.name, systemImage: "clock")
                            }.buttonStyle(.plain).contextMenu { projectActions(project.id) }
                        }
                    }
                }
                Section("Projects") {
                    if ordered.isEmpty && projectQuery.isEmpty {
                        Text("No saved projects").font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(ordered) { project in
                        Label(project.name, systemImage: project.icon)
                            .badge(project.count).tag(project.id)
                            .contextMenu { projectActions(project.id) }
                    }
                }
            }.listStyle(.sidebar)
            Divider()
            if model.projects.count > 5 {
                TextField("Find projects", text: $projectQuery)
                    .textFieldStyle(.roundedBorder)
                    .padding(.horizontal, 12).padding(.top, 8)
            }
            HStack {
                Button { model.startProject() } label: { Label("New Project", systemImage: "plus") }
                    .buttonStyle(.plain).font(.callout.weight(.medium))
                Spacer()
                Menu {
                    Button("Import Project…") { model.selectProjectPackages() }
                    Button("Export All Projects…") { model.exportAllProjects() }.disabled(model.projects.isEmpty)
                    Button("Reveal Project Storage") { NSWorkspace.shared.activateFileViewerSelecting([model.store.directory]) }
                    Toggle("Sort by Modification Date", isOn: $sortProjectsByDate)
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).fixedSize().help("Project actions")
            }.padding(12)
        }
    }

    @ViewBuilder private func projectActions(_ id: UUID) -> some View {
        Button("Open") { Task { await model.openProject(id) } }
        Button("Edit Project…") { model.editProject(id) }
        Button("Duplicate Project") { model.duplicateProject(id) }
        Button("Export Project…") { model.exportProject(id) }
        Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.store.url(for: id)]) }
        Divider()
        Button("Move Project to Trash", role: .destructive) { model.deleteProject(id) }
    }

    private var content: some View {
        VStack(spacing: 0) {
            if model.workspace.assets.isEmpty {
                EmptyWorkspace(model: model, dropping: dropTarget)
            } else {
                workspaceHeader
                Divider()
                if model.visible.isEmpty {
                    ContentUnavailableView.search(text: model.query)
                } else {
                    switch model.layout {
                    case .grid: assetGrid
                    case .list: AssetTable(model: model)
                    case .detail:
                        if let asset = model.focused { AssetDetail(asset: asset, model: model) }
                    }
                }
            }
            Divider()
            statistics
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay {
            if dropTarget && !model.workspace.assets.isEmpty {
                RoundedRectangle(cornerRadius: 14).strokeBorder(Color.accentColor, lineWidth: 2)
                    .padding(4).allowsHitTesting(false)
            }
        }
    }

    private var workspaceHeader: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(model.workspace.name).font(.system(size: 24, weight: .semibold, design: .default))
                    .lineLimit(1).truncationMode(.middle)
                Spacer()
                Text("\(model.visible.count) of \(model.workspace.assets.count) SVGs").font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search assets or tags", text: $model.query).textFieldStyle(.plain).focused($searchFocus)
                    if !model.query.isEmpty {
                        Button { model.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Clear search")
                    }
                }.padding(7).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 7)).frame(maxWidth: 240)
                Picker("Filter", selection: $model.filter) {
                    ForEach(WorkspaceModel.Filter.allCases) { Text($0.rawValue).tag($0) }
                }.labelsHidden().fixedSize()
                Spacer(minLength: 0)
                if model.layout == .grid {
                    Slider(value: Binding(get: { model.preferences.thumbnailSize }, set: { model.preferences.thumbnailSize = $0 }),
                           in: 140...300).frame(width: 78).accessibilityLabel("Thumbnail size")
                }
                Menu {
                    Button("Select All Files") { model.selection = Set(model.workspace.assets.map(\.id)) }
                    Button("Select Filtered Files") { model.selection = Set(model.visible.map(\.id)) }
                    Button("Select Warnings") { model.selection = Set(model.workspace.assets.filter(model.hasWarning).map(\.id)) }
                    Button("Select Failed Files") { model.selection = Set(model.workspace.assets.filter { $0.error != nil }.map(\.id)) }
                    Button("Select Overrides") { model.selection = Set(model.workspace.assets.filter { !$0.overrides.isEmpty }.map(\.id)) }
                    Button("Deselect All") { model.selection = [] }
                } label: { Image(systemName: "checkmark.circle") }
                    .menuStyle(.borderlessButton).fixedSize().help("Select assets").accessibilityLabel("Selection actions")
            }
        }.padding(.horizontal, 22).padding(.vertical, 14)
    }

    private var assetGrid: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: model.preferences.thumbnailSize), spacing: 14)], spacing: 14) {
                    ForEach(model.visible) { asset in
                        AssetCard(asset: asset, model: model)
                            .onTapGesture {
                                let event = NSApp.currentEvent
                                let double = event?.type == .leftMouseUp && (event?.clickCount ?? 0) == 2
                                model.choose(asset, double: double, modifiers: event?.modifierFlags ?? [])
                                if !double { assetFocus = true }
                            }
                            .contextMenu { AssetActions(asset: asset, model: model) }
                            .onDrag { fileProvider(asset) }
                            .accessibilityAddTraits(model.selection.contains(asset.id) ? .isSelected : [])
                            .accessibilityAction { model.choose(asset, modifiers: []); assetFocus = true }
                            .accessibilityAction(named: Text("Open Detail")) { model.choose(asset, double: true) }
                    }
                }.padding(20)
            }
            .onChange(of: model.revealAssetID, initial: true) { _, id in
                guard let id else { return }
                Task { @MainActor in
                    guard model.revealAssetID == id, model.selection.contains(id) else { return }
                    proxy.scrollTo(id)
                }
            }
        }
        .focusable().focused($assetFocus)
        .onKeyPress(keys: ["a", "c", "v"]) { press in
            guard press.modifiers.contains(.command) else { return .ignored }
            switch press.characters.lowercased() {
            case "a": model.selection = Set(model.visible.map(\.id))
            case "c": model.copy()
            case "v": model.paste()
            default: return .ignored
            }
            return .handled
        }
        .onKeyPress(.leftArrow) { model.step(-1); return .handled }
        .onKeyPress(.rightArrow) { model.step(1); return .handled }
        .onKeyPress(.delete) { model.removeSelection(); return .handled }
        .onKeyPress(.space) { model.maximisePreview = true; return .handled }
    }

    private func fileProvider(_ asset: SVGAsset) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.suggestedName = asset.name
        guard let data = asset.data(for: .optimised) else { return provider }
        let name = asset.name
        provider.registerFileRepresentation(forTypeIdentifier: UTType.svg.identifier, fileOptions: [], visibility: .all) { completion in
            do {
                let folder = FileManager.default.temporaryDirectory.appending(path: "svg-drag-" + UUID().uuidString)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let file = folder.appending(path: name)
                try data.write(to: file, options: .atomic)
                completion(file, false, nil)
                Task.detached {
                    try? await Task.sleep(for: .seconds(60))
                    try? FileManager.default.removeItem(at: folder)
                }
            } catch { completion(nil, false, error) }
            return nil
        }
        return provider
    }

    private var statistics: some View {
        let all = model.stats
        let stats = model.selection.isEmpty ? all : model.selectedStats
        return HStack(spacing: 10) {
            if model.importing || model.exporting {
                ProgressView().controlSize(.mini)
                Text(model.importing ? "Importing…" : "Exporting…")
            } else if !model.processing.isEmpty {
                ProgressView(value: Double(model.completed), total: Double(max(1, model.batchTotal))).frame(width: 68)
                Text("\(model.completed)/\(model.batchTotal)")
                Button { model.cancelProcessing() } label: { Image(systemName: "xmark.circle") }
                    .buttonStyle(.plain).help("Cancel optimisation")
            } else {
                Label("\(all.files) \(all.files == 1 ? "file" : "files")", systemImage: "doc.on.doc")
                if !model.selection.isEmpty { Text("\(model.selection.count) selected") }
            }
            Spacer(minLength: 2)
            if stats.optimisedFiles > 0 {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 7) {
                        Text(Format.bytes(stats.original))
                        Image(systemName: "arrow.right").font(.system(size: 8, weight: .medium))
                        Text(Format.bytes(stats.output))
                        Text("·")
                        Text(stats.savings >= 0 ? Format.bytes(stats.savings) + " saved" : Format.bytes(-stats.savings) + " larger")
                        Text(Format.percent(stats.ratio)).fontWeight(.semibold).foregroundStyle(stats.savings < 0 ? Color.orange : Color.accentColor)
                    }
                    Text(Format.percent(stats.ratio)).fontWeight(.semibold)
                }
                .accessibilityLabel("\(stats.optimisedFiles) optimised. \(Format.bytes(stats.original)) original, \(Format.bytes(stats.output)) output.")
            }
            if !model.status.isEmpty && model.processing.isEmpty {
                ViewThatFits(in: .horizontal) {
                    Text(model.status).lineLimit(1).fixedSize().help(model.status)
                    Image(systemName: "info.circle").help(model.status).accessibilityLabel(model.status)
                }
            }
            if model.workspace.isProject {
                Text(model.saveState.rawValue).foregroundStyle(model.saveState == .failed ? Color.orange : Color.secondary)
            }
            if let lastExport = model.lastExport {
                Button { NSWorkspace.shared.activateFileViewerSelecting([lastExport]) } label: { Image(systemName: "arrow.up.right.square") }
                    .buttonStyle(.plain).help("Reveal last export in Finder")
            }
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
        .padding(.horizontal, 15).padding(.vertical, 9)
        .background(.bar)
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button { model.addFiles() } label: { Label("Add Files", systemImage: "plus") }.help("Import SVG files or folders")
        }
        ToolbarItemGroup(placement: .automatic) {
            Picker("Workspace view", selection: Binding(
                get: { model.layout },
                set: { model.setLayout($0) }
            )) {
                ForEach(Layout.allCases) { layout in
                    Label(layout.rawValue, systemImage: layout.symbol).tag(layout)
                }
            }.pickerStyle(.segmented).labelsHidden().help("Grid, List or Detail")
            .disabled(model.workspace.assets.isEmpty)
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button { model.optimise(model.selection.isEmpty ? model.workspace.assets : model.selected) } label: {
                Label("Re-optimise", systemImage: "sparkle")
            }.help("Re-optimise selected SVGs").disabled(model.workspace.assets.isEmpty)
            Button { model.requestExport(.selection) } label: { Label("Export", systemImage: "square.and.arrow.up") }
                .help("Export SVGs").disabled(model.workspace.assets.isEmpty || model.exporting)
            Menu {
                Button("New Project…") { model.startProject() }
                Button(model.workspace.isProject ? "Save Project" : "Save as Project…") { model.save() }
                Divider()
                Menu("Thumbnail Version") {
                    ForEach(SVGVersion.allCases) { option in
                        Button(option.rawValue) { model.setPreview(option, selectedOnly: false) }
                    }
                }
                Menu("Selected Thumbnail Version") {
                    ForEach(SVGVersion.allCases) { option in
                        Button(option.rawValue) { model.setPreview(option, selectedOnly: true) }
                    }
                }
                Button("Duplicate") { model.duplicateAssets(model.selection) }
                    .disabled(model.selection.isEmpty || model.transitioning)
                Button("Copy Optimised SVG") { model.copy() }.disabled(model.focused == nil)
                Menu("Apply Preset") {
                    ForEach(model.preferences.presets) { preset in Button(preset.name) { model.applyPreset(preset) } }
                    Divider()
                    Button("Manage Presets…") { model.presetManager.show() }
                }
                Button("Search Assets") { model.searchRequested += 1 }.disabled(model.workspace.assets.isEmpty)
                Menu("Reset Across Workspace") { SVGResetActions(model: model, assets: model.workspace.assets) }
            } label: { Label("Workspace Actions", systemImage: "ellipsis.circle") }
            Button { model.preferences.inspector.toggle() } label: {
                Label("Inspector", systemImage: "sidebar.trailing")
            }.help("Toggle optimisation inspector").disabled(model.showingDetailEditor)
        }
    }
}
