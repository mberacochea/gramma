import Foundation
import GrammaCore
import GrammaEngine
import Observation
import OSLog

let log = Logger(subsystem: "local.gramma.app", category: "app")

/// The text that the user edits and the latest correction from the model.
@MainActor
@Observable
final class Checker {
    enum Phase: Equatable {
        case idle
        case correcting
        case explaining
    }

    var text = ""
    var mode: CheckMode = CheckMode(rawValue: UserDefaults.standard.string(forKey: "mode") ?? "") ?? .clarity {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: "mode") }
    }
    var language: Language = Language(rawValue: UserDefaults.standard.string(forKey: "language") ?? "") ?? .default {
        didSet { UserDefaults.standard.set(language.rawValue, forKey: "language") }
    }
    private(set) var phase: Phase = .idle
    /// The corrected text while the model writes it.
    private(set) var partial = ""
    private(set) var corrected: String?
    private(set) var errorMessage: String?
    /// Explanations by edit (trimmed).
    private(set) var reasons: [Edit: String] = [:]
    /// Speed of the correction and the explanation replies. Live while they run.
    private(set) var correctionStats: GenerationStats?
    private(set) var explanationStats: GenerationStats?
    /// The text sent to the model in the running check.
    private var input = ""
    /// The text as it was at the last check, after the edits the user applied.
    private var checkedText = ""
    /// The edits of the last check, in order. Used for the explanation progress.
    private var checkedEdits: [Edit] = []
    private var task: Task<Void, Never>?
    private var checkID = 0
    /// Where checks are saved. Set by the app.
    var history: History?

    var isStale: Bool { corrected != nil && text != checkedText }
    var isBusy: Bool { phase != .idle }

    var pieces: [DiffPiece] {
        guard let corrected else { return [] }
        return TextDiff.diff(from: text, to: corrected)
    }

    /// From 0 to 1. The corrected text is about as long as the input.
    var correctionProgress: Double {
        guard !input.isEmpty else { return 0 }
        return min(Double(partial.count) / Double(input.count), 0.99)
    }

    var explainedCount: Int { checkedEdits.filter { reasons[$0.trimmed] != nil }.count }
    var checkedEditCount: Int { checkedEdits.count }

    func check(with models: ModelStore) {
        guard let engine = models.engine, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let modelID = models.modelID
        let mode = mode
        let language = language
        task?.cancel()
        checkID += 1
        let id = checkID
        let input = text
        self.input = input
        phase = .correcting
        partial = ""
        errorMessage = nil
        correctionStats = GenerationStats()
        explanationStats = nil

        task = Task {
            do {
                let (result, stats) = try await engine.correct(input, mode: mode, language: language) { partial, stats in
                    Task { @MainActor in
                        guard self.checkID == id, self.phase == .correcting else { return }
                        self.partial = partial
                        self.correctionStats = stats
                    }
                }
                try Task.checkCancellation()
                corrected = result
                correctionStats = stats
                checkedText = input
                reasons = [:]

                let edits = TextDiff.edits(in: TextDiff.diff(from: input, to: result))
                checkedEdits = edits
                log.info("Corrected \(input.count) characters in \(stats.seconds, format: .fixed(precision: 2)) s at \(stats.tokensPerSecond, format: .fixed(precision: 0)) tok/s: \(edits.count) edits")
                let historyID = history?.add(HistoryEntry(
                    mode: mode.rawValue, language: language.rawValue, model: modelID, original: input, corrected: result,
                    editCount: edits.count, tokensPerSecond: stats.tokensPerSecond, seconds: stats.seconds))
                guard !edits.isEmpty else {
                    phase = .idle
                    return
                }

                phase = .explaining
                explanationStats = GenerationStats()
                let (found, explainStats) = try await engine.explain(edits, in: input, language: language) { found, stats in
                    Task { @MainActor in
                        guard self.checkID == id, self.phase == .explaining else { return }
                        self.store(found, for: edits)
                        self.explanationStats = stats
                    }
                }
                try Task.checkCancellation()
                store(found, for: edits)
                explanationStats = explainStats
                if let historyID {
                    let changes = edits.enumerated().map { (edit: $1.trimmed, reason: found[$0] ?? "") }
                    history?.setExplanations(HistoryEntry.explanationText(changes), for: historyID)
                }
                log.info("Explained \(found.count) of \(edits.count) edits in \(explainStats.seconds, format: .fixed(precision: 2)) s at \(explainStats.tokensPerSecond, format: .fixed(precision: 0)) tok/s")
            } catch is CancellationError {
                return
            } catch {
                log.error("Check failed: \(error.localizedDescription)")
                if checkID == id { errorMessage = error.localizedDescription }
            }
            if checkID == id { phase = .idle }
        }
    }

    func cancel() {
        task?.cancel()
        checkID += 1
        if phase == .correcting { correctionStats = nil }
        phase = .idle
    }

    /// Shows a saved check in the editor.
    func open(_ entry: HistoryEntry) {
        cancel()
        text = entry.original
        input = entry.original
        corrected = entry.corrected
        checkedText = entry.original
        checkedEdits = TextDiff.edits(in: TextDiff.diff(from: entry.original, to: entry.corrected))
        reasons = [:]
        for (edit, reason) in entry.changes where !reason.isEmpty {
            reasons[edit] = reason
        }
        correctionStats = GenerationStats(tokensPerSecond: entry.tokensPerSecond, seconds: entry.seconds, isFinal: true)
        explanationStats = nil
        errorMessage = nil
    }

    func acceptAll() {
        guard let corrected else { return }
        text = corrected
        checkedText = text
    }

    /// Puts the n-th edit into the user's text.
    func apply(_ index: Int) {
        let wasCurrent = !isStale
        text = TextDiff.text(from: pieces) { $0 == index }
        if wasCurrent { checkedText = text }
    }

    /// Takes the n-th edit out of the suggestion.
    func ignore(_ index: Int) {
        corrected = TextDiff.text(from: pieces) { $0 != index }
    }

    private func store(_ found: [Int: String], for edits: [Edit]) {
        for (index, reason) in found where edits.indices.contains(index) {
            reasons[edits[index].trimmed] = reason
        }
    }

    #if DEBUG
    /// Sets a state without a model, for layout snapshots.
    func preview(
        text: String, corrected: String?, partial: String = "", phase: Phase = .idle,
        reasons: [Edit: String] = [:], correctionStats: GenerationStats? = nil,
        explanationStats: GenerationStats? = nil, checkedText: String? = nil
    ) {
        self.text = text
        self.input = text
        self.corrected = corrected
        self.partial = partial
        self.phase = phase
        self.reasons = reasons
        self.correctionStats = correctionStats
        self.explanationStats = explanationStats
        self.checkedText = checkedText ?? text
        self.checkedEdits = corrected.map { TextDiff.edits(in: TextDiff.diff(from: text, to: $0)) } ?? []
        self.errorMessage = nil
    }
    #endif
}
