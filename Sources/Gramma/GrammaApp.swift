import AppKit
import GrammaCore
import GrammaEngine
import SwiftUI

@main
struct GrammaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var app

    var body: some Scene {
        // Gramma lives in the menu bar. Its windows are AppKit windows (see WindowManager),
        // so the global shortcut and the menu bar can always open them.
        MenuBarExtra("Gramma", systemImage: "text.badge.checkmark") {
            MenuBarMenu(app: app)
                .environment(app.models)
        }
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { app.windows.show(.settings) }
                    .keyboardShortcut(",")
            }
            CommandGroup(replacing: .newItem) {
                Button("Check Clipboard") { app.checkClipboard() }
                    .keyboardShortcut(GlobalShortcut.Choice.saved.keyboardShortcut)
            }
            CommandGroup(before: .windowList) {
                Button("Gramma") { app.windows.show(.main) }
                    .keyboardShortcut("1")
                Button("History") { app.windows.show(.history) }
                    .keyboardShortcut("y")
                Divider()
            }
            CommandMenu("Advanced") {
                AdvancedMenuItems(history: app.history)
            }
        }
    }
}

enum SettingsKey {
    static let modelID = "modelID"
    static let shortcut = "shortcut"
    static let saveHistory = "saveHistory"
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let models = ModelStore()
    let checker = Checker()
    let history = History(url: AppDelegate.historyURL)

    private static var historyURL: URL {
        #if DEBUG
        if let directory = ProcessInfo.processInfo.environment["GRAMMA_SNAPSHOTS"] {
            return URL(fileURLWithPath: directory).appendingPathComponent("sample-history.sqlite")
        }
        #endif
        return HistoryStore.defaultURL
    }
    private(set) lazy var windows = WindowManager(models: models, checker: checker, history: history)
    private(set) lazy var shortcut = GlobalShortcut { [unowned self] in self.checkClipboard() }

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: [
            SettingsKey.modelID: ModelInfo.defaultID,
            SettingsKey.saveHistory: true,
        ])
        checker.history = history
        AppActions.showSettings = { [unowned self] tab in
            UserDefaults.standard.set(tab.rawValue, forKey: "settingsTab")
            windows.show(.settings)
        }
        NSApp.servicesProvider = self
        NSUpdateDynamicServices()
        #if DEBUG
        if let directory = ProcessInfo.processInfo.environment["GRAMMA_SNAPSHOTS"] {
            Task { await Snapshots.run(to: URL(fileURLWithPath: directory), app: self) }
            return
        }
        #endif
        shortcut.register(GlobalShortcut.Choice.saved)
        models.load(modelID: UserDefaults.standard.string(forKey: SettingsKey.modelID) ?? ModelInfo.defaultID)
        // The first launch shows the window. Later launches start in the menu bar only.
        if !UserDefaults.standard.bool(forKey: "launchedBefore") {
            UserDefaults.standard.set(true, forKey: "launchedBefore")
            windows.show(.main)
        }
    }

    /// A second launch of the app (for example from Finder) opens the window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        windows.show(.main)
        return false
    }

    /// Opens Gramma with the clipboard text and checks it.
    func checkClipboard() {
        windows.show(.main)
        guard let text = NSPasteboard.general.string(forType: .string),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return }
        check(text)
    }

    /// Services menu entry "Check Grammar with Gramma": opens the selected text in Gramma and checks it.
    @objc func checkGrammar(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard let text = pasteboard.string(forType: .string) else { return }
        windows.show(.main)
        check(text)
    }

    private func check(_ text: String) {
        checker.text = text
        Task {
            while models.engine == nil && models.state.isBusy {
                try? await Task.sleep(for: .milliseconds(300))
            }
            checker.check(with: models)
        }
    }
}

/// The menu of the menu bar icon.
private struct MenuBarMenu: View {
    let app: AppDelegate

    var body: some View {
        Text(status)
        Divider()
        Button("Open Gramma") { app.windows.show(.main) }
        Button("Check Clipboard") { app.checkClipboard() }
            .keyboardShortcut(GlobalShortcut.Choice.saved.keyboardShortcut)
        Button("History…") { app.windows.show(.history) }
        Menu("Model") {
            ModelMenuItems()
        }
        Menu("Advanced") {
            AdvancedMenuItems(history: app.history)
        }
        Divider()
        Button("Settings…") { app.windows.show(.settings) }
        Button("Quit Gramma") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private var status: String {
        let models = app.models
        let loading = models.loadingID.map(models.name(of:)) ?? models.modelName
        return switch models.state {
        case .ready: "\(models.modelName) is ready"
        case .downloading(let fraction): "Downloading \(loading)… \(Int(fraction * 100))%"
        case .loading: "Loading \(loading)…"
        case .failed: "\(loading) did not load"
        case .notLoaded: "No model"
        }
    }
}

/// Database tools, in the Advanced menu of the menu bar icon and of the app.
struct AdvancedMenuItems: View {
    let history: History

    var body: some View {
        Button("Reveal History Database in Finder") { history.revealInFinder() }
        Button("Open History Database") { history.openInDefaultApp() }
        Button("Open History Database in Terminal (sqlite3)") { history.openInTerminal() }
        Button("Copy History Database Path") { history.copyPath() }
        Divider()
        Button("Delete All History…") { history.confirmAndClear() }
        Button("Start New History Database…") { history.confirmAndStartNew() }
        Divider()
        Button("Show Logs in Console") {
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Console.app"))
        }
    }
}
