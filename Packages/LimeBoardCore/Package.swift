// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "LimeBoardCore",
    platforms: [.iOS("27.0"), .macOS("27.0")],
    products: [
        .library(name: "LimeBoardCore", targets: ["LimeBoardCore"])
    ],
    targets: [
        .target(
            name: "LimeBoardCore",
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .testTarget(
            name: "LimeBoardCoreTests",
            dependencies: ["LimeBoardCore"],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        )
    ]
)
