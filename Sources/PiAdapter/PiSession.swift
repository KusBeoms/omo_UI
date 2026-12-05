import AgentKit
import Foundation
import JSONLAgent

final class PiSession: JSONLSession {
    var callbacks = SessionCallbacks()
    let options: SessionOptions
    let rpc: RPC
    let engineName = "pi"
    let environment: [String: String]

    init(_ options: SessionOptions) throws {
        self.options = options
        // pi는 env node 스크립트: 같은 폴더의 node 우선
        var environment = LocalProcess.environment
        environment["PATH"] = options.executable.deletingLastPathComponent().path + ":" + (environment["PATH"] ?? "")
        self.environment = environment
        let session = options.session.map { ["--session", $0.file.path] } ?? ["--no-session"]
        rpc = try RPC(engineName: engineName, executable: options.executable, directory: options.directory,
                      arguments: ["--mode", "rpc"] + session, environment: environment)
        forwardCallbacks()
    }

    func state() async throws -> AgentState {
        let state = try await baseState()
        let result = try await rpc.request("get_available_thinking_levels")
        var model = state.model
        if let levels = result["levels"] as? [String] { model?.levels = levels }
        return AgentState(model: model, effort: state.effort, permission: nil, isStreaming: state.isStreaming)
    }

    func setModel(_ model: AgentModel) async throws {
        _ = try await rpc.request("set_model", ["provider": model.provider, "modelId": model.modelID])
    }

    func setPermission(_ preset: String) async throws -> String {
        throw EngineError("pi는 도구 실행 권한 설정을 지원하지 않습니다.")
    }

    // abort 응답은 idle 도달 후, 데이터 없음
    func abort() async throws -> Bool {
        _ = try await rpc.request("clear_queue")
        _ = try await rpc.request("abort", timeout: .seconds(30))
        return true
    }

    // extension_ui_response에는 응답 없음, id는 요청 id
    func answer(_ dialog: EngineDialog, with answer: DialogAnswer) async throws {
        var payload: JSONObject = ["type": "extension_ui_response", "id": dialog.id]
        switch answer {
        case .confirm(let confirmed): payload["confirmed"] = confirmed
        case .value(let value): payload["value"] = value
        case .cancel: payload["cancelled"] = true
        }
        try rpc.write(payload)
    }
}
