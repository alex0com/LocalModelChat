// swift-tools-version: 6.2
import PackageDescription

// On-device models for Local Model Chat: MLX (open-weight models from Hugging Face) and Apple's
// on-device model (Foundation Models). Apple platforms only: MLX needs Metal, so this package is
// kept apart from GueeeKit, whose tests also run on Linux.
let package = Package(
    name: "GueeeLocal",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "GueeeLocal", targets: ["GueeeLocal"]),
    ],
    dependencies: [
        .package(path: "../GueeeKit"),
        .package(url: "https://github.com/ml-explore/mlx-swift-lm", .upToNextMinor(from: "3.32.3")),
        .package(url: "https://github.com/huggingface/swift-huggingface", from: "0.9.0"),
        .package(url: "https://github.com/huggingface/swift-transformers", from: "1.3.0"),
    ],
    targets: [
        .target(
            name: "GueeeLocal",
            dependencies: [
                .product(name: "GueeeCore", package: "GueeeKit"),
                .product(name: "MLXLLM", package: "mlx-swift-lm"),
                .product(name: "MLXVLM", package: "mlx-swift-lm"),
                .product(name: "MLXLMCommon", package: "mlx-swift-lm"),
                .product(name: "MLXHuggingFace", package: "mlx-swift-lm"),
                .product(name: "HuggingFace", package: "swift-huggingface"),
                .product(name: "Tokenizers", package: "swift-transformers"),
            ]
        ),
        .testTarget(
            name: "GueeeLocalTests",
            dependencies: ["GueeeLocal"]
        ),
    ]
)
