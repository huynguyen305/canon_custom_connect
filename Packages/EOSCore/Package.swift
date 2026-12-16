// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "EOSCore",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "EOSCore", targets: ["EOSCore"])
    ],
    targets: [
        .target(name: "EOSCore"),
        .testTarget(name: "EOSCoreTests", dependencies: ["EOSCore"])
    ]
)
