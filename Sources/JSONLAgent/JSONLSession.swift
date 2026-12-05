import AgentKit
import Foundation

public struct SessionCallbacks {
    public var onEvent: ((AgentEvent) -> Void)?
    public var onDiagnostic: ((String) -> Void)?
    public var onExit: ((Int32) -> Void)?

    public init() {}
}

@MainActor
public protocol JSONLSession: AgentSession {
    var rpc: RPC { get }
    var options: SessionOptions { get }
    var engineName: String { get }
    var environment: [String: String] { get }
    var callbacks: SessionCallbacks { get set }
}

extension JSONLSession {
    public var onEvent: ((AgentEvent) -> Void)? {
        get { callbacks.onEvent }
        set { callbacks.onEvent = newValue }
    }
    public var onDiagnostic: ((String) -> Void)? {
        get { callbacks.onDiagnostic }
        set { callbacks.onDiagnostic = newValue }
    }
    public var onExit: ((Int32) -> Void)? {
        get { callbacks.onExit }
        set { callbacks.onExit = newValue }
    }
    public var reference: String? { nil }

    public func forwardCallbacks() {
        rpc.onEvent = { [weak self] event in
            guard let self, let event = JSONLDecoder.event(event, engineName: self.engineName) else { return }
            self.onEvent?(event)
        }
        rpc.onDiagnostic = { [weak self] message in self?.onDiagnostic?(message) }
        rpc.onExit = { [weak self] status in self?.onExit?(status) }
    }

    public func version() async throws -> String {
        try await runLocal(options.executable, ["--version"], directory: options.directory, environment: environment)
    }

    public func baseState() async throws -> AgentState {
        let state = try await rpc.request("get_state")
        return AgentState(model: JSONLDecoder.model(state["model"] as? JSONObject),
                          effort: state["thinkingLevel"] as? String ?? "off",
                          permission: state["permissionPreset"] as? String,
                          isStreaming: state["isStreaming"] as? Bool ?? false)
    }

    public func models() async throws -> [AgentModel] {
        let result = try await rpc.request("get_available_models")
        return (result["models"] as? [JSONObject])?.compactMap { JSONLDecoder.model($0) } ?? []
    }

    public func history() async throws -> [TranscriptItem] {
        let result = try await rpc.request("get_messages")
        return JSONLDecoder.history(result["messages"] as? [JSONObject] ?? [])
    }

    public func contextUsage() async -> ContextUsage? {
        let stats = try? await rpc.request("get_session_stats")
        return JSONLDecoder.contextUsage(stats?["contextUsage"] as? JSONObject)
    }

    public func setEffort(_ level: String) async throws {
        _ = try await rpc.request("set_thinking_level", ["level": level])
    }

    public func send(_ prompt: AgentPrompt) async throws -> Bool? {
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

    public func close() {
        rpc.close()
    }
}
