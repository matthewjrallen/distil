import AppKit
import OptimiserCore
import Sparkle
import SwiftUI

@MainActor
final class Updates: ObservableObject {
    let controller: SPUStandardUpdaterController
    let configured: Bool
    @Published private(set) var canCheck = false
    private var observation: NSKeyValueObservation?

    init() {
        let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? ""
        let feed = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String ?? ""
        configured = Data(base64Encoded: key)?.count == 32 && URL(string: feed)?.scheme == "https" && URL(string: feed)?.host != nil
        controller = SPUStandardUpdaterController(startingUpdater: configured, updaterDelegate: nil, userDriverDelegate: nil)
        if configured {
            observation = controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] _, change in
                let allowed = change.newValue ?? false
                Task { @MainActor in self?.canCheck = allowed }
            }
        }
    }

    var updater: SPUUpdater { controller.updater }

    func check() { if configured { controller.checkForUpdates(nil) } }
}

@MainActor
final class ApplicationDelegate: NSObject, NSApplicationDelegate {
    private let model = WorkspaceModel()

    var workspace: WorkspaceModel { model }

    func application(_ application: NSApplication, open urls: [URL]) {
        Task {
            await model.initialise()
            model.importFiles(urls, externally: true)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task {
            let allowed = await model.shouldQuit()
            sender.reply(toApplicationShouldTerminate: allowed)
        }
        return .terminateLater
    }
}

@main
struct SVGOptimiserApp: App {
    @NSApplicationDelegateAdaptor(ApplicationDelegate.self) private var delegate
    @StateObject private var updates = Updates()

    var body: some Scene {
        Window("Distil", id: "workspace") {
            WorkspaceView(model: delegate.workspace)
        }
        .defaultSize(width: 1210, height: 760)
        .commands { WorkspaceCommands(model: delegate.workspace, updates: updates) }
        Settings {
            PreferencesView(model: delegate.workspace, preferences: delegate.workspace.preferences, updates: updates)
                .preferredColorScheme(delegate.workspace.preferences.appearance == "Light" ? .light
                                      : delegate.workspace.preferences.appearance == "Dark" ? .dark : nil)
        }
    }
}

struct WorkspaceCommands: Commands {
    let model: WorkspaceModel
    @ObservedObject var updates: Updates

    private var editingText: Bool { NSApp.keyWindow?.firstResponder is NSTextView }

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About Distil") {
                NSApp.orderFrontStandardAboutPanel(options: [
                    .applicationName: "Distil",
                    .credits: NSAttributedString(string: "SVGO \(SVGOEngine.version)\nNative SVG optimisation and asset management")
                ])
            }
        }
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") { updates.check() }.disabled(!updates.canCheck)
        }
        CommandGroup(replacing: .newItem) {
            Button("New Quick Workspace") { model.clearQuick() }.keyboardShortcut("n")
            Button("New Project…") { model.startProject() }.keyboardShortcut("n", modifiers: [.command, .shift])
            Button("Add Files…") { model.addFiles() }.keyboardShortcut("o")
            Button("Import Project…") { model.selectProjectPackages() }
            Button("Quick Workspace") { Task { await model.openQuick() } }
        }
        CommandGroup(replacing: .saveItem) {
            Button(model.workspace.isProject ? "Save Project" : "Save as Project…") { model.save() }.keyboardShortcut("s")
            Button("Save Workspace as Project…") { model.startProject(from: model.workspace.assets, inherit: true) }
                .keyboardShortcut("s", modifiers: [.command, .shift])
            if model.workspace.isProject {
                Button("Export Project Package…") { model.exportProject(model.workspace.id) }
            }
            Divider()
            Button("Export Selected SVGs…") { model.requestExport(.selection) }
                .keyboardShortcut("e").disabled(model.selection.isEmpty)
            Button("Export All SVGs…") { model.requestExport(.all) }
                .keyboardShortcut("e", modifiers: [.command, .shift]).disabled(model.workspace.assets.isEmpty)
        }
        CommandGroup(replacing: .undoRedo) {
            Button("Undo") {
                if editingText { NSApp.keyWindow?.firstResponder?.undoManager?.undo() } else { model.undo.undo() }
            }.keyboardShortcut("z")
            Button("Redo") {
                if editingText { NSApp.keyWindow?.firstResponder?.undoManager?.redo() } else { model.undo.redo() }
            }.keyboardShortcut("z", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .pasteboard) {
            Button("Cut") { NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: nil) }
                .keyboardShortcut("x")
            Button("Copy") {
                if editingText { NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil) }
                else { model.copy() }
            }.keyboardShortcut("c")
            Button("Paste") {
                if editingText { NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil) }
                else { model.paste() }
            }.keyboardShortcut("v")
            Divider()
            Button("Paste SVG from Clipboard") { model.paste() }.keyboardShortcut("v", modifiers: [.command, .shift])
            Button("Copy Optimised SVG") { model.copy() }.keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(model.focused == nil)
            Divider()
            Button("Duplicate") { model.duplicateAssets(model.selection) }.keyboardShortcut("d")
                .disabled(model.selection.isEmpty || model.transitioning)
        }
        CommandMenu("Workspace") {
            Button("Manage Presets…") { model.presetManager.show() }
            Divider()
            Button("Find") {
                if let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.usesFindBar {
                    let item = NSMenuItem()
                    item.tag = NSTextFinder.Action.showFindInterface.rawValue
                    editor.performTextFinderAction(item)
                } else { model.searchRequested += 1 }
            }.keyboardShortcut("f")
                .disabled(model.workspace.assets.isEmpty)
            Button("Clear Quick Workspace…") { model.clearQuick() }.disabled(model.workspace.isProject || model.workspace.assets.isEmpty)
            Divider()
            ForEach(Layout.allCases) { layout in
                Button(layout.rawValue + " View") { model.setLayout(layout) }.disabled(model.workspace.assets.isEmpty)
            }
            Button(model.preferences.sidebar ? "Hide Sidebar" : "Show Sidebar") { model.preferences.sidebar.toggle() }
            Button(model.preferences.inspector ? "Hide Inspector" : "Show Inspector") { model.preferences.inspector.toggle() }
                .disabled(model.showingDetailEditor)
        }
        CommandGroup(replacing: .help) {
            Button("Distil Help") {
                let alert = NSAlert()
                alert.messageText = "Distil"
                alert.informativeText = "Drop SVGs into Quick Workspace to optimise and export them. Select files to change their settings in the inspector. Save as Project stores their original, edited and optimised versions."
                alert.runModal()
            }
            if let repo = Bundle.main.object(forInfoDictionaryKey: "ProjectRepositoryURL") as? String,
               let url = URL(string: repo), url.scheme == "https", url.host != nil {
                Button("GitHub Repository") { NSWorkspace.shared.open(url) }
                Button("Report an Issue") { NSWorkspace.shared.open(url.appending(path: "issues/new")) }
            }
        }
    }
}
