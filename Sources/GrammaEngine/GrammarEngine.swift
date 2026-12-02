import Foundation
import GrammaCore
import HuggingFace
import MLX
import MLXHuggingFace
import MLXLLM
import MLXLMCommon
import Tokenizers

/// A model in the model menu. The notes come from the Gramma grammar test (see README).
public struct ModelInfo: Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    /// Download size in GB.
    public var size: Double
    public var note: String

    public init(id: String, name: String, size: Double, note: String) {
        self.id = id
        self.name = name
        self.size = size
        self.note = note
    }

    /// Scores are from the grammar test in `bench/` (48 texts, grammar mode, M4 Pro).
    public static let catalog = [
        ModelInfo(id: "mlx-community/Qwen3-1.7B-4bit", name: "Qwen3 1.7B", size: 1.0,
                  note: "Fastest: about twice the speed of Qwen3 4B. Misses more errors (test score 0.79)."),
        ModelInfo(id: "mlx-community/Qwen3.5-2B-4bit", name: "Qwen3.5 2B", size: 1.8,
                  note: "Fast, and makes few wrong changes. Misses more errors (test score 0.80)."),
        ModelInfo(id: "mlx-community/Qwen3-4B-4bit", name: "Qwen3 4B", size: 2.3,
                  note: "Best balance of speed and quality (test score 0.90, 0.5 s per sentence)."),
        ModelInfo(id: "mlx-community/Qwen3-4B-Instruct-2507-4bit", name: "Qwen3 4B Instruct 2507", size: 2.3,
                  note: "Newer version of Qwen3 4B. Not tested yet."),
        ModelInfo(id: "mlx-community/Qwen3.5-4B-4bit", name: "Qwen3.5 4B", size: 3.1,
                  note: "Newer model family. Not tested yet."),
        ModelInfo(id: "mlx-community/gemma-4-e4b-it-4bit", name: "Gemma 4 E4B", size: 5.2,
                  note: "Model from Google. Not tested yet."),
        ModelInfo(id: "mlx-community/Qwen3-8B-4bit", name: "Qwen3 8B", size: 4.6,
                  note: "Larger model, about half the speed of Qwen3 4B. Not tested yet."),
    ]
    public static let recommendedID = "mlx-community/Qwen3-4B-4bit"

    /// The model to use when the user did not choose one: the bundled model, else the recommended one.
    public static var defaultID: String { GrammarEngine.bundledModelID ?? recommendedID }

    public static func named(_ id: String) -> ModelInfo? { catalog.first { $0.id == id } }
}

/// The model files on this Mac: in the app bundle, or in the Hugging Face cache.
public enum ModelFiles {
    /// `~/.cache/huggingface/hub`, or the folder in `HF_HUB_CACHE` or `HF_HOME`.
    public static var cacheURL: URL { HubCache.default.cacheDirectory }

    public static func isBundled(_ id: String) -> Bool { id == GrammarEngine.bundledModelID }

    /// The cache folder of one model, for example `models--mlx-community--Qwen3-4B-4bit`.
    public static func folder(_ id: String) -> URL? {
        Repo.ID(rawValue: id).map { HubCache.default.repoDirectory(repo: $0, kind: .model) }
    }

    /// True if the model is in the bundle, or if a cache snapshot has the config and all weight files.
    public static func isDownloaded(_ id: String) -> Bool {
        if isBundled(id) { return true }
        guard let snapshots = folder(id)?.appendingPathComponent("snapshots"),
              let names = try? FileManager.default.contentsOfDirectory(atPath: snapshots.path)
        else { return false }
        return names.contains { isComplete(snapshots.appendingPathComponent($0)) }
    }

    private static func isComplete(_ snapshot: URL) -> Bool {
        let files = FileManager.default
        func exists(_ name: String) -> Bool { files.fileExists(atPath: snapshot.appendingPathComponent(name).path) }
        guard exists("config.json") else { return false }
        let index = snapshot.appendingPathComponent("model.safetensors.index.json")
        guard let data = try? Data(contentsOf: index),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let weights = json["weight_map"] as? [String: String]
        else { return exists("model.safetensors") }
        return Set(weights.values).allSatisfy(exists)
    }

    /// Bytes on disk of a downloaded model. Zero for the bundled model.
    public static func bytes(_ id: String) -> Int64 {
        guard !isBundled(id), let blobs = folder(id)?.appendingPathComponent("blobs"),
              let names = try? FileManager.default.contentsOfDirectory(atPath: blobs.path)
        else { return 0 }
        return names.reduce(0) { total, name in
            let size = try? FileManager.default.attributesOfItem(atPath: blobs.appendingPathComponent(name).path)[.size]
            return total + ((size as? NSNumber)?.int64Value ?? 0)
        }
    }

    /// Deletes a downloaded model from the cache. The bundled model stays.
    public static func delete(_ id: String) throws {
        guard !isBundled(id), let folder = folder(id), FileManager.default.fileExists(atPath: folder.path) else { return }
        try FileManager.default.removeItem(at: folder)
        // The library also keeps small lock and metadata folders with the same name.
        for extra in [".locks", ".metadata"] {
            try? FileManager.default.removeItem(at: cacheURL.appendingPathComponent(extra).appendingPathComponent(folder.lastPathComponent))
        }
    }
}

public enum LoadEvent: Sendable {
    /// Fraction downloaded, from 0 to 1.
    case downloading(Double)
    case loading
}

/// Runs a language model on the GPU with MLX, in this process.
public final class GrammarEngine: Sendable {
    private let container: ModelContainer

    private init(container: ModelContainer) {
        self.container = container
    }

    /// The folder `Model` in the app bundle, if the build put a model there.
    public static var bundledModelURL: URL? {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("Model"),
              FileManager.default.fileExists(atPath: url.appendingPathComponent("config.json").path)
        else { return nil }
        return url
    }

    /// The Hugging Face ID of the bundled model. The build script writes it to `Model/gramma-model-id`.
    public static var bundledModelID: String? {
        guard let url = bundledModelURL?.appendingPathComponent("gramma-model-id") else { return nil }
        return (try? String(contentsOf: url, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Loads the model from the app bundle if the bundle has this model, else from Hugging Face (downloads it once).
    public static func load(
        modelID: String,
        onEvent: @escaping @Sendable (LoadEvent) -> Void = { _ in }
    ) async throws -> GrammarEngine {
        // Keep the GPU buffer cache small. The model weights are not part of this cache.
        Memory.cacheLimit = 256 * 1024 * 1024

        let tokenizerLoader = #huggingFaceTokenizerLoader()
        let container: ModelContainer
        if ModelFiles.isBundled(modelID), let directory = bundledModelURL {
            onEvent(.loading)
            container = try await loadModelContainer(from: directory, using: tokenizerLoader)
        } else {
            let configuration = LLMRegistry.shared.configuration(id: modelID)
            container = try await LLMModelFactory.shared.loadContainer(
                from: #hubDownloader(),
                using: tokenizerLoader,
                configuration: configuration
            ) { progress in
                let fraction = progress.fractionCompleted
                // A model in the cache also reports 0 first. The app knows if the files are there.
                onEvent(fraction < 1 ? .downloading(fraction) : .loading)
            }
        }
        return GrammarEngine(container: container)
    }

    /// Downloads the model files to the Hugging Face cache, if they are not there. Does not load the model.
    /// Returns the folder with the model files.
    public static func download(
        modelID: String,
        onProgress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> URL {
        let resolved = try await resolve(
            configuration: LLMRegistry.shared.configuration(id: modelID),
            from: #hubDownloader(),
            useLatest: false
        ) { onProgress($0.fractionCompleted) }
        return resolved.modelDirectory
    }

    /// Generates a reply to one message. `onUpdate` gets all text generated so far and the live speed.
    public func generate(
        system: String,
        user: String,
        maxTokens: Int,
        onUpdate: @escaping @Sendable (String, GenerationStats) -> Void = { _, _ in }
    ) async throws -> (String, GenerationStats) {
        let session = ChatSession(
            container,
            instructions: system,
            generateParameters: GenerateParameters(maxTokens: maxTokens, temperature: 0),
            additionalContext: ["enable_thinking": false]
        )
        let start = Date()
        var firstChunk: Date?
        var chunks = 0
        var output = ""
        var stats = GenerationStats()
        for try await event in session.streamDetails(to: user) {
            try Task.checkCancellation()
            switch event {
            case .chunk(let chunk):
                // A chunk is about one token. The exact count comes with `.info` at the end.
                let now = Date()
                if firstChunk == nil { firstChunk = now }
                chunks += 1
                output += chunk
                let elapsed = now.timeIntervalSince(firstChunk ?? now)
                stats.tokens = chunks
                stats.tokensPerSecond = elapsed > 0.2 ? Double(chunks - 1) / elapsed : 0
                stats.seconds = now.timeIntervalSince(start)
                onUpdate(output, stats)
            case .info(let info):
                stats = GenerationStats(
                    promptTokens: info.promptTokenCount,
                    promptTokensPerSecond: info.promptTokensPerSecond,
                    tokens: info.generationTokenCount,
                    tokensPerSecond: info.tokensPerSecond,
                    seconds: Date().timeIntervalSince(start),
                    isFinal: true
                )
            default:
                break
            }
        }
        stats.isFinal = true
        onUpdate(output, stats)
        return (output, stats)
    }

    /// Returns the corrected text.
    public func correct(
        _ text: String,
        mode: CheckMode,
        language: Language = .default,
        onUpdate: @escaping @Sendable (String, GenerationStats) -> Void = { _, _ in }
    ) async throws -> (String, GenerationStats) {
        let (output, stats) = try await generate(
            system: Prompts.correctionSystem(mode, language: language),
            user: Prompts.correctionUser(text),
            maxTokens: text.utf8.count / 2 + 128,
            onUpdate: { onUpdate(Prompts.cleanCorrection($0, input: text), $1) }
        )
        return (Prompts.cleanCorrection(output, input: text), stats)
    }

    /// Returns one explanation for each edit, by edit index (0-based).
    public func explain(
        _ edits: [Edit],
        in text: String,
        language: Language = .default,
        onUpdate: @escaping @Sendable ([Int: String], GenerationStats) -> Void = { _, _ in }
    ) async throws -> ([Int: String], GenerationStats) {
        guard !edits.isEmpty else { return ([:], GenerationStats(isFinal: true)) }
        @Sendable func zeroBased(_ output: String) -> [Int: String] {
            Dictionary(uniqueKeysWithValues: Prompts.parseExplanations(output).map { ($0.key - 1, $0.value) })
        }
        let (output, stats) = try await generate(
            system: Prompts.explanationSystem(language: language),
            user: Prompts.explanationUser(text: text, edits: edits),
            maxTokens: 40 * edits.count + 64,
            onUpdate: { onUpdate(zeroBased($0), $1) }
        )
        return (zeroBased(output), stats)
    }
}
