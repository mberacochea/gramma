import AppKit
import Foundation
import GrammaCore
import GrammaEngine
import Observation

/// Loads the MLX model, keeps it in memory, and manages the downloaded models.
@MainActor
@Observable
final class ModelStore {
    enum State: Equatable {
        case notLoaded
        case downloading(Double)
        case loading
        case ready
        case failed(String)

        var isBusy: Bool {
            switch self {
            case .downloading, .loading: true
            default: false
            }
        }
    }

    /// The state of the last load. While a new model downloads, the old `engine` still works.
    private(set) var state: State = .notLoaded
    private(set) var engine: GrammarEngine?
    /// The Hugging Face ID of the model in `engine`.
    private(set) var modelID = ""
    /// The model that downloads, loads, or failed to load.
    private(set) var loadingID: String?
    /// Increments when model files change on disk, so that views read them again.
    private(set) var filesVersion = 0
    private var loadTask: Task<Void, Never>?

    var modelName: String {
        let id = modelID.isEmpty ? loadingID ?? "" : modelID
        return id.isEmpty ? "No model" : name(of: id)
    }

    var isBundled: Bool { ModelFiles.isBundled(modelID) }

    /// True if a model can check text now.
    var hasModel: Bool { engine != nil || previewHasModel }
    private var previewHasModel = false

    /// The models in the menu: the bundled model, the catalog, and a custom model in use.
    var choices: [ModelInfo] {
        var list = ModelInfo.catalog
        if let bundled = GrammarEngine.bundledModelID, ModelInfo.named(bundled) == nil {
            list.insert(ModelInfo(id: bundled, name: modelDisplayName(bundled), size: 0, note: "Built into the app."), at: 0)
        }
        for id in [modelID, loadingID ?? ""] where !id.isEmpty && !list.contains(where: { $0.id == id }) {
            list.append(ModelInfo(id: id, name: modelDisplayName(id), size: 0, note: "Custom model from Hugging Face."))
        }
        return list
    }

    func name(of id: String) -> String { ModelInfo.named(id)?.name ?? modelDisplayName(id) }

    func isDownloaded(_ id: String) -> Bool {
        _ = filesVersion
        return ModelFiles.isDownloaded(id)
    }

    /// True if the model is in use, or downloads or loads now.
    func isActive(_ id: String) -> Bool {
        (id == modelID && hasModel && (loadingID == nil || !state.isBusy)) || (id == loadingID && state.isBusy)
    }

    /// Switches to a model. Downloads it first if it is not on this Mac.
    func load(modelID id: String) {
        let id = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, !isActive(id) else { return }
        // Back to the model in use while another one downloads: stop the download.
        if id == modelID, hasModel {
            cancelLoad()
            return
        }
        loadTask?.cancel()
        UserDefaults.standard.set(id, forKey: SettingsKey.modelID)
        loadingID = id
        let downloaded = ModelFiles.isDownloaded(id)
        if downloaded {
            // Free the old model before the new one loads, so the two are not in memory together.
            engine = nil
            state = .loading
        } else {
            state = .downloading(0)
        }
        log.info("Load model \(id, privacy: .public)\(downloaded ? "" : " (download)", privacy: .public)")
        loadTask = Task {
            do {
                let engine = try await GrammarEngine.load(modelID: id) { event in
                    Task { @MainActor in self.handle(event, for: id) }
                }
                guard !Task.isCancelled else { return }
                self.engine = engine
                modelID = id
                loadingID = nil
                state = .ready
                filesVersion += 1
                log.info("Model ready: \(id, privacy: .public)\(self.isBundled ? " (bundled)" : "", privacy: .public)")
            } catch {
                guard !Task.isCancelled else { return }
                log.error("Model load failed: \(error.localizedDescription, privacy: .public)")
                state = .failed(error.localizedDescription)
                filesVersion += 1
            }
        }
    }

    /// Stops a download. The model that was in use stays in use.
    func cancelLoad() {
        guard state.isBusy else { return }
        loadTask?.cancel()
        loadTask = nil
        loadingID = nil
        state = engine == nil ? .notLoaded : .ready
        filesVersion += 1
        if !modelID.isEmpty { UserDefaults.standard.set(modelID, forKey: SettingsKey.modelID) }
    }

    /// Asks, then deletes a downloaded model. The model in use and the bundled model cannot be deleted.
    func confirmAndDelete(_ id: String) {
        guard !isActive(id), !ModelFiles.isBundled(id) else { return }
        let alert = NSAlert()
        alert.messageText = "Delete \(name(of: id))?"
        let size = ByteCountFormatter.string(fromByteCount: ModelFiles.bytes(id), countStyle: .file)
        alert.informativeText = "This removes \(size) from the Hugging Face cache. You can download the model again later."
        alert.addButton(withTitle: "Delete").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            try ModelFiles.delete(id)
            log.info("Deleted model \(id, privacy: .public)")
        } catch {
            NSAlert(error: error).runModal()
        }
        if loadingID == id { loadingID = nil; if engine != nil { state = .ready } }
        filesVersion += 1
    }

    /// Total size of the downloaded models in the catalog list.
    var downloadedBytes: Int64 {
        _ = filesVersion
        return choices.reduce(0) { $0 + ModelFiles.bytes($1.id) }
    }

    private func handle(_ event: LoadEvent, for id: String) {
        guard state.isBusy, loadingID == id else { return }
        switch event {
        case .downloading(let fraction):
            if case .downloading = state { state = .downloading(fraction) }
        case .loading:
            if case .downloading = state {
                // The download is complete. Free the old model before the new one loads.
                engine = nil
                filesVersion += 1
            }
            state = .loading
        }
    }

    #if DEBUG
    /// Sets a state without a model, for layout snapshots.
    func preview(_ state: State, modelID: String, loadingID: String? = nil) {
        self.state = state
        self.modelID = modelID
        self.loadingID = loadingID
        previewHasModel = !modelID.isEmpty
    }
    #endif
}
