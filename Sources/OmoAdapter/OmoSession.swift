import AgentKit
import Foundation
import JSONLAgent

final class OmoSession: JSONLSession {
    var callbacks = SessionCallbacks()
    let options: SessionOptions
    let rpc: RPC
    let engineName = "OmO"
    let environment = LocalProcess.environment

    init(_ options: SessionOptions) throws {
        self.options = options
        let session = options.session.map { ["--session", $0.file.path] } ?? ["--no-session"]
        rpc = try RPC(engineName: engineName, executable: options.executable, directory: options.directory,
                      arguments: ["--mode", "rpc", "--permission-preset", options.permission] + session,
                      environment: environment)
        forwardCallbacks()
    }

    func state() async throws -> AgentState {
        try await baseState()
    }

    func setModel(_ model: AgentModel) async throws {
        _ = try await rpc.request("set_model", ["provider": model.provider, "modelId": model.modelID, "scope": "session"])
    }

    func setPermission(_ preset: String) async throws -> String {
        let result = try await rpc.request("set_permission_preset", ["permissionPreset": preset])
        return result["permissionPreset"] as? String ?? preset
    }

    func abort() async throws -> Bool {
        let status = try await rpc.request("abort", ["awaitIdle": true, "clearQueue": true], timeout: .seconds(30))
        return status["idle"] as? Bool == true
    }

    func answer(_ dialog: EngineDialog, with answer: DialogAnswer) async throws {
        var payload: JSONObject = ["uiRequestId": dialog.id]
        switch answer {
        case .confirm(let confirmed):
            payload["confirmed"] = confirmed
        case .value(let value):
            if dialog.kind == .question {
                payload["answers"] = [:] as JSONObject
                payload["comment"] = value
            } else {
                payload["value"] = value
                if dialog.secret { payload["secret"] = true }
            }
        case .cancel:
            payload["cancelled"] = true
        }
        _ = try await rpc.request("extension_ui_response", payload, timeout: .seconds(8))
    }
}
