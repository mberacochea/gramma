import Foundation

/// Speed of one model reply. While the reply runs, the values are estimates.
public struct GenerationStats: Equatable, Sendable {
    public var promptTokens: Int
    public var promptTokensPerSecond: Double
    public var tokens: Int
    public var tokensPerSecond: Double
    /// Time from the request to the last token, prompt processing included.
    public var seconds: Double
    /// False while the reply runs.
    public var isFinal: Bool

    public init(
        promptTokens: Int = 0, promptTokensPerSecond: Double = 0,
        tokens: Int = 0, tokensPerSecond: Double = 0,
        seconds: Double = 0, isFinal: Bool = false
    ) {
        self.promptTokens = promptTokens
        self.promptTokensPerSecond = promptTokensPerSecond
        self.tokens = tokens
        self.tokensPerSecond = tokensPerSecond
        self.seconds = seconds
        self.isFinal = isFinal
    }

    /// For example "86 tok/s".
    public var speedText: String {
        tokensPerSecond > 0 ? "\(Int(tokensPerSecond.rounded())) tok/s" : "– tok/s"
    }

    /// For example "152 tokens · 1.9 s".
    public var summaryText: String {
        "\(tokens) tokens · \(String(format: "%.1f", seconds)) s"
    }
}

/// A short name for a Hugging Face model ID: "mlx-community/Qwen3-4B-4bit" becomes "Qwen3 4B · 4-bit".
public func modelDisplayName(_ id: String) -> String {
    var name = String(id.split(separator: "/").last ?? Substring(id))
    var suffix = ""
    for (tag, label) in [("-4bit", "4-bit"), ("-8bit", "8-bit"), ("-bf16", "bf16"), ("-fp16", "fp16")]
    where name.lowercased().hasSuffix(tag) {
        name = String(name.dropLast(tag.count))
        suffix = " · \(label)"
    }
    return name.replacingOccurrences(of: "-", with: " ") + suffix
}
