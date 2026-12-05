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
        .target(name: "OpencodeAdapter", dependencies: ["AgentKit", "JSONLAgent"]),
        .target(name: "CodexAdapter", dependencies: ["AgentKit", "JSONLAgent"]),
        .target(name: "ClaudeAdapter", dependencies: ["AgentKit", "JSONLAgent"]),
        .executableTarget(name: "OmODesktop", dependencies: ["AgentKit", "OmoAdapter", "PiAdapter", "OpencodeAdapter", "CodexAdapter", "ClaudeAdapter"],
                          exclude: ["AGENTS.md"], resources: [.copy("Assets")]),
        .testTarget(name: "AdapterTests", dependencies: ["AgentKit", "JSONLAgent", "OmoAdapter", "PiAdapter",
                                                   "OpencodeAdapter", "CodexAdapter", "ClaudeAdapter"]),
        .testTarget(name: "AppTests", dependencies: ["AgentKit", "OmODesktop"])
    ]
)
