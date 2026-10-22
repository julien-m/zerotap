// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ZeroTapCore",
    platforms: [.macOS(.v13), .iOS(.v17), .watchOS(.v10)],
    products: [.library(name: "ZeroTapCore", targets: ["ZeroTapCore"])],
    targets: [
        .target(name: "ZeroTapCore", path: "sources/core"),
        .testTarget(name: "ZeroTapCoreTests", dependencies: ["ZeroTapCore"], path: "tests")
    ]
)
