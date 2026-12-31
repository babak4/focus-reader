// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ReaderCore",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "ReaderCore", targets: ["ReaderCore"])
    ],
    dependencies: [
        .package(url: "https://github.com/weichsel/ZIPFoundation.git", from: "0.9.19"),
        .package(url: "https://github.com/scinfu/SwiftSoup.git", from: "2.8.0"),
    ],
    targets: [
        .target(name: "PDFKitShim"),
        .target(
            name: "ReaderCore",
            dependencies: [
                "PDFKitShim",
                .product(name: "ZIPFoundation", package: "ZIPFoundation"),
                .product(name: "SwiftSoup", package: "SwiftSoup"),
            ]
        ),
        .testTarget(name: "ReaderCoreTests", dependencies: ["ReaderCore"]),
    ]
)
