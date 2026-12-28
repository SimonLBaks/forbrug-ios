// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ForbrugCore",
    platforms: [.macOS(.v13), .iOS(.v17)],
    targets: [
        .target(name: "ForbrugCore", path: "Forbrug/Core"),
        .testTarget(name: "ForbrugCoreTests", dependencies: ["ForbrugCore"], path: "Tests")
    ]
)
