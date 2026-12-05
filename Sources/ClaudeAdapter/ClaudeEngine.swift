import AgentKit
import Foundation
import JSONLAgent

public struct ClaudeEngine: AgentAdapter {
    public init() {}

    public let id = "claude"
    public let name = "Claude"
    public let executableName = "claude"
    public let permissionPresets = [
        PermissionPreset(id: "default", name: "확인 후 실행", detail: "파일 수정과 명령 실행 전에 매번 묻습니다."),
        PermissionPreset(id: "acceptEdits", name: "편집 자동 허용", detail: "파일 편집은 바로 하고 명령 실행은 묻습니다."),
        PermissionPreset(id: "plan", name: "계획만", detail: "파일을 바꾸지 않고 읽기와 계획만 합니다."),
        PermissionPreset(id: "auto", name: "자동 판단", detail: "안전하다고 판단한 작업은 묻지 않고 실행합니다."),
        PermissionPreset(id: "dontAsk", name: "묻지 않고 거부", detail: "미리 허용한 도구만 실행하고 나머지는 거부합니다."),
        PermissionPreset(id: "bypassPermissions", name: "모두 허용", detail: "확인 없이 모든 도구를 실행합니다. 주의하세요.")
    ]
    public let defaultPermission = "default"
    public let fallbackVersion = "Claude Code"
    public var configDirectory: URL { ClaudeTranscript.configDirectory }

    public func resolveExecutable(_ override: String) throws -> URL {
        try ExecutableLocator.resolve(executableName, override: override, extraDirectories: ExecutableLocator.nvmDirectories)
    }

    public func connect(_ options: SessionOptions) throws -> any AgentSession {
        let mode = permissionPresets.contains { $0.id == options.permission } ? options.permission : defaultPermission
        return try ClaudeSession(options, permission: mode)
    }

    public func deleteSession(_ session: SessionRequest, executableOverride: String) {
        ClaudeTranscript.delete(session.key)
    }
}
