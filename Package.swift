// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ProKit",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "ProKit", targets: ["ProKit"])
    ],
    targets: [
        .target(
            name: "ProKit",
            swiftSettings: [.enableUpcomingFeature("ExistentialAny")]
        ),
        .testTarget(
            name: "ProKitTests",
            dependencies: ["ProKit"],
            swiftSettings: [.enableUpcomingFeature("ExistentialAny")]
        ),
    ],
    swiftLanguageModes: [.v6]
)
