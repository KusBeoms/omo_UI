import AgentKit
import Foundation

final class OmoSession: AgentSession {
    var onEvent: ((AgentEvent) -> Void)?
    var onDiagnostic: ((String) -> Void)?
    var onExit: ((Int32) -> Void)?

    private let options: SessionOptions
    private let rpc: RPC

    init(_ options: SessionOptions) throws {
        self.options = options
        rpc = try RPC(executable: options.executable, directory: options.directory,
                      session: options.sessionFile, permission: options.permission)
        rpc.onEvent = { [weak self] event in
            guard let self, let event = OmoDecoder.event(event) else { return }
            self.onEvent?(event)
        }
        rpc.onDiagnostic = { [weak self] message in self?.onDiagnostic?(message) }
        rpc.onExit = { [weak self] status in self?.onExit?(status) }
    }

    func version() async throws -> String {
        try await runLocal(options.executable, ["--version"], directory: options.directory)
    }

    func state() async throws -> AgentState {
        let state = try await rpc.request("get_state")
        return AgentState(model: OmoDecoder.model(state["model"] as? JSONObject),
                          effort: state["thinkingLevel"] as? String ?? "off",
                          permission: state["permissionPreset"] as? String,
                          isStreaming: state["isStreaming"] as? Bool ?? false)
    }

    func models() async throws -> [AgentModel] {
        let result = try await rpc.request("get_available_models")
        return (result["models"] as? [JSONObject])?.compactMap { OmoDecoder.model($0) } ?? []
    }

    func history() async throws -> [TranscriptItem] {
        let result = try await rpc.request("get_messages")
        return OmoDecoder.history(result["messages"] as? [JSONObject] ?? [])
    }

    func contextUsage() async -> ContextUsage? {
        let stats = try? await rpc.request("get_session_stats")
        return OmoDecoder.contextUsage(stats?["contextUsage"] as? JSONObject)
    }

    func setModel(_ model: AgentModel) async throws {
        _ = try await rpc.request("set_model", ["provider": model.provider, "modelId": model.modelID, "scope": "session"])
    }

    func setEffort(_ level: String) async throws {
        _ = try await rpc.request("set_thinking_level", ["level": level])
    }

    func setPermission(_ preset: String) async throws -> String {
        let result = try await rpc.request("set_permission_preset", ["permissionPreset": preset])
        return result["permissionPreset"] as? String ?? preset
    }

    func send(_ prompt: AgentPrompt) async throws -> Bool? {
        var command: JSONObject = ["message": prompt.message]
        if !prompt.images.isEmpty {
            command["images"] = prompt.images.map {
                ["type": "image", "data": $0.data.base64EncodedString(), "mimeType": $0.mimeType]
            }
        }
        let response = try await rpc.request("prompt", command, timeout: .seconds(120))
        guard response["disposition"] as? String == "handled" else { return nil }
        return (try? await state())?.isStreaming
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

    func close() {
        rpc.close()
    }
}
