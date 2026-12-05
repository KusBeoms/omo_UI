import AgentKit
import Foundation
import JSONLAgent

public struct OmoEngine: AgentAdapter {
    public init() {}

    public let id = "omo"
    public let name = "OmO"
    public let executableName = "omo"
    public let permissionPresets = [
        PermissionPreset(id: "auto", name: "자동", detail: "도구를 확인 없이 실행합니다"),
        PermissionPreset(id: "ask", name: "확인 후 실행", detail: "도구를 실행하기 전에 매번 묻습니다"),
        PermissionPreset(id: "read-only", name: "읽기 전용", detail: "파일을 수정하지 않습니다"),
        PermissionPreset(id: "workspace", name: "작업 폴더", detail: "작업 폴더 안에서만 실행합니다"),
        PermissionPreset(id: "accept-edits", name: "편집 허용", detail: "파일 편집은 허용하고 나머지는 확인합니다"),
        PermissionPreset(id: "full-access", name: "전체 접근", detail: "제한 없이 실행합니다. 주의하세요"),
    ]
    public let defaultPermission = "auto"
    public let fallbackVersion = "OmO Native"
    public var configDirectory: URL { FileManager.default.homeDirectoryForCurrentUser.appending(path: ".omo") }

    public func resolveExecutable(_ override: String) throws -> URL {
        try ExecutableLocator.resolve(executableName, override: override)
    }

    public func connect(_ options: SessionOptions) throws -> any AgentSession {
        try OmoSession(options)
    }
}
