// Command-line check, for tests and benchmarks.
// Usage: gramma-cli [--model <hf-id>] [--grammar-only] [--lang <code>] "text to check"   (or text on stdin)
//        gramma-cli [--model <hf-id>] [--grammar-only] [--lang <code>] --bench <file.jsonl>
// --bench reads one {"text": …} object per line and writes one JSON result per line.
//        gramma-cli --download <hf-id> [<hf-id> …]   downloads models to the Hugging Face cache
//        gramma-cli --list-models                    lists the models of the app menu
//        gramma-cli --list-languages                 lists the language codes for --lang
import Foundation
import GrammaCore
import GrammaEngine

// Line-buffered output, so that progress shows at once also in a pipe.
setvbuf(stdout, nil, _IOLBF, 0)

var arguments = Array(CommandLine.arguments.dropFirst())
var modelID = ModelInfo.recommendedID
var mode = CheckMode.clarity
if let index = arguments.firstIndex(of: "--model"), index + 1 < arguments.count {
    modelID = arguments[index + 1]
    arguments.removeSubrange(index...index + 1)
}
var language = Language.default
if let index = arguments.firstIndex(of: "--lang"), index + 1 < arguments.count {
    guard let chosen = Language(rawValue: arguments[index + 1]) else {
        let codes = Language.allCases.map(\.rawValue).joined(separator: ", ")
        FileHandle.standardError.write(Data("Unknown language \(arguments[index + 1]). Use one of: \(codes)\n".utf8))
        exit(1)
    }
    language = chosen
    arguments.removeSubrange(index...index + 1)
}
if let index = arguments.firstIndex(of: "--grammar-only") {
    mode = .grammar
    arguments.remove(at: index)
}
/// The last progress line that the download printed.
final class Shown: @unchecked Sendable { var percent = -1 }

if arguments.first == "--list-languages" {
    for language in Language.allCases {
        print("\(language.rawValue)\t\(language.title)\(language == .default ? "\t(default)" : "")")
    }
    exit(0)
}

if arguments.first == "--list-models" {
    for model in ModelInfo.catalog {
        let state = ModelFiles.isDownloaded(model.id) ? "downloaded" : String(format: "%.1f GB", model.size)
        print("\(model.id)\t\(state)\t\(model.note)")
    }
    exit(0)
}

if arguments.first == "--download" {
    let ids = arguments.dropFirst()
    guard !ids.isEmpty else {
        FileHandle.standardError.write(Data("Usage: gramma-cli --download <hf-id> [<hf-id> …]\n".utf8))
        exit(1)
    }
    for id in ids {
        if ModelFiles.isDownloaded(id) {
            print("\(id): already downloaded")
            continue
        }
        print("\(id): downloading")
        let shown = Shown()
        let start = Date()
        let folder = try await GrammarEngine.download(modelID: id) { fraction in
            // One line for each 5 %, so the progress also shows in logs.
            let percent = Int(fraction * 100) / 5 * 5
            if percent > shown.percent {
                shown.percent = percent
                print("  \(percent)%")
                fflush(stdout)
            }
        }
        let size = ByteCountFormatter.string(fromByteCount: ModelFiles.bytes(id), countStyle: .file)
        print("  done in \(Int(Date().timeIntervalSince(start))) s: \(size) in \(folder.path)")
    }
    exit(0)
}

var benchURL: URL?
if let index = arguments.firstIndex(of: "--bench"), index + 1 < arguments.count {
    benchURL = URL(fileURLWithPath: arguments[index + 1])
    arguments.removeSubrange(index...index + 1)
}
let text = benchURL != nil ? "" : arguments.isEmpty
    ? String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
    : arguments.joined(separator: " ")

func seconds(since start: Date) -> String { String(format: "%.2fs", Date().timeIntervalSince(start)) }

nonisolated(unsafe) var lastPercent = -1
var start = Date()
let engine = try await GrammarEngine.load(modelID: modelID) { event in
    if case .downloading(let fraction) = event, fraction > 0, Int(fraction * 100) != lastPercent {
        lastPercent = Int(fraction * 100)
        FileHandle.standardError.write(Data("\rDownloading \(lastPercent)%".utf8))
    }
}
print("load: \(seconds(since: start))")

func describe(_ stats: GenerationStats) -> String {
    "\(stats.summaryText) · \(stats.speedText) · prompt \(stats.promptTokens) tokens at \(Int(stats.promptTokensPerSecond)) tok/s"
}

if let benchURL {
    struct Item: Decodable { var text: String }
    struct Result: Encodable {
        var text, corrected: String
        var reasons: [String]
        var correctSeconds, correctTokensPerSecond, explainSeconds, explainTokensPerSecond: Double
    }
    let lines = try String(contentsOf: benchURL, encoding: .utf8).split(separator: "\n")
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    for line in lines {
        let item = try JSONDecoder().decode(Item.self, from: Data(line.utf8))
        let (corrected, correctStats) = try await engine.correct(item.text, mode: mode, language: language)
        let edits = TextDiff.edits(in: TextDiff.diff(from: item.text, to: corrected))
        let (reasons, explainStats) = try await engine.explain(edits, in: item.text, language: language)
        let result = Result(
            text: item.text, corrected: corrected,
            reasons: edits.indices.map { reasons[$0] ?? "" },
            correctSeconds: correctStats.seconds, correctTokensPerSecond: correctStats.tokensPerSecond,
            explainSeconds: explainStats.seconds, explainTokensPerSecond: explainStats.tokensPerSecond)
        print(String(decoding: try encoder.encode(result), as: UTF8.self))
    }
    exit(0)
}

let (corrected, correctStats) = try await engine.correct(text, mode: mode, language: language)
print("correct: \(describe(correctStats))")

let pieces = TextDiff.diff(from: text, to: corrected)
let edits = TextDiff.edits(in: pieces)
let (reasons, explainStats) = try await engine.explain(edits, in: text, language: language)
print("explain: \(describe(explainStats))\n")

print(corrected)
print()
for (index, edit) in edits.enumerated() {
    let edit = edit.trimmed
    print("- \"\(edit.original)\" → \"\(edit.replacement)\": \(reasons[index] ?? "?")")
}
