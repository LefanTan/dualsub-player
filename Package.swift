// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "DualSubPlayer",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "DualSubPlayer",
            path: "Sources/DualSubPlayer",
            linkerSettings: [.linkedLibrary("sqlite3")]
        )
    ]
)
