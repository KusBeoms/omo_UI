// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "OmODesktop",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "AgentKit"),
        .target(name: "OmoAdapter", dependencies: ["AgentKit"]),
        .executableTarget(name: "OmODesktop", dependencies: ["AgentKit", "OmoAdapter"],
                          exclude: ["AGENTS.md"], resources: [.copy("Assets")])
    ]
)
