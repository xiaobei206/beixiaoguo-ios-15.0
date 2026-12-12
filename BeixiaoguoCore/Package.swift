// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BeixiaoguoCore",
    platforms: [.iOS(.v15), .macOS(.v13)],
    products: [
        .library(name: "BeixiaoguoCore", targets: ["BeixiaoguoCore"]),
        .library(name: "BeixiaoguoPlaybackCore", targets: ["BeixiaoguoPlaybackCore"])
    ],
    dependencies: [
        .package(url: "https://github.com/xiaobei206/openhongguo.git", exact: "1.1.0")
    ],
    targets: [
        .target(name: "CENC"),
        .target(name: "BeixiaoguoPlaybackCore"),
        .target(name: "BeixiaoguoCore", dependencies: [
            "CENC",
            "BeixiaoguoPlaybackCore",
            .product(name: "Openhongguo", package: "openhongguo")
        ]),
        .testTarget(name: "BeixiaoguoPlaybackCoreTests", dependencies: [
            "BeixiaoguoPlaybackCore",
            "CENC"
        ]),
        .testTarget(name: "BeixiaoguoCoreTests", dependencies: [
            "BeixiaoguoCore",
            .product(name: "Openhongguo", package: "openhongguo")
        ]),
        .testTarget(name: "CENCTests", dependencies: ["CENC"])
    ]
)
