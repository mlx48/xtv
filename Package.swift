// swift-tools-version:6.1
import PackageDescription

let package = Package(
    name: "xtv",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(url: "https://github.com/superuser404notfound/AetherEngine", from: "7.78.0",
                 traits: ["DualLayerDolbyVision", "DolbyVisionFelCurves", "DolbyVisionStillReshaping"])
    ],
    targets: [
        .executableTarget(
            name: "xtv",
            dependencies: [
                .product(name: "AetherEngine", package: "AetherEngine")
            ],
            path: "Sources/xtv",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)