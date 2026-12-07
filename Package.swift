// swift-tools-version: 6.2
import Foundation
import PackageDescription

let enableSparkle = ProcessInfo.processInfo.environment["AIDES_ENABLE_SPARKLE"] == "1"
// The opt-out is for non-inference development tests only. Distribution always requires MLX.
let enableMLX = ProcessInfo.processInfo.environment["AIDES_ENABLE_MLX"] != "0"

var dependencies: [Package.Dependency] = [
    .package(url: "https://github.com/vapor/vapor.git", exact: "4.115.1"),
    .package(url: "https://github.com/swift-server/async-http-client.git", exact: "1.37.0")
]

var desktopDependencies: [Target.Dependency] = ["AidesCore"]
var executionDependencies: [Target.Dependency] = ["AidesCore"]
if enableMLX {
    dependencies += [
        // The exact commit from upstream PR #870 provides Qwen4 MoE.
        .package(url: "https://github.com/ml-explore/mlx-swift-lm", revision: "c944f3c7dff879844967e737857c3d81d886331f"),
        .package(url: "https://github.com/ml-explore/mlx-swift", exact: "0.33.0"),
        .package(url: "https://github.com/huggingface/swift-transformers.git", exact: "1.4.0"),
        .package(url: "https://github.com/huggingface/swift-jinja.git", exact: "3.3.0")
    ]
    executionDependencies += [
        .product(name: "MLX", package: "mlx-swift"),
        .product(name: "MLXLLM", package: "mlx-swift-lm"),
        .product(name: "MLXVLM", package: "mlx-swift-lm"),
        .product(name: "MLXLMCommon", package: "mlx-swift-lm"),
        .product(name: "Tokenizers", package: "swift-transformers")
    ]
}
if enableSparkle {
    dependencies.append(.package(url: "https://github.com/sparkle-project/Sparkle.git", exact: "2.9.1"))
    desktopDependencies.append(.product(name: "Sparkle", package: "Sparkle"))
}

let package = Package(
    name: "Aides",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "AidesServer", targets: ["AidesServer"]),
        .executable(name: "AidesDesktop", targets: ["AidesDesktop"])
    ],
    dependencies: dependencies,
    targets: [
        .target(name: "AidesCore"),
        .target(name: "AidesExecution", dependencies: executionDependencies),
        .executableTarget(
            name: "AidesServer",
            dependencies: [
                "AidesCore", "AidesExecution",
                .product(name: "Vapor", package: "vapor"),
                .product(name: "AsyncHTTPClient", package: "async-http-client")
            ]
        ),
        .executableTarget(name: "AidesDesktop", dependencies: desktopDependencies, resources: [.process("Resources")]),
        .testTarget(name: "AidesDesktopTests", dependencies: ["AidesDesktop"]),
        .testTarget(name: "AidesCoreTests", dependencies: ["AidesCore"]),
        .testTarget(name: "AidesExecutionTests", dependencies: ["AidesExecution"]),
        .testTarget(name: "AidesServerTests", dependencies: ["AidesServer", "AidesCore", "AidesExecution"])
    ]
)
