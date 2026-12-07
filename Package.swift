// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "LinkRouter",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "LinkRouter", path: "Sources/LinkRouter")
    ]
)
