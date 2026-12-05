import AgentKit
import Foundation
import JSONLAgent

@MainActor
final class OpencodeSession: AgentSession {
    var onEvent: ((AgentEvent) -> Void)?
    var onDiagnostic: ((String) -> Void)?
    var onExit: ((Int32) -> Void)?
    private(set) var reference: String?

    private let options: SessionOptions
    private let environment: [String: String]
    private let server: OpencodeServer
    private var stream = OpencodeStream()
    private var startup: Task<Void, Error>?
    private var catalog: [AgentModel] = []
    private var windows: [String: Int] = [:]
    private var denied: [JSON] = []
    private var model: AgentModel?
    private var variant = "off"
    private var preset: String
    // 저장하지 않는 세션에서 전송 시 만든 세션, 닫을 때 삭제
    private var temporary: String?

    init(_ options: SessionOptions, startTimeout: Duration = .seconds(30)) throws {
        self.options = options
        environment = ExecutableLocator.environment(for: options.executable)
        preset = OpencodeEngine.presets.contains { $0.id == options.permission } ? options.permission : OpencodeEngine.defaultPreset
        reference = options.session?.reference
        server = try OpencodeServer(executable: options.executable, directory: options.directory,
                                    environment: environment, startTimeout: startTimeout)
        server.onEvent = { [weak self] event in self?.receive(event) }
        server.onDiagnostic = { [weak self] line in self?.onDiagnostic?(line) }
        server.onExit = { [weak self] status in self?.onExit?(status) }
    }

    func version() async throws -> String {
        try await runLocal(options.executable, ["--version"], directory: options.directory, environment: environment)
    }

    func state() async throws -> AgentState {
        try await ready()
        return AgentState(model: model, effort: variant, permission: preset, isStreaming: stream.busy)
    }

    func models() async throws -> [AgentModel] {
        try await ready()
        return catalog
    }

    func history() async throws -> [TranscriptItem] {
        try await ready()
        guard let id = stream.sessionID else { return [] }
        let messages = try await server.request("GET", "/session/\(id)/message") as? [JSON] ?? []
        if let last = messages.last(where: { ($0["info"] as? JSON)?["role"] as? String == "assistant" })?["info"] as? JSON,
           let provider = last["providerID"] as? String, let modelID = last["modelID"] as? String {
            stream.restore(tokens: last["tokens"] as? JSON, model: "\(provider)/\(modelID)")
        }
        return OpencodeDecoder.history(messages)
    }

    func contextUsage() async -> ContextUsage? {
        guard let key = stream.tokenModel ?? model?.id else { return nil }
        return OpencodeDecoder.usage(stream.tokens, window: windows[key])
    }

    func setModel(_ model: AgentModel) async throws {
        try await ready()
        guard let found = catalog.first(where: { $0.id == model.id }) else {
            throw EngineError("opencode에서 사용할 수 없는 모델입니다. \(model.id)")
        }
        self.model = found
        if !found.levels.contains(variant) { variant = "off" }
    }

    func setEffort(_ level: String) async throws {
        try await ready()
        guard model?.levels.contains(level) ?? (level == "off") else {
            throw EngineError("현재 모델은 이 생각 깊이를 지원하지 않습니다. \(level)")
        }
        variant = level
    }

    func setPermission(_ preset: String) async throws -> String {
        guard OpencodeEngine.presets.contains(where: { $0.id == preset }) else {
            throw EngineError("알 수 없는 권한 설정입니다. \(preset)")
        }
        try await ready()
        if let id = stream.sessionID {
            try await server.request("PATCH", "/session/\(id)", body: ["permission": OpencodeDecoder.rules(preset, denied: denied)])
        }
        self.preset = preset
        return preset
    }

    func send(_ prompt: AgentPrompt) async throws -> Bool? {
        try await ready()
        let id = try await sessionID()
        var parts: [JSON] = prompt.message.isEmpty ? [] : [["type": "text", "text": prompt.message]]
        parts += prompt.images.map {
            ["type": "file", "mime": $0.mimeType, "url": "data:\($0.mimeType);base64,\($0.data.base64EncodedString())"]
        }
        var body: JSON = ["parts": parts]
        if let model { body["model"] = ["providerID": model.provider, "modelID": model.modelID] }
        if variant != "off" { body["variant"] = variant }
        try await server.request("POST", "/session/\(id)/prompt_async", body: body, timeout: 120)
        return nil
    }

    func abort() async throws -> Bool {
        try await ready()
        guard let id = stream.sessionID else { return true }
        return try await server.request("POST", "/session/\(id)/abort", timeout: 30) as? Bool ?? false
    }

    func answer(_ dialog: EngineDialog, with answer: DialogAnswer) async throws {
        try await ready()
        if dialog.id.hasPrefix("per") {
            try await server.request("POST", "/permission/\(dialog.id)/reply", body: ["reply": OpencodeDecoder.permissionReply(answer)])
            return
        }
        switch answer {
        case .value(let value):
            let count = max(stream.questionCounts[dialog.id] ?? 1, 1)
            try await server.request("POST", "/question/\(dialog.id)/reply",
                                     body: ["answers": Array(repeating: [value], count: count)])
        case .confirm, .cancel:
            try await server.request("POST", "/question/\(dialog.id)/reject")
        }
    }

    func close() {
        startup?.cancel()
        guard let temporary else { server.close(); return }
        self.temporary = nil
        Task { [server] in
            _ = try? await server.request("DELETE", "/session/\(temporary)", timeout: 3)
            server.close()
        }
    }

    private func ready() async throws {
        if startup == nil { startup = Task { try await start() } }
        try await startup?.value
    }

    private func start() async throws {
        try await server.subscribe()
        async let configResult = server.request("GET", "/config")
        async let providerResult = server.request("GET", "/config/providers")
        let (config, providers) = try await (configResult as? JSON, providerResult as? JSON)
        catalog = OpencodeDecoder.models(providers)
        windows = OpencodeDecoder.contextWindows(providers)
        denied = OpencodeDecoder.deniedRules(config)
        model = OpencodeDecoder.defaultModel(config: config, providers: providers).flatMap { key in catalog.first { $0.id == key } }
            ?? catalog.first
        guard options.session != nil else { return }
        if let id = reference, let info = try await existing(id) {
            stream.sessionID = id
            if let saved = info["model"] as? JSON, let provider = saved["providerID"] as? String, let modelID = saved["id"] as? String,
               let found = catalog.first(where: { $0.id == "\(provider)/\(modelID)" }) {
                model = found
                variant = found.levels.contains(OpencodeDecoder.variant(saved["variant"] as? String)) ? OpencodeDecoder.variant(saved["variant"] as? String) : "off"
            }
            let rules = OpencodeDecoder.rules(preset, denied: denied)
            if !OpencodeDecoder.endsWith(info["permission"] as? [JSON], rules) {
                try await server.request("PATCH", "/session/\(id)", body: ["permission": rules])
            }
        } else {
            reference = try await create()
            stream.sessionID = reference
        }
    }

    private func existing(_ id: String) async throws -> JSON? {
        do { return try await server.request("GET", "/session/\(id)") as? JSON }
        catch let error as OpencodeHTTPError where error.status == 404 { return nil }
    }

    private func create() async throws -> String {
        let info = try await server.request("POST", "/session", body: ["permission": OpencodeDecoder.rules(preset, denied: denied)]) as? JSON
        guard let id = info?["id"] as? String else { throw EngineError("opencode 세션을 만들 수 없습니다.") }
        return id
    }

    private func sessionID() async throws -> String {
        if let id = stream.sessionID { return id }
        let id = try await create()
        temporary = id
        stream.sessionID = id
        return id
    }

    private func receive(_ event: JSON) {
        for item in stream.receive(event) { onEvent?(item) }
        guard stream.idlePending else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self else { return }
            for item in self.stream.flush() { self.onEvent?(item) }
        }
    }
}
