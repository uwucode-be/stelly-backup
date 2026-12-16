// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "StellyBackup",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "StellyCore"),
        .executableTarget(name: "StellyBackup", dependencies: ["StellyCore"]),
        .testTarget(name: "StellyCoreTests", dependencies: ["StellyCore"]),
    ]
)
