#if DEBUG
import AppKit
import GrammaCore
import SwiftUI

/// Renders the windows in sample states to PNG files, then quits. Debug builds only.
/// Run: GRAMMA_SNAPSHOTS=/some/folder build/DerivedData/Build/Products/Debug/Gramma
/// It uses a temporary history database, not the real one.
@MainActor
enum Snapshots {
    struct Scenario {
        var name: String
        var dark = false
        var window: WindowManager.Kind = .main
        var apply: (ModelStore, Checker) -> Void = { _, _ in }
    }

    static let text = "Yesterday me and my freind goes to the new library. Their was alot of people their, and we couldnt find a place to sit for almost a hour. The building have three floor."
    static let corrected = "Yesterday, my friend and I went to the new library. There were a lot of people there, and we couldn't find a place to sit for almost an hour. The building has three floors."
    /// One reason per edit of `text` → `corrected`, in order.
    static let reasons = [
        "Put a comma after an introductory word.",
        "\"Friend\" is spelled with \"ie\"; put yourself last and use the past tense.",
        "\"There were\" introduces plural people; \"a lot\" is two words.",
        "\"There\" points to a place; \"their\" shows ownership.",
        "A contraction needs an apostrophe.",
        "Use \"an\" before a vowel sound.",
        "Use \"has\" with a singular subject.",
        "Use the plural after \"three\".",
    ]
    static let model = "mlx-community/Qwen3-4B-4bit"
    static let correctionDone = GenerationStats(promptTokens: 412, promptTokensPerSecond: 1830, tokens: 41, tokensPerSecond: 87, seconds: 0.71, isFinal: true)
    static let explanationDone = GenerationStats(promptTokens: 377, promptTokensPerSecond: 1790, tokens: 196, tokensPerSecond: 89, seconds: 2.42, isFinal: true)

    static func reasonMap(count: Int) -> [Edit: String] {
        let edits = TextDiff.edits(in: TextDiff.diff(from: text, to: corrected))
        var map: [Edit: String] = [:]
        for (index, edit) in edits.prefix(count).enumerated() where index < reasons.count {
            map[edit.trimmed] = reasons[index]
        }
        return map
    }

    static let scenarios: [Scenario] = [
        Scenario(name: "1-empty") { models, checker in
            models.preview(.ready, modelID: model)
            checker.preview(text: "", corrected: nil)
        },
        Scenario(name: "2-downloading") { models, checker in
            models.preview(.downloading(0.42), modelID: "", loadingID: model)
            checker.preview(text: text, corrected: nil)
        },
        Scenario(name: "3-correcting") { models, checker in
            models.preview(.ready, modelID: model)
            checker.preview(
                text: text, corrected: nil, partial: String(corrected.prefix(95)), phase: .correcting,
                correctionStats: GenerationStats(tokens: 22, tokensPerSecond: 84, seconds: 0.45))
        },
        Scenario(name: "4-explaining") { models, checker in
            models.preview(.ready, modelID: model)
            checker.preview(
                text: text, corrected: corrected, phase: .explaining, reasons: reasonMap(count: 3),
                correctionStats: correctionDone,
                explanationStats: GenerationStats(tokens: 71, tokensPerSecond: 88, seconds: 1.1))
        },
        Scenario(name: "5-done") { models, checker in
            models.preview(.ready, modelID: model)
            checker.preview(
                text: text, corrected: corrected, reasons: reasonMap(count: 99),
                correctionStats: correctionDone, explanationStats: explanationDone)
        },
        Scenario(name: "6-done-dark", dark: true) { models, checker in
            models.preview(.ready, modelID: model)
            checker.preview(
                text: text, corrected: corrected, reasons: reasonMap(count: 99),
                correctionStats: correctionDone, explanationStats: explanationDone)
        },
        Scenario(name: "7-stale") { models, checker in
            models.preview(.ready, modelID: model)
            checker.preview(
                text: text + " It was fun.", corrected: corrected, reasons: reasonMap(count: 99),
                correctionStats: correctionDone, explanationStats: explanationDone, checkedText: text)
        },
        Scenario(name: "8-no-suggestions") { models, checker in
            models.preview(.ready, modelID: model)
            checker.preview(text: corrected, corrected: corrected, correctionStats: correctionDone)
        },
        Scenario(name: "9-history", window: .history),
        Scenario(name: "10-settings", window: .settings) { models, _ in
            UserDefaults.standard.set(SettingsTab.general.rawValue, forKey: "settingsTab")
            models.preview(.ready, modelID: model)
        },
        Scenario(name: "11-settings-models", window: .settings) { models, _ in
            UserDefaults.standard.set(SettingsTab.models.rawValue, forKey: "settingsTab")
            models.preview(.downloading(0.42), modelID: model, loadingID: "mlx-community/Qwen3-8B-4bit")
        },
        Scenario(name: "13-settings-test", window: .settings) { models, _ in
            UserDefaults.standard.set(SettingsTab.test.rawValue, forKey: "settingsTab")
            models.preview(.ready, modelID: model)
        },
        Scenario(name: "12-downloading-in-use") { models, checker in
            models.preview(.downloading(0.42), modelID: model, loadingID: "mlx-community/Qwen3-8B-4bit")
            checker.preview(
                text: text, corrected: corrected, reasons: reasonMap(count: 99),
                correctionStats: correctionDone, explanationStats: explanationDone)
        },
    ]

    static func run(to directory: URL, app: AppDelegate) async {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        fillHistory(app.history)
        for scenario in scenarios {
            NSApp.appearance = NSAppearance(named: scenario.dark ? .darkAqua : .aqua)
            scenario.apply(app.models, app.checker)
            app.windows.show(scenario.window)
            try? await Task.sleep(for: .milliseconds(900))
            guard let window = app.windows.window(scenario.window) else { continue }
            capture(window, to: directory.appendingPathComponent("\(scenario.name).png"))
            if scenario.window != .main { window.close() }
        }
        // Closing the last window must hide the Dock icon again.
        app.windows.window(.main)?.close()
        try? await Task.sleep(for: .milliseconds(300))
        log.info("Snapshots: policy after closing all windows: \(NSApp.activationPolicy() == .accessory ? "accessory" : "regular", privacy: .public)")
        NSApp.terminate(nil)
    }

    /// Adds sample checks to the history, which the app opens in a temporary folder for snapshots.
    private static func fillHistory(_ history: History) {
        let samples = [
            (text, corrected, 8, "clarity"),
            ("Its a nice day, wasnt it?", "It's a nice day, wasn't it?", 2, "grammar"),
            ("The datas shows that less people uses the app on weekend.", "The data show that fewer people use the app on weekends.", 4, "clarity"),
        ]
        for (original, fixed, count, mode) in samples.reversed() {
            if let id = history.add(HistoryEntry(mode: mode, model: model, original: original, corrected: fixed,
                                                editCount: count, tokensPerSecond: 86, seconds: 0.8)),
               original == text {
                let edits = TextDiff.edits(in: TextDiff.diff(from: original, to: fixed))
                let changes = edits.enumerated().map { (edit: $1.trimmed, reason: reasons[$0]) }
                history.setExplanations(HistoryEntry.explanationText(changes), for: id)
            }
        }
    }

    private static func capture(_ window: NSWindow, to url: URL) {
        guard let view = window.contentView?.superview else { return }
        let rect = view.bounds
        guard let rep = view.bitmapImageRepForCachingDisplay(in: rect) else { return }
        view.cacheDisplay(in: rect, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
#endif
