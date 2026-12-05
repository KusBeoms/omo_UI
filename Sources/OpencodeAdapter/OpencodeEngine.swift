import AgentKit
import Foundation
import JSONLAgent

public struct OpencodeEngine: AgentAdapter {
    public init() {}

    static let defaultPreset = "ask"
    static let presets = [
        PermissionPreset(id: "ask", name: "확인 후 실행", detail: "파일 수정과 명령 실행 전에 매번 묻습니다"),
        PermissionPreset(id: "accept-edits", name: "편집 허용", detail: "파일 편집은 허용하고 나머지는 확인합니다"),
        PermissionPreset(id: "read-only", name: "읽기 전용", detail: "파일을 수정하거나 명령을 실행하지 않습니다"),
        PermissionPreset(id: "auto", name: "자동", detail: "도구를 확인 없이 실행합니다. 주의하세요"),
    ]

    public let id = "opencode"
    public let name = "opencode"
    public let executableName = "opencode"
    public var permissionPresets: [PermissionPreset] { Self.presets }
    public var defaultPermission: String { Self.defaultPreset }
    public let fallbackVersion = "opencode"
    public var configDirectory: URL { FileManager.default.homeDirectoryForCurrentUser.appending(path: ".config/opencode") }

    public func resolveExecutable(_ override: String) throws -> URL {
        try ExecutableLocator.resolve(executableName, override: override, extraDirectories: ExecutableLocator.nvmDirectories)
    }

    public func connect(_ options: SessionOptions) throws -> any AgentSession {
        try OpencodeSession(options)
    }

    // 서버 없이 CLI로 삭제, 완료를 기다리지 않음
    public func deleteSession(_ session: SessionRequest, executableOverride: String) {
        guard let reference = session.reference, reference.hasPrefix("ses"),
              let executable = try? resolveExecutable(executableOverride) else { return }
        let process = Process()
        process.executableURL = executable
        process.arguments = ["session", "delete", reference, "--pure"]
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        process.environment = ExecutableLocator.environment(for: executable)
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
    }
}
