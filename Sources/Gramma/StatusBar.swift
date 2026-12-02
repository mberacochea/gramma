import GrammaCore
import SwiftUI

/// The bar at the bottom of the window: the model, what the app does now, and the speed.
struct StatusBar: View {
    @Environment(ModelStore.self) private var models
    @Environment(Checker.self) private var checker

    var body: some View {
        HStack(spacing: 12) {
            ModelLabel()
            Divider().frame(height: 14)
            Activity()
            Spacer(minLength: 8)
            Speed()
        }
        .font(.caption)
        .padding(.horizontal, 12)
        .frame(height: 28)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}

private struct ModelLabel: View {
    @Environment(ModelStore.self) private var models

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Menu {
                ModelMenuItems()
            } label: {
                Text(models.modelName)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .foregroundStyle(.secondary)
        }
        .help(help)
    }

    private var color: Color {
        switch models.state {
        case .ready: .green
        case .downloading, .loading: models.hasModel ? .green : .orange
        case .failed: .red
        case .notLoaded: .gray
        }
    }

    private var help: String {
        let source = models.isBundled ? "built into the app" : "from Hugging Face"
        return "\(models.modelID), \(source). Runs on the GPU with MLX. Click to change the model."
    }
}

/// What the app does now, with a progress bar when the progress is known.
private struct Activity: View {
    @Environment(ModelStore.self) private var models
    @Environment(Checker.self) private var checker

    var body: some View {
        HStack(spacing: 8) {
            switch (models.state, checker.phase) {
            case (_, .correcting):
                ProgressView(value: checker.correctionProgress).frame(width: 90)
                Text("Step 1 of 2: correcting… \(Int(checker.correctionProgress * 100))%")
            case (_, .explaining):
                ProgressView(value: Double(checker.explainedCount), total: Double(max(checker.checkedEditCount, 1)))
                    .frame(width: 90)
                Text("Step 2 of 2: explaining \(checker.explainedCount) of \(checker.checkedEditCount)")
            case (.downloading(let fraction), _):
                ProgressView(value: fraction).frame(width: 90)
                Text("Downloading \(loadingName)… \(Int(fraction * 100))%")
                Button("Stop") { models.cancelLoad() }
                    .buttonStyle(.link)
                    .help("Stop the download")
            case (.loading, _):
                ProgressView().controlSize(.mini)
                Text("Loading \(loadingName)…")
            case (.failed(let message), _):
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                Text("\(loadingName) did not load").help(message)
            case (.ready, .idle) where checker.corrected != nil:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text("Done")
            case (.ready, .idle):
                Text("Ready")
            default:
                Text("No model")
            }
        }
        .foregroundStyle(.secondary)
    }

    private var loadingName: String { models.loadingID.map(models.name(of:)) ?? "the model" }
}

/// Speed of the running reply, or of the last check.
private struct Speed: View {
    @Environment(Checker.self) private var checker

    var body: some View {
        HStack(spacing: 6) {
            switch checker.phase {
            case .correcting:
                if let stats = checker.correctionStats { live(stats) }
            case .explaining:
                if let stats = checker.explanationStats { live(stats) }
            case .idle:
                if let correct = checker.correctionStats, correct.isFinal {
                    speed(correct.tokensPerSecond)
                    separator
                    Text("correct \(seconds(correct))").help(details("Correction", correct))
                    if let explain = checker.explanationStats, explain.isFinal, explain.tokens > 0 {
                        separator
                        Text("explain \(seconds(explain))").help(details("Explanations", explain))
                    }
                }
            }
        }
        .monospacedDigit()
        .foregroundStyle(.secondary)
    }

    private func live(_ stats: GenerationStats) -> some View {
        HStack(spacing: 6) {
            speed(stats.tokensPerSecond)
            separator
            Text("\(stats.tokens) tokens")
        }
        .help("Live estimate while the model writes")
    }

    private func speed(_ tokensPerSecond: Double) -> some View {
        Label(GenerationStats(tokensPerSecond: tokensPerSecond).speedText, systemImage: "bolt.fill")
            .labelStyle(.titleAndIcon)
            .foregroundStyle(.primary.opacity(0.75))
    }

    private var separator: some View { Text("·").foregroundStyle(.tertiary) }

    private func seconds(_ stats: GenerationStats) -> String { String(format: "%.1f s", stats.seconds) }

    private func details(_ name: String, _ stats: GenerationStats) -> String {
        "\(name): prompt \(stats.promptTokens) tokens at \(Int(stats.promptTokensPerSecond)) tok/s, "
            + "reply \(stats.tokens) tokens at \(stats.speedText), \(seconds(stats)) in total."
    }
}
