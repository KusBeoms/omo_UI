import Foundation

public struct PermissionPreset: Identifiable {
    public let id: String
    public let name: String
    public let detail: String

    public init(id: String, name: String, detail: String) {
        self.id = id
        self.name = name
        self.detail = detail
    }
}

public struct SessionRequest {
    public let directory: URL
    public let key: UUID
    // 엔진이 발급한 세션 id, 파일 기반 엔진은 nil
    public let reference: String?

    public var file: URL { directory.appending(path: "\(key.uuidString).jsonl") }

    public init(directory: URL, key: UUID, reference: String?) {
        self.directory = directory
        self.key = key
        self.reference = reference
    }
}

public struct SessionOptions {
    public let executable: URL
    public let directory: URL
    // nil이면 저장하지 않는 세션
    public let session: SessionRequest?
    public let permission: String

    public init(executable: URL, directory: URL, session: SessionRequest?, permission: String) {
        self.executable = executable
        self.directory = directory
        self.session = session
        self.permission = permission
    }
}

public struct AgentState {
    public let model: AgentModel?
    public let effort: String
    public let permission: String?
    public let isStreaming: Bool

    public init(model: AgentModel?, effort: String, permission: String?, isStreaming: Bool) {
        self.model = model
        self.effort = effort
        self.permission = permission
        self.isStreaming = isStreaming
    }
}

public struct PromptImage {
    public let data: Data
    public let mimeType: String

    public init(data: Data, mimeType: String) {
        self.data = data
        self.mimeType = mimeType
    }
}

public struct AgentPrompt {
    public let message: String
    public let images: [PromptImage]

    public init(message: String, images: [PromptImage]) {
        self.message = message
        self.images = images
    }
}

public enum DialogAnswer {
    case confirm(Bool)
    case value(String)
    case cancel
}

public struct AgentFailure {
    public let message: String
    public let isNetwork: Bool

    public init(message: String, isNetwork: Bool) {
        self.message = message
        self.isNetwork = isNetwork
    }
}

public struct ToolUpdate {
    public let id: String
    public let name: String
    public let input: String
    // nil이면 기존 출력 유지
    public let output: String?
    public let finished: Bool
    public let failed: Bool

    public init(id: String, name: String, input: String, output: String?, finished: Bool, failed: Bool) {
        self.id = id
        self.name = name
        self.input = input
        self.output = output
        self.finished = finished
        self.failed = failed
    }
}

public enum AgentEvent {
    case turnStarted
    case retrying
    case idle
    case modelChanged(AgentModel?, effort: String?)
    case effortChanged(String)
    case assistantStarted
    case textDelta(String)
    case userMessage(String)
    case assistantMessage(String, failure: AgentFailure?)
    case tool(ToolUpdate)
    case dialog(EngineDialog)
    case dialogResolved(String)
    case errorNotice(String)
}

@MainActor
public protocol AgentAdapter {
    // 저장되는 값, 바꾸지 않음
    var id: String { get }
    var name: String { get }
    var executableName: String { get }
    // 비어 있으면 권한 기능 없음
    var permissionPresets: [PermissionPreset] { get }
    var defaultPermission: String { get }
    var fallbackVersion: String { get }
    var configDirectory: URL { get }

    func resolveExecutable(_ override: String) throws -> URL
    func connect(_ options: SessionOptions) throws -> any AgentSession
    // executableOverride는 설정의 실행 파일 경로
    func deleteSession(_ session: SessionRequest, executableOverride: String)
}

extension AgentAdapter {
    public func deleteSession(_ session: SessionRequest, executableOverride: String) {
        try? FileManager.default.removeItem(at: session.file)
    }
}

@MainActor
public protocol AgentSession: AnyObject {
    var onEvent: ((AgentEvent) -> Void)? { get set }
    var onDiagnostic: ((String) -> Void)? { get set }
    var onExit: ((Int32) -> Void)? { get set }

    var reference: String? { get }

    func version() async throws -> String
    func state() async throws -> AgentState
    func models() async throws -> [AgentModel]
    func history() async throws -> [TranscriptItem]
    func contextUsage() async -> ContextUsage?
    func setModel(_ model: AgentModel) async throws
    func setEffort(_ level: String) async throws
    // 반환값은 엔진이 실제 적용한 권한
    func setPermission(_ preset: String) async throws -> String
    // 반환값은 즉시 처리된 경우의 busy 상태, 그 외 nil
    func send(_ prompt: AgentPrompt) async throws -> Bool?
    // 반환값은 idle 도달 여부
    func abort() async throws -> Bool
    func answer(_ dialog: EngineDialog, with answer: DialogAnswer) async throws
    func close()
}
