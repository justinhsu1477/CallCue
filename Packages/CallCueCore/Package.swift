// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "CallCueCore",
    platforms: [.macOS(.v27)],
    products: [
        .library(name: "CallCueCore", targets: ["CallCueCore"])
    ],
    targets: [
        .target(name: "CallCueCore"),
        .testTarget(name: "CallCueCoreTests", dependencies: ["CallCueCore"]),
    ],
    swiftLanguageModes: [.v6]
)
