// swift-tools-version: 6.4
// run.sh puts the app's own files beside these, unchanged: CallCueCore/ and Sources/Replay/App/.
import PackageDescription

let package = Package(
    name: "Replay", platforms: [.macOS(.v27)],
    dependencies: [.package(path: "CallCueCore")],
    targets: [
        .target(name: "PretendClock"),
        // Has the name of Apple's framework, so the app's `import Speech` finds this one.
        .target(name: "Speech", dependencies: ["PretendClock"]),
        .executableTarget(name: "Replay", dependencies: ["CallCueCore", "PretendClock", "Speech"]),
    ],
    swiftLanguageModes: [.v6]
)
