// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "OmODesktop",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "AgentKit"),
        .target(name: "JSONLAgent", dependencies: ["AgentKit"]),
        .target(name: "OmoAdapter", dependencies: ["AgentKit", "JSONLAgent"]),
        .target(name: "PiAdapter", dependencies: ["AgentKit", "JSONLAgent"]),
        .executableTarget(name: "OmODesktop", dependencies: ["AgentKit", "OmoAdapter", "PiAdapter"],
                          exclude: ["AGENTS.md"], resources: [.copy("Assets")]),
        .testTarget(name: "AdapterTests", dependencies: ["AgentKit", "JSONLAgent", "OmoAdapter", "PiAdapter"]),
        .testTarget(name: "AppTests", dependencies: ["AgentKit", "OmODesktop"])
    ]
)
