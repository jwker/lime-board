// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "LimeBoardSharedUI",
    platforms: [.iOS("27.0"), .macOS("27.0")],
    products: [
        .library(name: "LimeBoardSharedUI", targets: ["LimeBoardSharedUI"])
    ],
    dependencies: [
        .package(path: "../LimeBoardCore")
    ],
    targets: [
        .target(
            name: "LimeBoardSharedUI",
            dependencies: [.product(name: "LimeBoardCore", package: "LimeBoardCore")],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        )
    ]
)
