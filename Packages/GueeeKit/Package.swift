// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "GueeeKit",
    // The app targets iOS 27; the package declares iOS 26 because swift-tools 6.2 has no `.v27`.
    // macOS is listed so `swift test` runs on a Mac.
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "GueeeCore", targets: ["GueeeCore"]),
        .library(name: "GueeeMarkdown", targets: ["GueeeMarkdown"]),
        .library(name: "GueeeMCP", targets: ["GueeeMCP"]),
        .library(name: "GueeeTranscript", targets: ["GueeeTranscript"]),
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-markdown.git", from: "0.7.3"),
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.10.0"),
        .package(url: "https://github.com/modelcontextprotocol/swift-sdk.git", from: "0.12.0"),
        .package(url: "https://github.com/apple/swift-log.git", from: "1.6.0"),
        .package(url: "https://github.com/huggingface/swift-jinja.git", from: "2.5.0"),
    ],
    targets: [
        .target(
            name: "GueeeCore",
            dependencies: [
                .product(name: "GRDB", package: "GRDB.swift"),
                .product(name: "Jinja", package: "swift-jinja"),
            ]
        ),
        .target(
            name: "GueeeMarkdown",
            dependencies: [
                .product(name: "Markdown", package: "swift-markdown"),
            ]
        ),
        .target(
            name: "GueeeMCP",
            dependencies: [
                "GueeeCore",
                .product(name: "MCP", package: "swift-sdk"),
                .product(name: "Logging", package: "swift-log"),
            ]
        ),
        .target(
            name: "GueeeTranscript",
            dependencies: ["GueeeCore", "GueeeMarkdown"]
        ),
        .testTarget(
            name: "GueeeTranscriptTests",
            dependencies: ["GueeeTranscript"]
        ),
        .testTarget(
            name: "GueeeCoreTests",
            dependencies: ["GueeeCore"],
            resources: [.copy("Fixtures")]
        ),
        .testTarget(
            name: "GueeeMarkdownTests",
            dependencies: ["GueeeMarkdown"]
        ),
        .testTarget(
            name: "GueeeMCPTests",
            dependencies: ["GueeeMCP", "GueeeCore"]
        ),
    ]
)
