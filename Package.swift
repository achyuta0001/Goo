// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Goo",
    platforms: [.macOS(.v14)],
    targets: [
        .target(
            name: "GooCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "Goo",
            dependencies: ["GooCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "GooCoreTests",
            dependencies: ["GooCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
