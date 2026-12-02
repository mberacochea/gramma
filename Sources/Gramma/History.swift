import AppKit
import GrammaCore
import Observation

/// The saved checks, for the History window and the Advanced menu.
@MainActor
@Observable
final class History {
    private(set) var entries: [HistoryEntry] = []
    private(set) var errorMessage: String?
    var search = "" {
        didSet { reload() }
    }

    let url: URL
    private var store: HistoryStore?
    /// For example "Schema version 2 · created by Gramma 0.1.0". Nil if the database did not open.
    private(set) var schemaSummary: String?

    var isEnabled: Bool { UserDefaults.standard.bool(forKey: SettingsKey.saveHistory) }
    /// True if the database did not open, for example after a failed migration.
    var isUnavailable: Bool { store == nil }

    /// The app version from Info.plist, for example "0.1.0 (1)". "dev" in builds without Info.plist.
    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        guard let version = info?["CFBundleShortVersionString"] as? String else { return "dev" }
        return (info?["CFBundleVersion"] as? String).map { "\(version) (\($0))" } ?? version
    }

    init(url: URL = HistoryStore.defaultURL) {
        self.url = url
        open()
    }

    private func open() {
        do {
            let store = try HistoryStore(url: url, appVersion: Self.appVersion)
            for migration in store.newMigrations {
                log.info("History migration \(migration.version) applied: \(migration.name, privacy: .public)")
            }
            let schema = (try? store.schemaVersion()).map { "Schema version \($0)" } ?? "Schema version unknown"
            let creator = (try? store.appInfo("created_with_app_version")).flatMap { $0 }.map { " · created by Gramma \($0)" } ?? ""
            schemaSummary = schema + creator
            self.store = store
            errorMessage = nil
        } catch {
            store = nil
            schemaSummary = nil
            entries = []
            errorMessage = error.localizedDescription
            log.error("History unavailable: \(error.localizedDescription, privacy: .public)")
        }
        reload()
    }

    func reload() {
        guard let store else { return }
        attempt { entries = try store.entries(search: search) }
    }

    /// Saves a check if history is on. Returns the ID of the new entry.
    func add(_ entry: HistoryEntry) -> Int64? {
        guard isEnabled, let store else { return nil }
        var id: Int64?
        attempt { id = try store.insert(entry) }
        reload()
        return id
    }

    func setExplanations(_ text: String, for id: Int64) {
        guard let store else { return }
        attempt { try store.setExplanations(text, for: id) }
        reload()
    }

    func delete(_ entry: HistoryEntry) {
        guard let store else { return }
        attempt { try store.delete(id: entry.id) }
        reload()
    }

    // MARK: - Advanced menu

    func confirmAndClear() {
        let alert = NSAlert()
        alert.messageText = "Delete all saved checks?"
        alert.informativeText = "This removes \(entries.count) checks from the history database. You cannot undo this."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Delete All")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn, let store else { return }
        attempt { try store.deleteAll() }
        reload()
    }

    /// Renames the current database to history-<date and time>.sqlite and starts an empty one.
    /// Use it when the database does not open, for example after a failed migration.
    func confirmAndStartNew() {
        let alert = NSAlert()
        alert.messageText = "Start a new history database?"
        alert.informativeText = """
            Gramma renames the current file to “history-<date and time>.sqlite” in the same folder \
            and creates a new, empty database. Gramma does not delete the old file. \
            Open it with any SQLite tool to read your old checks.
            """
        alert.addButton(withTitle: "Start New Database")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        store = nil  // Closes the file before the rename.
        do {
            if let backup = try HistoryStore.moveAside(url) {
                log.info("History database renamed to \(backup.lastPathComponent, privacy: .public)")
            }
        } catch {
            errorMessage = "Could not rename the history database: \(error.localizedDescription)"
            log.error("History rename failed: \(error.localizedDescription, privacy: .public)")
            return
        }
        open()
    }

    func revealInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// Opens the file in the app that handles .sqlite files, if there is one.
    func openInDefaultApp() {
        if NSWorkspace.shared.urlForApplication(toOpen: url) != nil {
            NSWorkspace.shared.open(url)
        } else {
            let alert = NSAlert()
            alert.messageText = "No app opens SQLite files"
            alert.informativeText = "Use “Open in Terminal” to use sqlite3, or install an app such as DB Browser for SQLite."
            NSApp.activate()
            alert.runModal()
        }
    }

    /// Opens Terminal with sqlite3 on the database. macOS asks once for permission to control Terminal.
    func openInTerminal() {
        let path = url.path.replacingOccurrences(of: "'", with: "'\\''")
        let command = "sqlite3 -box '\(path)' 'SELECT id, created_at, mode, edit_count, substr(original, 1, 40) AS original FROM checks ORDER BY id DESC LIMIT 20;' && sqlite3 -box '\(path)'"
        let script = "tell application \"Terminal\"\nactivate\ndo script \"\(command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\"\nend tell"
        var error: NSDictionary?
        NSAppleScript(source: script)?.executeAndReturnError(&error)
        if let error { log.error("Open in Terminal failed: \(error, privacy: .public)") }
    }

    func copyPath() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
    }

    private func attempt(_ work: () throws -> Void) {
        do {
            try work()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
            log.error("History: \(error.localizedDescription, privacy: .public)")
        }
    }
}
