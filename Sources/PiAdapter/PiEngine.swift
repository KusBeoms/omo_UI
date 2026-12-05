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
        try ExecutableLocator.resolve(executableName, override: override, extraDirectories: Self.nvmDirectories)
    }

    public func connect(_ options: SessionOptions) throws -> any AgentSession {
        try PiSession(options)
    }

    // Finder에서 실행한 앱의 PATH에는 nvm 경로 없음
    private static var nvmDirectories: [String] {
        let root = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".nvm/versions/node").path
        let versions = (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []
        return versions.sorted { $0.localizedStandardCompare($1) == .orderedDescending }.map { "\(root)/\($0)/bin" }
    }
}
