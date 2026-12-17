// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DiskGuard",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "DiskCore"),
        .testTarget(name: "DiskCoreTests", dependencies: ["DiskCore"]),
        .executableTarget(
            name: "DiskGuardMac",
            dependencies: ["DiskCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
