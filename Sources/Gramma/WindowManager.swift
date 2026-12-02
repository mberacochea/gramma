import AppKit
import SwiftUI

/// Creates and shows the app windows. The Dock icon shows only while a window is open.
@MainActor
final class WindowManager: NSObject, NSWindowDelegate {
    enum Kind: String {
        case main, history, settings
    }

    private let models: ModelStore
    private let checker: Checker
    private let history: History
    private var windows: [Kind: NSWindow] = [:]

    init(models: ModelStore, checker: Checker, history: History) {
        self.models = models
        self.checker = checker
        self.history = history
    }

    func show(_ kind: Kind) {
        let window = windows[kind] ?? make(kind)
        windows[kind] = window
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func window(_ kind: Kind) -> NSWindow? { windows[kind] }

    private func make(_ kind: Kind) -> NSWindow {
        let window: NSWindow
        switch kind {
        case .main:
            window = makeWindow(
                ContentView(showHistory: { [unowned self] in show(.history) }).environment(models).environment(checker).environment(history)
                    .frame(minWidth: 760, minHeight: 440),
                title: "Gramma", size: NSSize(width: 1040, height: 640))
        case .history:
            window = makeWindow(
                HistoryView(open: { [unowned self] entry in
                    checker.open(entry)
                    show(.main)
                })
                .environment(history)
                .frame(minWidth: 680, minHeight: 400),
                title: "History", size: NSSize(width: 900, height: 560))
        case .settings:
            window = makeWindow(
                SettingsView(shortcutChanged: { choice in
                    (NSApp.delegate as? AppDelegate)?.shortcut.register(choice) ?? false
                })
                .environment(models).environment(history),
                title: "Settings", size: NSSize(width: 600, height: 560))
            window.styleMask.remove(.resizable)
            window.styleMask.remove(.miniaturizable)
        }
        window.setFrameAutosaveName("Gramma.\(kind.rawValue)")
        return window
    }

    private func makeWindow(_ view: some View, title: String, size: NSSize) -> NSWindow {
        let controller = NSHostingController(rootView: view)
        // Puts SwiftUI .toolbar items into the window toolbar.
        controller.sceneBridgingOptions = [.toolbars, .title]
        let window = NSWindow(contentViewController: controller)
        window.title = title
        window.setContentSize(size)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        return window
    }

    func windowWillClose(_ notification: Notification) {
        let closing = notification.object as? NSWindow
        let othersVisible = windows.values.contains { $0 !== closing && $0.isVisible }
        if !othersVisible {
            // Back to the menu bar only: no Dock icon, no app switcher entry.
            NSApp.setActivationPolicy(.accessory)
        }
    }
}
