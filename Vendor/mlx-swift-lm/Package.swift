// swift-tools-version: 6.2
import PackageDescription

let mlx: [Target.Dependency] = [
    .product(name: "MLX", package: "mlx-swift"),
    .product(name: "MLXNN", package: "mlx-swift"),
    .product(name: "MLXOptimizers", package: "mlx-swift"),
]

let package = Package(
    name: "mlx-swift-lm",
    platforms: [.macOS(.v14), .iOS(.v17), .tvOS(.v17), .visionOS(.v1)],
    products: [
        .library(name: "MLXLMCommon", targets: ["MLXLMCommon"]),
        .library(name: "MLXLLM", targets: ["MLXLLM"]),
        .library(name: "MLXVLM", targets: ["MLXVLM"]),
    ],
    dependencies: [.package(url: "https://github.com/ml-explore/mlx-swift", .upToNextMinor(from: "0.33.0"))],
    targets: [
        .target(name: "MLXLMCommon", dependencies: mlx, path: "Libraries/MLXLMCommon", exclude: ["README.md"]),
        .target(name: "MLXLLM", dependencies: ["MLXLMCommon"] + mlx, path: "Libraries/MLXLLM", exclude: ["README.md"]),
        .target(name: "MLXVLM", dependencies: ["MLXLMCommon"] + mlx, path: "Libraries/MLXVLM", exclude: ["README.md"]),
    ]
)
