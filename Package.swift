// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "OmODesktop",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "OmODesktop", exclude: ["AGENTS.md"], resources: [.copy("Assets")])
    ]
)
