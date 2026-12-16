// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FlareMailCore",
    platforms: [.iOS(.v18)],
    products: [.library(name: "FlareMailCore", targets: ["FlareMailCore"])],
    targets: [
        .target(name: "FlareMailCore"),
        .testTarget(name: "FlareMailCoreTests", dependencies: ["FlareMailCore"])
    ]
)
