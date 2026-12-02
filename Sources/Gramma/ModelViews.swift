import AppKit
import GrammaEngine
import SwiftUI

/// App actions that views outside the app delegate can call. The app delegate sets them at launch.
@MainActor
enum AppActions {
    static var showSettings: (SettingsTab) -> Void = { _ in }
}

/// The model list for menus: a check mark on the model in use, and the download size of the others.
struct ModelMenuItems: View {
    @Environment(ModelStore.self) private var models

    var body: some View {
        ForEach(models.choices) { info in
            Toggle(isOn: Binding(get: { models.isActive(info.id) }, set: { _ in models.load(modelID: info.id) })) {
                Text(title(info))
            }
        }
        if models.state.isBusy {
            Divider()
            Button("Stop Download") { models.cancelLoad() }
                .disabled(!isDownloading)
        }
        Divider()
        Button("Manage Models…") { AppActions.showSettings(.models) }
    }

    private var isDownloading: Bool {
        if case .downloading = models.state { true } else { false }
    }

    private func title(_ info: ModelInfo) -> String {
        if info.id == models.loadingID {
            switch models.state {
            case .downloading(let fraction): return "\(info.name) — downloading \(Int(fraction * 100))%"
            case .loading: return "\(info.name) — loading…"
            case .failed: return "\(info.name) — did not load"
            default: break
            }
        }
        if models.isDownloaded(info.id) || info.size == 0 { return info.name }
        return "\(info.name) — download \(info.size.formatted(.number.precision(.fractionLength(1)))) GB"
    }
}

/// The Models tab of Settings.
struct ModelSettings: View {
    @Environment(ModelStore.self) private var models
    @State private var customID = ""

    var body: some View {
        Form {
            Section {
                ForEach(models.choices) { ModelRow(info: $0) }
            } header: {
                Text("Model")
            } footer: {
                Text("All models run on this Mac, on the GPU. Gramma downloads a model one time, when you first use it. The Model Test tab tells how the test scores were calculated.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if case .failed(let message) = models.state, let id = models.loadingID {
                Section {
                    Label("\(models.name(of: id)) did not load: \(message)", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }
            }

            Section("Other Model") {
                HStack {
                    TextField("Hugging Face ID", text: $customID, prompt: Text("mlx-community/…"))
                        .labelsHidden()
                        .onSubmit { useCustom() }
                    Button("Use") { useCustom() }
                        .disabled(customID.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Text("Any MLX chat model from Hugging Face, for example mlx-community/Qwen3-14B-4bit.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Storage") {
                LabeledContent("Downloaded models",
                               value: ByteCountFormatter.string(fromByteCount: models.downloadedBytes, countStyle: .file))
                HStack {
                    Text(ModelFiles.cacheURL.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([ModelFiles.cacheURL])
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func useCustom() {
        let id = customID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return }
        models.load(modelID: id)
        customID = ""
    }
}

private struct ModelRow: View {
    @Environment(ModelStore.self) private var models
    var info: ModelInfo

    var body: some View {
        let inUse = info.id == models.modelID && models.hasModel
        let downloaded = models.isDownloaded(info.id)

        HStack(spacing: 10) {
            Image(systemName: inUse ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(inUse ? Color.accentColor : Color.secondary.opacity(0.5))

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(info.name).fontWeight(.medium)
                    if ModelFiles.isBundled(info.id) { Tag("Built in") }
                    if info.id == ModelInfo.recommendedID { Tag("Recommended", color: .accentColor) }
                }
                Text(info.note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(details(downloaded: downloaded))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }

            Spacer(minLength: 8)
            trailing(inUse: inUse, downloaded: downloaded)
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder private func trailing(inUse: Bool, downloaded: Bool) -> some View {
        if info.id == models.loadingID, models.state.isBusy {
            HStack(spacing: 8) {
                if case .downloading(let fraction) = models.state {
                    ProgressView(value: fraction).frame(width: 70)
                    Text("\(Int(fraction * 100))%").monospacedDigit().foregroundStyle(.secondary)
                    Button("Stop") { models.cancelLoad() }
                } else {
                    ProgressView().controlSize(.small)
                    Text("Loading…").foregroundStyle(.secondary)
                }
            }
        } else {
            HStack(spacing: 8) {
                if downloaded, !inUse, !ModelFiles.isBundled(info.id) {
                    Button("Delete", systemImage: "trash") { models.confirmAndDelete(info.id) }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .help("Delete the downloaded files")
                }
                if inUse {
                    Text("In Use").foregroundStyle(.secondary)
                } else {
                    Button(downloaded ? "Use" : "Download") { models.load(modelID: info.id) }
                        .help(downloaded ? "Use this model" : "Download and use this model")
                }
            }
        }
    }

    private func details(downloaded: Bool) -> String {
        if ModelFiles.isBundled(info.id) { return info.id + " · inside the app" }
        let size = downloaded
            ? ByteCountFormatter.string(fromByteCount: ModelFiles.bytes(info.id), countStyle: .file) + " on disk"
            : info.size > 0 ? "\(info.size.formatted(.number.precision(.fractionLength(1)))) GB download" : "not downloaded"
        return "\(info.id) · \(size)"
    }
}

private struct Tag: View {
    var text: String
    var color: Color = .secondary

    init(_ text: String, color: Color = .secondary) {
        self.text = text
        self.color = color
    }

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(color.opacity(0.12), in: Capsule())
    }
}
