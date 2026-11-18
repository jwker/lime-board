// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "LimeBoardCore",
    platforms: [.iOS("27.0"), .macOS("27.0")],
    products: [
        .library(name: "LimeBoardCore", targets: ["LimeBoardCore"])
    ],
    dependencies: [
        // Markdown 解析。Apple 官方包，见 docs/adr/0014-描述与评论存-Markdown-源文.md。
        .package(url: "https://github.com/swiftlang/swift-markdown", from: "0.9.0")
    ],
    targets: [
        .target(
            name: "LimeBoardCore",
            dependencies: [
                .product(name: "Markdown", package: "swift-markdown")
            ],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .testTarget(
            name: "LimeBoardCoreTests",
            dependencies: ["LimeBoardCore"],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        )
    ]
)
