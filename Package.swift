// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Gramma",
    platforms: [.macOS(.v15)],
    dependencies: [
        // MLX needs Xcode (xcodebuild) to compile its Metal shaders. Use scripts/build-app.sh.
        .package(url: "https://github.com/ml-explore/mlx-swift-lm", exact: "3.32.3", traits: []),
        .package(url: "https://github.com/huggingface/swift-huggingface", from: "0.9.0"),
        .package(url: "https://github.com/huggingface/swift-transformers", from: "1.3.0"),
    ],
    targets: [
        // Plain Swift: prompts, word diff, output parsing. No MLX, so `swift test` runs it.
        .target(name: "GrammaCore"),
        // Runs the model on the GPU with MLX, inside the app process.
        .target(
            name: "GrammaEngine",
            dependencies: [
                "GrammaCore",
                .product(name: "MLXLLM", package: "mlx-swift-lm"),
                .product(name: "MLXLMCommon", package: "mlx-swift-lm"),
                .product(name: "MLXHuggingFace", package: "mlx-swift-lm"),
                .product(name: "HuggingFace", package: "swift-huggingface"),
                .product(name: "Tokenizers", package: "swift-transformers"),
            ]
        ),
        .executableTarget(name: "Gramma", dependencies: ["GrammaCore", "GrammaEngine"]),
        .executableTarget(name: "gramma-cli", dependencies: ["GrammaCore", "GrammaEngine"]),
        .testTarget(name: "GrammaCoreTests", dependencies: ["GrammaCore"]),
    ],
    swiftLanguageModes: [.v5]
)
