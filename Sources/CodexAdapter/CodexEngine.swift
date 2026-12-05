import AgentKit
import Foundation
import JSONLAgent

public struct CodexEngine: AgentAdapter {
    public init() {}

    public let id = "codex"
    public let name = "Codex"
    public let executableName = "codex"
    public let permissionPresets: [PermissionPreset] = [
        PermissionPreset(id: "read-only", name: "읽기 전용", detail: "파일을 읽기만 하고, 수정이나 네트워크가 필요하면 묻습니다"),
        PermissionPreset(id: "ask", name: "확인 후 실행", detail: "읽기 명령 외의 명령과 파일 수정 전에 매번 묻습니다"),
        PermissionPreset(id: "workspace", name: "작업 폴더", detail: "작업 폴더 안에서는 묻지 않고 실행하고, 밖으로 나갈 때만 묻습니다"),
        PermissionPreset(id: "full-access", name: "전체 접근", detail: "샌드박스 없이 확인도 하지 않고 실행합니다. 주의하세요"),
    ]
    public let defaultPermission = "ask"
    public let fallbackVersion = "Codex"
    public var configDirectory: URL { FileManager.default.homeDirectoryForCurrentUser.appending(path: ".codex") }

    public func resolveExecutable(_ override: String) throws -> URL {
        try ExecutableLocator.resolve(executableName, override: override, extraDirectories: ExecutableLocator.nvmDirectories)
    }

    public func connect(_ options: SessionOptions) throws -> any AgentSession {
        try CodexSession(options)
    }

    // 삭제 결과를 기다리지 않음, 실패해도 앱 목록에서는 사라짐
    public func deleteSession(_ session: SessionRequest, executableOverride: String) {
        guard let thread = session.reference, let executable = try? resolveExecutable(executableOverride) else { return }
        Self.delete(thread: thread, executable: executable)
    }

    static func delete(thread: String, executable: URL) {
        let directory = FileManager.default.temporaryDirectory
        guard let client = try? CodexClient(executable: executable, directory: directory,
                                            environment: ExecutableLocator.environment(for: executable)) else { return }
        Task {
            defer { client.close() }
            guard (try? await CodexSession.initialize(client)) != nil else { return }
            // 방금 닫은 세션 프로세스가 끝날 때까지 스레드 쓰기 잠금 유지
            for _ in 0..<20 {
                do {
                    _ = try await client.request("thread/delete", ["threadId": thread])
                    return
                } catch is CodexError {
                    try? await Task.sleep(for: .milliseconds(250))
                } catch { return }
            }
        }
    }
}

struct CodexPermission {
    let approval: String
    let sandbox: String
    let sandboxPolicy: String

    static func preset(_ id: String) -> CodexPermission {
        switch id {
        case "read-only": CodexPermission(approval: "on-request", sandbox: "read-only", sandboxPolicy: "readOnly")
        case "workspace": CodexPermission(approval: "on-request", sandbox: "workspace-write", sandboxPolicy: "workspaceWrite")
        case "full-access": CodexPermission(approval: "never", sandbox: "danger-full-access", sandboxPolicy: "dangerFullAccess")
        default: CodexPermission(approval: "untrusted", sandbox: "workspace-write", sandboxPolicy: "workspaceWrite")
        }
    }
}
