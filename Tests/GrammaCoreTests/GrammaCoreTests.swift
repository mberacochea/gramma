import Foundation
import SQLite3
import Testing
@testable import GrammaCore

@Suite struct TextDiffTests {
    @Test func identicalTextHasOneSamePiece() {
        #expect(TextDiff.diff(from: "Hello world.", to: "Hello world.") == [.same("Hello world.")])
    }

    @Test func changedWordsBecomeEdits() {
        let pieces = TextDiff.diff(from: "We buyed three apple.", to: "We bought three apples.")
        #expect(pieces == [
            .same("We "),
            .change(Edit(original: "buyed ", replacement: "bought ")),
            .same("three "),
            .change(Edit(original: "apple.", replacement: "apples.")),
        ])
    }

    @Test func insertionHasEmptyOriginal() {
        let pieces = TextDiff.diff(from: "I went store.", to: "I went to the store.")
        #expect(TextDiff.edits(in: pieces) == [Edit(original: "", replacement: "to the ")])
    }

    @Test func tokensKeepAllCharacters() {
        let text = "  Leading space,\n\nnew  paragraph. "
        #expect(TextDiff.tokens(text).joined() == text)
    }

    @Test func emptyInput() {
        #expect(TextDiff.diff(from: "", to: "Hi") == [.change(Edit(original: "", replacement: "Hi"))])
    }

    @Test func textAppliesChosenEdits() {
        let old = "Me goes home and buyed food."
        let new = "I go home and bought food."
        let pieces = TextDiff.diff(from: old, to: new)
        #expect(TextDiff.text(from: pieces) { _ in false } == old)
        #expect(TextDiff.text(from: pieces) { _ in true } == new)
        #expect(TextDiff.text(from: pieces) { $0 == 1 } == "Me goes home and bought food.")
    }

    @Test func trimmedEditDropsWhitespace() {
        #expect(Edit(original: "buyed ", replacement: "bought\n").trimmed == Edit(original: "buyed", replacement: "bought"))
    }
}

@Suite struct PromptsTests {
    @Test func languagePrompts() {
        #expect(Language.default == .englishUK)
        let british = Prompts.correctionSystem(.grammar)
        #expect(british.contains("British English") && british.contains("colour"))
        let uruguay = Prompts.correctionSystem(.grammar, language: .spanishUruguay)
        #expect(uruguay.contains("Uruguay") && uruguay.contains("voseo") && uruguay.contains("ómnibus"))
        #expect(Prompts.explanationSystem(language: .spanishUruguay).contains("Write the explanations in Spanish"))
        #expect(Language.allCases.count == 12)
        #expect(Language.allCases.prefix(2) == [.englishUK, .spanishUruguay])
        #expect(Prompts.correctionSystem(.grammar, language: .englishUS).contains("American spelling"))
        #expect(Prompts.correctionSystem(.grammar, language: .germanGermany).contains("Straße"))
        #expect(Prompts.explanationSystem(language: .italianItaly).contains("Write the explanations in Italian"))
        for language in Language.allCases {
            #expect(Prompts.correctionSystem(.clarity, language: language).contains(language.example.reply))
        }
    }

    @Test func cleanKeepsInputWhitespace() {
        #expect(Prompts.cleanCorrection("Fixed text.", input: "\n  bad text. \n") == "\n  Fixed text. \n")
    }

    @Test func cleanRemovesTagsAndThinking() {
        let output = "<think>\nhmm\n</think>\n\n<text>\nIt's fine.\n</text>"
        #expect(Prompts.cleanCorrection(output, input: "Its fine.") == "It's fine.")
    }

    @Test func emptyOutputKeepsInput() {
        #expect(Prompts.cleanCorrection("  ", input: "Text.") == "Text.")
    }

    @Test func parsesNumberedExplanations() {
        let output = "1. Use the past tense.\n2) Plural noun after three.\nnoise\n3: Contraction of it is.\n4."
        #expect(Prompts.parseExplanations(output) == [
            1: "Use the past tense.",
            2: "Plural noun after three.",
            3: "Contraction of it is.",
        ])
    }

    @Test func parseDropsEchoedCorrection() {
        let output = "1. \"Its\" → \"It's\": Contraction of it is."
        #expect(Prompts.parseExplanations(output) == [1: "Contraction of it is."])
    }

    @Test func explanationListDescribesEdits() {
        let user = Prompts.explanationUser(text: "t", edits: [
            Edit(original: "goes ", replacement: "went "),
            Edit(original: "", replacement: "the "),
            Edit(original: "very ", replacement: ""),
        ])
        #expect(user.contains("1. \"goes\" → \"went\""))
        #expect(user.contains("2. add \"the\""))
        #expect(user.contains("3. remove \"very\""))
    }
}

@Suite struct GenerationStatsTests {
    @Test func modelNames() {
        #expect(modelDisplayName("mlx-community/Qwen3-4B-4bit") == "Qwen3 4B · 4-bit")
        #expect(modelDisplayName("mlx-community/gemma-3-1b-it-qat-8bit") == "gemma 3 1b it qat · 8-bit")
        #expect(modelDisplayName("local") == "local")
    }

    @Test func speedText() {
        #expect(GenerationStats(tokensPerSecond: 86.4).speedText == "86 tok/s")
        #expect(GenerationStats().speedText == "– tok/s")
        #expect(GenerationStats(tokens: 152, seconds: 1.94).summaryText == "152 tokens · 1.9 s")
    }
}

@Suite struct HistoryStoreTests {
    func tempURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("gramma-test-\(UUID().uuidString)/history.sqlite")
    }

    func makeStore() throws -> HistoryStore {
        try HistoryStore(url: tempURL())
    }

    /// Runs SQL on a file without HistoryStore, to make old or odd databases.
    func sqlite(_ url: URL, _ sql: String) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var db: OpaquePointer?
        guard sqlite3_open(url.path, &db) == SQLITE_OK else { throw HistoryStoreError.sqlite("open") }
        defer { sqlite3_close(db) }
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            throw HistoryStoreError.sqlite(String(cString: sqlite3_errmsg(db)))
        }
    }

    @Test func insertAndReadNewestFirst() throws {
        let store = try makeStore()
        let first = try store.insert(HistoryEntry(mode: "grammar", model: "m", original: "Its ok.", corrected: "It's OK.", editCount: 2))
        let second = try store.insert(HistoryEntry(mode: "clarity", model: "m", original: "Me went.", corrected: "I went.", editCount: 1, tokensPerSecond: 85.5, seconds: 0.7))
        let entries = try store.entries()
        #expect(entries.map(\.id) == [second, first])
        #expect(entries[0].original == "Me went.")
        #expect(entries[0].tokensPerSecond == 85.5)
        #expect(abs(entries[0].date.timeIntervalSinceNow) < 60)
    }

    @Test func searchUpdateAndDelete() throws {
        let store = try makeStore()
        let id = try store.insert(HistoryEntry(mode: "grammar", model: "m", original: "apple pie", corrected: "Apple pie.", editCount: 2))
        try store.insert(HistoryEntry(mode: "grammar", model: "m", original: "banana", corrected: "Banana.", editCount: 2))
        #expect(try store.entries(search: "APPLE").map(\.id) == [id])

        try store.setExplanations("a → A: capital", for: id)
        #expect(try store.entries(search: "apple").first?.explanations == "a → A: capital")

        try store.delete(id: id)
        #expect(try store.entries().count == 1)
        try store.deleteAll()
        #expect(try store.entries().isEmpty)
    }

    @Test func searchIgnoresCaseAndAccentsInAllLetters() throws {
        let store = try makeStore()
        let spanish = try store.insert(HistoryEntry(mode: "grammar", model: "m", original: "El árbol creció.", corrected: "x", editCount: 0))
        let russian = try store.insert(HistoryEntry(mode: "grammar", model: "m", original: "Привет, ёлка!", corrected: "x", editCount: 0))
        let percent = try store.insert(HistoryEntry(mode: "grammar", model: "m", original: "50% off", corrected: "x", editCount: 0))
        #expect(try store.entries(search: "ÁRBOL").map(\.id) == [spanish])
        #expect(try store.entries(search: "arbol").map(\.id) == [spanish])
        #expect(try store.entries(search: "ПРИВЕТ").map(\.id) == [russian])
        #expect(try store.entries(search: "елка").map(\.id) == [russian])
        #expect(try store.entries(search: "%").map(\.id) == [percent])
        #expect(try store.entries(search: "_").isEmpty)
    }

    @Test func languageIsSaved() throws {
        let store = try makeStore()
        try store.insert(HistoryEntry(mode: "grammar", language: "es-UY", model: "m", original: "a", corrected: "b", editCount: 1))
        #expect(try store.entries().first?.language == "es-UY")
    }

    @Test func newDatabaseRecordsMigrationsAndAppVersion() throws {
        let url = tempURL()
        let store = try HistoryStore(url: url, appVersion: "1.2.3")
        #expect(try store.schemaVersion() == HistoryMigration.latestVersion)
        #expect(store.newMigrations.map(\.version) == HistoryMigration.all.map(\.version))
        #expect(try store.appliedMigrations().map(\.appVersion) == HistoryMigration.all.map { _ in "1.2.3" })
        #expect(try store.appInfo("created_with_app_version") == "1.2.3")

        let reopened = try HistoryStore(url: url, appVersion: "1.3.0")
        #expect(reopened.newMigrations.isEmpty)
        #expect(try reopened.appInfo("created_with_app_version") == "1.2.3")
        #expect(try reopened.appInfo("last_opened_app_version") == "1.3.0")
    }

    /// A file from before the migrations: a `checks` table, no `language`, user_version 0.
    @Test func upgradesUnversionedDatabase() throws {
        let url = tempURL()
        try sqlite(url, """
            CREATE TABLE checks (
                id INTEGER PRIMARY KEY AUTOINCREMENT, created_at TEXT NOT NULL, mode TEXT NOT NULL,
                model TEXT NOT NULL, original TEXT NOT NULL, corrected TEXT NOT NULL,
                edit_count INTEGER NOT NULL, explanations TEXT NOT NULL DEFAULT '',
                tokens_per_second REAL NOT NULL DEFAULT 0, seconds REAL NOT NULL DEFAULT 0);
            INSERT INTO checks (created_at, mode, model, original, corrected, edit_count)
            VALUES ('2026-11-27T10:00:00Z', 'grammar', 'm', 'Its ok.', 'It''s OK.', 2);
            """)
        let store = try HistoryStore(url: url, appVersion: "0.2.0")
        #expect(try store.schemaVersion() == HistoryMigration.latestVersion)
        let old = try #require(try store.entries().first)
        #expect(old.original == "Its ok." && old.language == "")
        #expect(try store.appInfo("created_with_app_version") == "unknown")
        #expect(try store.appliedMigrations().map(\.appVersion) == ["0.2.0", "0.2.0"])
    }

    @Test func refusesNewerSchema() throws {
        let url = tempURL()
        try sqlite(url, "PRAGMA user_version = 99;")
        #expect(throws: HistoryStoreError.self) { try HistoryStore(url: url) }
    }

    @Test func brokenFileFailsThenMoveAsideStartsNewDatabase() throws {
        let url = tempURL()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not a database, just some text that is long enough".utf8).write(to: url)
        #expect(throws: HistoryStoreError.self) { try HistoryStore(url: url) }

        let date = try Date("2026-12-02T10:15:30Z", strategy: .iso8601)
        let backup = try #require(try HistoryStore.moveAside(url, date: date))
        #expect(backup.lastPathComponent == "history-2026-12-02T101530.sqlite")
        #expect(FileManager.default.fileExists(atPath: backup.path))
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(try HistoryStore(url: url).entries().isEmpty)
        #expect(try HistoryStore.moveAside(tempURL()) == nil)
    }

    @Test func quotesInTextAreSafe() throws {
        let store = try makeStore()
        try store.insert(HistoryEntry(mode: "grammar", model: "m", original: "it's \"quoted\"; DROP TABLE checks;--", corrected: "x", editCount: 1))
        #expect(try store.entries().first?.original == "it's \"quoted\"; DROP TABLE checks;--")
    }
}

@Suite struct HistoryChangesTests {
    @Test func explanationTextRoundTrip() {
        let changes = [
            (edit: Edit(original: "Its", replacement: "It's"), reason: "Contraction: it is."),
            (edit: Edit(original: "", replacement: "the"), reason: "Add an article."),
            (edit: Edit(original: "very", replacement: ""), reason: ""),
        ]
        let entry = HistoryEntry(mode: "grammar", model: "m", original: "", corrected: "", editCount: 3,
                                 explanations: HistoryEntry.explanationText(changes))
        let parsed = entry.changes
        #expect(parsed.map(\.edit) == changes.map(\.edit))
        #expect(parsed.map(\.reason) == changes.map(\.reason))
    }
}
