// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SVGOptimiser",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "OptimiserCore", targets: ["OptimiserCore"]),
        .executable(name: "SVGOptimiser", targets: ["SVGOptimiser"])
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1")
    ],
    targets: [
        .target(name: "OptimiserCore", resources: [.process("Resources")]),
        .executableTarget(
            name: "SVGOptimiser",
            dependencies: ["OptimiserCore", .product(name: "Sparkle", package: "Sparkle")]
        ),
        .testTarget(name: "OptimiserCoreTests", dependencies: ["OptimiserCore"]),
        .testTarget(name: "WorkspaceWorkflowTests", dependencies: ["SVGOptimiser", "OptimiserCore"])
    ]
)
