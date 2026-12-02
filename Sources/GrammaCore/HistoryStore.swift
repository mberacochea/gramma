import Foundation
import SQLite3

/// One saved check.
public struct HistoryEntry: Identifiable, Equatable, Sendable {
    public var id: Int64
    public var date: Date
    public var mode: String
    /// Language code such as "en-GB". Empty for checks saved before the language setting existed.
    public var language: String
    public var model: String
    public var original: String
    public var corrected: String
    public var editCount: Int
    /// One line per change: "original → replacement: reason".
    public var explanations: String
    public var tokensPerSecond: Double
    public var seconds: Double

    public init(
        id: Int64 = 0, date: Date = Date(), mode: String, language: String = "", model: String, original: String,
        corrected: String, editCount: Int, explanations: String = "",
        tokensPerSecond: Double = 0, seconds: Double = 0
    ) {
        self.id = id
        self.date = date
        self.mode = mode
        self.language = language
        self.model = model
        self.original = original
        self.corrected = corrected
        self.editCount = editCount
        self.explanations = explanations
        self.tokensPerSecond = tokensPerSecond
        self.seconds = seconds
    }
}

extension HistoryEntry {
    /// Writes the changes as text for the `explanations` column: one "original → replacement: reason" line each.
    public static func explanationText(_ changes: [(edit: Edit, reason: String)]) -> String {
        changes.map { "\($0.edit.original) → \($0.edit.replacement): \($0.reason)" }.joined(separator: "\n")
    }

    /// Reads the `explanations` column back.
    public var changes: [(edit: Edit, reason: String)] {
        explanations.split(separator: "\n").compactMap { line in
            guard let arrow = line.range(of: " → ") ?? line.range(of: "→ "),
                  let colon = line.range(of: ": ", range: arrow.upperBound..<line.endIndex)
            else { return nil }
            let edit = Edit(
                original: String(line[..<arrow.lowerBound]),
                replacement: String(line[arrow.upperBound..<colon.lowerBound]))
            return (edit, String(line[colon.upperBound...]))
        }
    }
}

public enum HistoryStoreError: LocalizedError {
    case sqlite(String)
    case migration(version: Int, name: String, message: String)
    case newerSchema(found: Int, supported: Int)

    public var errorDescription: String? {
        switch self {
        case .sqlite(let message):
            "History database error: \(message)"
        case .migration(let version, let name, let message):
            "History database migration \(version) (\(name)) failed: \(message)"
        case .newerSchema(let found, let supported):
            "The history database has schema version \(found). This version of Gramma supports version \(supported) or lower."
        }
    }
}

/// One step of the history database schema. Never change a released migration: add a new one.
public struct HistoryMigration: Sendable {
    public let version: Int
    public let name: String
    let sql: String

    public static let all: [HistoryMigration] = [
        // IF NOT EXISTS: databases from before the migrations already have this table.
        HistoryMigration(version: 1, name: "create checks table", sql: """
            CREATE TABLE IF NOT EXISTS checks (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                created_at TEXT NOT NULL,          -- ISO 8601, UTC
                mode TEXT NOT NULL,                -- grammar or clarity
                model TEXT NOT NULL,               -- Hugging Face model ID
                original TEXT NOT NULL,
                corrected TEXT NOT NULL,
                edit_count INTEGER NOT NULL,
                explanations TEXT NOT NULL DEFAULT '',
                tokens_per_second REAL NOT NULL DEFAULT 0,
                seconds REAL NOT NULL DEFAULT 0
            );
            CREATE INDEX IF NOT EXISTS checks_created_at ON checks (created_at);
            """),
        HistoryMigration(version: 2, name: "add language column", sql: """
            -- Language code such as en-GB or es-UY. Empty for older checks.
            ALTER TABLE checks ADD COLUMN language TEXT NOT NULL DEFAULT '';
            """),
    ]

    public static var latestVersion: Int { all.map(\.version).max() ?? 0 }
}

/// A row of the `schema_migrations` table.
public struct AppliedMigration: Equatable, Sendable {
    public var version: Int
    public var name: String
    public var appVersion: String
    public var appliedAt: Date
}

/// Saves checks in a SQLite file. Open the file with any SQLite tool: the table is `checks`.
///
/// `PRAGMA user_version` is the schema version. The table `schema_migrations` records each
/// migration with the app version that applied it. The table `app_info` records the app version
/// that created the file and the app version that opened it last.
public final class HistoryStore {
    public let url: URL
    /// The migrations that this open applied, oldest first. Empty if the schema was current.
    public private(set) var newMigrations: [HistoryMigration] = []
    private var db: OpaquePointer?

    // SQLite copies the bound text when it gets this value.
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    /// - Parameter appVersion: the version of the app, saved with each migration.
    public init(url: URL, appVersion: String = "unknown") throws {
        self.url = url
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard sqlite3_open(url.path, &db) == SQLITE_OK else {
            let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "cannot open \(url.path)"
            sqlite3_close(db)
            throw HistoryStoreError.sqlite(message)
        }
        // For search: SQLite LIKE ignores case for ASCII letters only.
        sqlite3_create_function_v2(
            db, "gramma_fold", 1, SQLITE_UTF8 | SQLITE_DETERMINISTIC, nil,
            { context, _, arguments in
                guard let value = arguments?[0], let text = sqlite3_value_text(value) else {
                    sqlite3_result_null(context)
                    return
                }
                sqlite3_result_text(context, HistoryStore.fold(String(cString: text)), -1, HistoryStore.transient)
            }, nil, nil, nil)
        do {
            try migrate(appVersion: appVersion)
        } catch {
            sqlite3_close(db)
            db = nil
            throw error
        }
    }

    private func migrate(appVersion: String) throws {
        try execute("""
            CREATE TABLE IF NOT EXISTS schema_migrations (
                version INTEGER PRIMARY KEY,
                name TEXT NOT NULL,
                app_version TEXT NOT NULL,         -- Gramma version that applied the migration
                applied_at TEXT NOT NULL           -- ISO 8601, UTC
            );
            CREATE TABLE IF NOT EXISTS app_info (
                key TEXT PRIMARY KEY,              -- created_with_app_version, last_opened_app_version
                value TEXT NOT NULL
            );
            """)
        let current = try schemaVersion()
        guard current <= HistoryMigration.latestVersion else {
            throw HistoryStoreError.newerSchema(found: current, supported: HistoryMigration.latestVersion)
        }
        if current == 0, try tableExists("checks") {
            // A file from before schema versioning: the app version that created it is not known.
            try run("INSERT OR IGNORE INTO app_info (key, value) VALUES ('created_with_app_version', 'unknown')", [])
        }
        for migration in HistoryMigration.all where migration.version > current {
            do {
                try execute("BEGIN IMMEDIATE")
                try execute(migration.sql)
                try run("INSERT INTO schema_migrations (version, name, app_version, applied_at) VALUES (?, ?, ?, ?)",
                        [migration.version, migration.name, appVersion, Self.format(Date())])
                try execute("PRAGMA user_version = \(migration.version)")
                try execute("COMMIT")
            } catch {
                try? execute("ROLLBACK")
                throw HistoryStoreError.migration(
                    version: migration.version, name: migration.name,
                    message: { if case .sqlite(let message) = error as? HistoryStoreError { message } else { error.localizedDescription } }())
            }
            newMigrations.append(migration)
        }
        try run("INSERT OR IGNORE INTO app_info (key, value) VALUES ('created_with_app_version', ?)", [appVersion])
        try run("INSERT OR REPLACE INTO app_info (key, value) VALUES ('last_opened_app_version', ?)", [appVersion])
    }

    private func tableExists(_ name: String) throws -> Bool {
        let statement = try prepare("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?", [name])
        defer { sqlite3_finalize(statement) }
        return sqlite3_step(statement) == SQLITE_ROW
    }

    /// The value of `PRAGMA user_version`.
    public func schemaVersion() throws -> Int {
        let statement = try prepare("PRAGMA user_version", [])
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { throw lastError() }
        return Int(sqlite3_column_int64(statement, 0))
    }

    /// The migration log, oldest first.
    public func appliedMigrations() throws -> [AppliedMigration] {
        let statement = try prepare("SELECT version, name, app_version, applied_at FROM schema_migrations ORDER BY version", [])
        defer { sqlite3_finalize(statement) }
        var result: [AppliedMigration] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            result.append(AppliedMigration(
                version: Int(sqlite3_column_int64(statement, 0)),
                name: Self.text(statement, 1),
                appVersion: Self.text(statement, 2),
                appliedAt: Self.parse(Self.text(statement, 3))))
        }
        return result
    }

    /// A value of the `app_info` table, for example "created_with_app_version".
    public func appInfo(_ key: String) throws -> String? {
        let statement = try prepare("SELECT value FROM app_info WHERE key = ?", [key])
        defer { sqlite3_finalize(statement) }
        return sqlite3_step(statement) == SQLITE_ROW ? Self.text(statement, 0) : nil
    }

    /// Renames the database file (and its -wal, -shm and -journal files, if they exist) to
    /// `history-<timestamp>.sqlite` in the same folder, so that a new database can start there.
    /// Close every store of this file first. Returns the new URL of the old database,
    /// or nil if there was no file.
    @discardableResult
    public static func moveAside(_ url: URL, date: Date = Date()) throws -> URL? {
        let files = FileManager.default
        guard files.fileExists(atPath: url.path) else { return nil }
        let stamp = date.formatted(.iso8601.year().month().day().dateSeparator(.dash)
            .time(includingFractionalSeconds: false).timeSeparator(.omitted))
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension.isEmpty ? "sqlite" : url.pathExtension
        let backup = url.deletingLastPathComponent().appendingPathComponent("\(base)-\(stamp).\(ext)")
        try files.moveItem(at: url, to: backup)
        for suffix in ["-wal", "-shm", "-journal"] {
            let side = URL(fileURLWithPath: url.path + suffix)
            if files.fileExists(atPath: side.path) {
                try files.moveItem(at: side, to: URL(fileURLWithPath: backup.path + suffix))
            }
        }
        return backup
    }

    deinit {
        sqlite3_close(db)
    }

    /// The standard location: ~/Library/Application Support/Gramma/history.sqlite
    public static var defaultURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Gramma/history.sqlite")
    }

    /// Saves an entry and returns its new ID.
    @discardableResult
    public func insert(_ entry: HistoryEntry) throws -> Int64 {
        try run("""
            INSERT INTO checks (created_at, mode, language, model, original, corrected, edit_count,
                                explanations, tokens_per_second, seconds)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            [Self.format(entry.date), entry.mode, entry.language, entry.model, entry.original, entry.corrected,
             entry.editCount, entry.explanations, entry.tokensPerSecond, entry.seconds])
        return sqlite3_last_insert_rowid(db)
    }

    public func setExplanations(_ explanations: String, for id: Int64) throws {
        try run("UPDATE checks SET explanations = ? WHERE id = ?", [explanations, id])
    }

    public func delete(id: Int64) throws {
        try run("DELETE FROM checks WHERE id = ?", [id])
    }

    public func deleteAll() throws {
        try run("DELETE FROM checks", [])
    }

    /// Newest first. `search` matches the original or the corrected text, without case or accents.
    public func entries(search: String = "", limit: Int = 500) throws -> [HistoryEntry] {
        var sql = """
            SELECT id, created_at, mode, model, original, corrected, edit_count,
                   explanations, tokens_per_second, seconds, language
            FROM checks
            """
        var values: [Any] = []
        if !search.isEmpty {
            // instr, not LIKE: % and _ in the search are plain characters.
            sql += " WHERE instr(gramma_fold(original), ?) > 0 OR instr(gramma_fold(corrected), ?) > 0"
            let folded = Self.fold(search)
            values += [folded, folded]
        }
        sql += " ORDER BY id DESC LIMIT ?"
        values.append(limit)

        let statement = try prepare(sql, values)
        defer { sqlite3_finalize(statement) }
        var result: [HistoryEntry] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            func text(_ column: Int32) -> String { Self.text(statement, column) }
            result.append(HistoryEntry(
                id: sqlite3_column_int64(statement, 0),
                date: Self.parse(text(1)),
                mode: text(2),
                language: text(10),
                model: text(3),
                original: text(4),
                corrected: text(5),
                editCount: Int(sqlite3_column_int64(statement, 6)),
                explanations: text(7),
                tokensPerSecond: sqlite3_column_double(statement, 8),
                seconds: sqlite3_column_double(statement, 9)
            ))
        }
        return result
    }

    // MARK: - SQLite helpers

    private func execute(_ sql: String) throws {
        var error: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &error) != SQLITE_OK {
            let message = error.map { String(cString: $0) } ?? "unknown error"
            sqlite3_free(error)
            throw HistoryStoreError.sqlite(message)
        }
    }

    private func run(_ sql: String, _ values: [Any]) throws {
        let statement = try prepare(sql, values)
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_DONE else { throw lastError() }
    }

    private func prepare(_ sql: String, _ values: [Any]) throws -> OpaquePointer? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw lastError() }
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            switch value {
            case let value as String: sqlite3_bind_text(statement, index, value, -1, Self.transient)
            case let value as Int: sqlite3_bind_int64(statement, index, Int64(value))
            case let value as Int64: sqlite3_bind_int64(statement, index, value)
            case let value as Double: sqlite3_bind_double(statement, index, value)
            default: sqlite3_bind_null(statement, index)
            }
        }
        return statement
    }

    private func lastError() -> HistoryStoreError {
        .sqlite(String(cString: sqlite3_errmsg(db)))
    }

    /// Text for search: no case, no accents, so "arbol" finds "Árbol" and "ПРИВЕТ" finds "привет".
    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    private static func text(_ statement: OpaquePointer?, _ column: Int32) -> String {
        sqlite3_column_text(statement, column).map { String(cString: $0) } ?? ""
    }

    private static func format(_ date: Date) -> String {
        date.formatted(.iso8601)
    }

    private static func parse(_ text: String) -> Date {
        (try? Date(text, strategy: .iso8601)) ?? Date(timeIntervalSince1970: 0)
    }
}
