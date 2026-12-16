// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "DualSubPlayer",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "CVoicevox", path: "Sources/CVoicevox"),
        .executableTarget(
            name: "DualSubPlayer",
            dependencies: ["CVoicevox"],
            path: "Sources/DualSubPlayer",
            linkerSettings: [.linkedLibrary("sqlite3")]
        )
    ]
)
