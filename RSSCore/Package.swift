// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RSSCore",
    platforms: [.macOS(.v14)],
    products: [.library(name: "RSSCore", targets: ["RSSCore"])],
    targets: [
        .target(name: "RSSCore"),
        .testTarget(name: "RSSCoreTests", dependencies: ["RSSCore"]),
    ],
    swiftLanguageModes: [.v5]
)
