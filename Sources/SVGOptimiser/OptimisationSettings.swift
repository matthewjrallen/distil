import AppKit
import OptimiserCore
import SwiftUI

struct OptimisationSettings: View {
    let configs: [Optimisation]
    let showAdvanced: Bool
    var warnings: [String] = []
    let update: (_ settings: (inout Optimisation) -> Void, _ overrides: (inout Overrides, Optimisation) -> Void) -> Void
    @State private var search = ""
    @State private var expanded: Set<String> = ["Document", "Dimensions", "References", "Styling"]
    @State private var parameters: Plugin?

    private var current: Optimisation { configs.first ?? .init() }
    private var plugins: [Plugin] {
        Plugin.catalog.filter { plugin in
            search.isEmpty ? (!plugin.advanced || showAdvanced || current.plugins[plugin.id] != nil)
                : matches("\(plugin.label) \(plugin.id) \(plugin.group) \(plugin.help)")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Find a setting", text: $search).textFieldStyle(.roundedBorder)
                .accessibilityLabel("Filter optimisation settings")
            VStack(alignment: .leading, spacing: 11) {
                if matches("precision decimal places") {
                    HStack {
                        Text("Precision").settingHelp(OptimisationHelp.precision)
                        Spacer()
                        Menu {
                            ForEach(0...8, id: \.self) { value in
                                Button("\(value) decimal places") { update({ $0.precision = value }, { $0.precision = value; _ = $1 }) }
                            }
                        } label: { Text(uniform(\.precision).map(String.init) ?? "Mixed") }.fixedSize()
                        .settingHelp(OptimisationHelp.precision)
                    }
                }
                if matches("Multipass") {
                    mixed("Multipass", value: uniform(\.multipass), help: OptimisationHelp.multipass) { newValue in
                        update({ $0.multipass = newValue }, { $0.multipass = newValue; _ = $1 })
                    }
                }
                if matches("pretty print output") {
                    mixed("Pretty-print output", value: uniform(\.pretty), help: OptimisationHelp.pretty) { newValue in
                        update({ $0.pretty = newValue }, { $0.pretty = newValue; _ = $1 })
                    }
                }
                if matches("indent"), current.pretty || showAdvanced {
                    HStack {
                        Text("Indent").settingHelp(OptimisationHelp.indent)
                        Spacer()
                        Menu {
                            ForEach([" ", "  ", "    ", "\t"], id: \.self) { indent in
                                Button(indent == "\t" ? "Tab" : "\(indent.count) spaces") {
                                    update({ $0.indent = indent }, { $0.indent = indent; _ = $1 })
                                }
                            }
                        } label: { Text(uniform(\.indent).map { $0 == "\t" ? "Tab" : "\($0.count) spaces" } ?? "Mixed") }.fixedSize().settingHelp(OptimisationHelp.indent)
                    }
                }
                if matches("final newline") {
                    mixed("Final newline", value: uniform(\.finalNewline), help: OptimisationHelp.newline) { newValue in
                        update({ $0.finalNewline = newValue }, { $0.finalNewline = newValue; _ = $1 })
                    }
                }
            }
            Divider()
            ForEach(pluginGroups, id: \.self) { group in
                DisclosureGroup(isExpanded: Binding(get: { expanded.contains(group) || !search.isEmpty },
                                                     set: { if $0 { expanded.insert(group) } else { expanded.remove(group) } })) {
                    VStack(alignment: .leading, spacing: 9) {
                        if group == "References", search.isEmpty || "preserve ids".localizedCaseInsensitiveContains(search) {
                            mixed("Preserve IDs", value: inverted("cleanupIds"), help: OptimisationHelp.ids) {
                                setPlugin("cleanupIds", enabled: !$0)
                            }
                        }
                        if group == "Dimensions", search.isEmpty || "preserve viewBox".localizedCaseInsensitiveContains(search) {
                            mixed("Preserve viewBox", value: inverted("removeViewBox"), help: OptimisationHelp.viewBox) {
                                setPlugin("removeViewBox", enabled: !$0)
                            }
                        }
                        ForEach(plugins.filter { $0.group == group }) { plugin in
                            HStack(spacing: 4) {
                                mixed(plugin.label, value: enabled(plugin.id), help: plugin.help) { setPlugin(plugin.id, enabled: $0) }
                                Spacer(minLength: 0)
                                if showAdvanced || ["cleanupIds", "prefixIds"].contains(plugin.id) {
                                    Button { parameters = plugin } label: { Image(systemName: "ellipsis.circle") }
                                        .buttonStyle(.borderless)
                                        .settingHelp("Edit \(plugin.label) parameters. " + plugin.help)
                                }
                            }
                        }
                        if group == "Styling", matches("CSS Classes Inline Styles Before Removing Classes") {
                            classControls
                        }
                    }.padding(.top, 8)
                } label: {
                    Text(group).font(.callout.weight(.semibold))
                }
            }
        }
        .sheet(item: $parameters) { plugin in
            ParameterSheet(plugin: plugin, config: current) { values in
                update({ $0.plugins[plugin.id] = values },
                       { overrides, _ in overrides.plugins[plugin.id] = .enabled(values) })
            }
        }
    }

    private func matches(_ text: String) -> Bool {
        search.isEmpty || text.localizedCaseInsensitiveContains(search)
    }

    private var classControls: some View {
        let mode = classValue(\.mode)
        return VStack(alignment: .leading, spacing: 7) {
            Text("CSS Classes").font(.callout.weight(.semibold))
            Picker("Class removal", selection: Binding(get: { mode }, set: { value in
                if let value { editClasses { $0.mode = value } }
            })) {
                if mode == nil { Text("Mixed").tag(Optional<CSSClassOptions.Mode>.none) }
                ForEach(CSSClassOptions.Mode.allCases) { value in
                    Text(value.label).tag(Optional(value)).help(value.help)
                }
            }.settingHelp(mode?.help ?? OptimisationHelp.classes)
            if mode != .preserve {
                mixed("Inline Styles Before Removing Classes", value: classValue(\.inlineStyles), help: OptimisationHelp.inlineClasses) {
                    value in editClasses { $0.inlineStyles = value }
                }
                if mode == .selected || mode == nil {
                    ClassNamesField(title: "Classes to remove", value: classValue(\.remove), help: OptimisationHelp.removeClasses) {
                        value in editClasses { $0.remove = value }
                    }
                }
                ClassNamesField(title: "Classes to preserve", value: classValue(\.keep), help: OptimisationHelp.keepClasses) {
                    value in editClasses { $0.keep = value }
                }
                Text(mode?.help ?? OptimisationHelp.classes).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(warnings, id: \.self) { warning in
                    Label(warning, systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func classValue<T: Equatable>(_ key: KeyPath<CSSClassOptions, T>) -> T? {
        let values = configs.map { $0.classOptions[keyPath: key] }
        guard let first = values.first, values.allSatisfy({ $0 == first }) else { return nil }
        return first
    }

    private func editClasses(_ change: (inout CSSClassOptions) -> Void) {
        update({ config in
            var options = config.classOptions
            change(&options)
            config.cssClasses = options == .init() ? nil : options
        }, { overrides, effective in
            var options = effective.classOptions
            change(&options)
            overrides.cssClasses = options
        })
    }

    private var pluginGroups: [String] {
        var seen = Set<String>()
        var groups = plugins.map(\.group)
        if matches("CSS Classes Inline Styles Before Removing Classes") { groups.append("Styling") }
        if matches("Preserve IDs") { groups.append("References") }
        if matches("Preserve viewBox") { groups.append("Dimensions") }
        return groups.filter { seen.insert($0).inserted }
    }

    private func uniform<T: Equatable>(_ key: KeyPath<Optimisation, T>) -> T? {
        guard let first = configs.first?[keyPath: key], configs.allSatisfy({ $0[keyPath: key] == first }) else { return nil }
        return first
    }

    private func enabled(_ id: String) -> Bool? {
        let values = Set(configs.map { $0.plugins[id] != nil })
        return values.count == 1 ? values.first : nil
    }

    private func inverted(_ id: String) -> Bool? { enabled(id).map { !$0 } }

    private func setPlugin(_ id: String, enabled: Bool) {
        update({ config in
            config.plugins[id] = enabled ? (config.plugins[id] ?? [:]) : nil
        }, { overrides, effective in
            overrides.plugins[id] = enabled ? .enabled(effective.plugins[id] ?? [:]) : .disabled
        })
    }

    private func mixed(_ title: String, value: Bool?, help: String, action: @escaping (Bool) -> Void) -> some View {
        MixedCheckbox(title: title, value: value, help: help, action: action).frame(height: 18)
    }
}

private struct ClassNamesField: View {
    let title: String
    let value: [String]?
    let help: String
    let update: ([String]) -> Void
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).settingHelp(help)
            TextField(value == nil ? "Mixed" : "Space-separated names", text: Binding(get: { text }, set: {
                text = $0
                let names = CSSClassOptions.tokens($0)
                if names != value { update(names) }
            }))
                .textFieldStyle(.roundedBorder).accessibilityLabel(title).settingHelp(help)
                .onChange(of: value, initial: true) {
                    if value != CSSClassOptions.tokens(text) { text = value?.joined(separator: " ") ?? "" }
                }
        }
    }
}

private extension View {
    func settingHelp(_ helpText: String) -> some View { help(helpText).accessibilityHint(helpText) }
}

private struct MixedCheckbox: NSViewRepresentable {
    let title: String
    let value: Bool?
    let help: String
    let action: (Bool) -> Void

    @MainActor final class Coordinator: NSObject {
        var action: (Bool) -> Void
        var mixed = false
        init(action: @escaping (Bool) -> Void) { self.action = action }

        @objc func changed(_ sender: NSButton) {
            action(mixed || sender.state == .on)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(action: action) }

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(checkboxWithTitle: title, target: context.coordinator, action: #selector(Coordinator.changed(_:)))
        button.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        button.setContentHuggingPriority(.defaultLow, for: .horizontal)
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        button.lineBreakMode = .byTruncatingTail
        return button
    }

    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.action = action
        context.coordinator.mixed = value == nil
        button.title = title
        button.allowsMixedState = value == nil
        button.state = value == nil ? .mixed : value == true ? .on : .off
        button.setAccessibilityLabel(title)
        button.toolTip = help
        button.setAccessibilityHelp(help)
    }
}

private struct ParameterSheet: View {
    let plugin: Plugin
    let config: Optimisation
    let apply: ([String: JSONValue]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = "{}"

    private var values: [String: JSONValue]? {
        try? JSONDecoder().decode([String: JSONValue].self, from: Data(text.utf8))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(plugin.label).font(.title2.bold())
            Text(plugin.help)
            Text(plugin.id).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
            if let details = plugin.parameterHelp {
                Text(details).foregroundStyle(.secondary)
            }
            if let docs = URL(string: "https://svgo.dev/docs/plugins/\(plugin.id)/") {
                Link("SVGO plugin documentation", destination: docs)
            }
            SourceEditor(text: $text, editable: true).frame(height: 180)
            if values == nil { Label("Enter a JSON object.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply Parameters") {
                    if let values { apply(values); dismiss() }
                }.keyboardShortcut(.defaultAction).disabled(values == nil)
            }
        }
        .padding(22)
        .frame(width: 460)
        .onAppear {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? encoder.encode(config.plugins[plugin.id] ?? [:]) { text = String(decoding: data, as: UTF8.self) }
        }
    }
}
