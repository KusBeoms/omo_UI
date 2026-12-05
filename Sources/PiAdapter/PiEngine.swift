import AgentKit
import Foundation
import JSONLAgent

public struct PiEngine: AgentAdapter {
    public init() {}

    public let id = "pi"
    public let name = "pi"
    public let executableName = "pi"
    public let permissionPresets: [PermissionPreset] = []
    public let defaultPermission = ""
    public let fallbackVersion = "pi"
    public var configDirectory: URL { FileManager.default.homeDirectoryForCurrentUser.appending(path: ".pi") }

    public func resolveExecutable(_ override: String) throws -> URL {
        try ExecutableLocator.resolve(executableName, override: override, extraDirectories: ExecutableLocator.nvmDirectories)
    }

    public func connect(_ options: SessionOptions) throws -> any AgentSession {
        try PiSession(options)
    }
}
