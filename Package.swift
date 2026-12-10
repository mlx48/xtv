// swift-tools-version:6.1
import PackageDescription
import Foundation

// libmpv 搜索路径：可用 LIBMPV_PREFIX 覆盖（把 libmpv 打进 app 时指向 build 目录）
let libmpvPrefix = ProcessInfo.processInfo.environment["LIBMPV_PREFIX"] ?? "/opt/homebrew"

let package = Package(
    name: "xtv",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(url: "https://github.com/superuser404notfound/AetherEngine", from: "7.78.0",
                 traits: ["DualLayerDolbyVision", "DolbyVisionFelCurves", "DolbyVisionStillReshaping"])
    ],
    targets: [
        // 进程内 libmpv 的 C 胶水层：OpenGL 取函数指针 + mpv_node → JSON
        .target(
            name: "CMpv",
            path: "Sources/CMpv",
            publicHeadersPath: "include"
        ),
        .executableTarget(
            name: "xtv",
            dependencies: [
                .product(name: "AetherEngine", package: "AetherEngine"),
                .target(name: "CMpv")
            ],
            path: "Sources/xtv",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .unsafeFlags(["-L\(libmpvPrefix)/lib", "-lmpv", "-framework", "OpenGL"])
            ]
        )
    ]
)