import AgentKit
import Foundation
import JSONLAgent

// claude -p의 stream-json 입출력과 control_request 제어 프로토콜
@MainActor
final class ClaudeSession: AgentSession {
    var onEvent: ((AgentEvent) -> Void)?
    var onDiagnostic: ((String) -> Void)?
    var onExit: ((Int32) -> Void)?
    var reference: String? { nil }

    private let options: SessionOptions
    private let configDirectory: URL
    private let environment: [String: String]
    private let process: LineProcess
    private var pending: [String: CheckedContinuation<JSONObject, Error>] = [:]
    private var initialization: Task<JSONObject, Error>?
    private var catalog: [(model: AgentModel, resolved: String)] = []
    private var approvals: [String: JSONObject] = [:]
    private var permissionMode: String
    private var running = false
    private var interrupting = false
    private var nextID = 0

    // 앱이 Claude Code 안에서 실행되면 자식이 중첩 세션으로 동작
    static let nestedKeys: Set<String> = ["CLAUDECODE", "CLAUDE_PID", "CLAUDE_EFFORT", "CLAUDE_CODE_ENTRYPOINT",
                                          "CLAUDE_CODE_EXECPATH", "CLAUDE_CODE_SSE_PORT"]
    static let nestedPrefixes = ["CLAUDE_CODE_SESSION_", "CLAUDE_CODE_CHILD_", "CLAUDE_CODE_MESSAGING_"]

    init(_ options: SessionOptions, permission: String, configDirectory: URL = ClaudeTranscript.configDirectory) throws {
        self.options = options
        self.configDirectory = configDirectory
        permissionMode = permission
        environment = ExecutableLocator.environment(for: options.executable).filter { key, _ in
            !Self.nestedKeys.contains(key) && !Self.nestedPrefixes.contains { key.hasPrefix($0) }
        }
        // 실행 중 모두 허용으로 바꾸려면 시작 시 허용 필요, 기본 모드는 그대로
        var arguments = ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
                         "--include-partial-messages", "--permission-prompt-tool", "stdio",
                         "--allow-dangerously-skip-permissions", "--permission-mode", permission]
        if let session = options.session {
            let id = session.key.uuidString.lowercased()
            // 첫 메시지 전에는 기록 파일이 없어 이어 열 수 없음
            let saved = ClaudeTranscript.file(for: session.key, in: configDirectory) != nil
            arguments += saved ? ["--resume", id] : ["--session-id", id]
        } else {
            arguments.append("--no-session-persistence")
        }
        process = try LineProcess(executable: options.executable, arguments: arguments,
                                  directory: options.directory, environment: environment)
        process.onRecord = { [weak self] in self?.receive($0) }
        process.onDiagnostic = { [weak self] in self?.onDiagnostic?($0) }
        process.onExit = { [weak self] in self?.ended($0) }
    }

    func version() async throws -> String {
        try await runLocal(options.executable, ["--version"], directory: options.directory, environment: environment)
    }

    func state() async throws -> AgentState {
        let applied = try await control("get_settings")["applied"] as? JSONObject ?? [:]
        return AgentState(model: (applied["model"] as? String).map(model(resolved:)),
                          effort: applied["effort"] as? String ?? "off",
                          permission: permissionMode, isStreaming: running)
    }

    func models() async throws -> [AgentModel] {
        _ = try await initialized()
        return catalog.map(\.model)
    }

    func history() async throws -> [TranscriptItem] {
        guard let session = options.session,
              let file = ClaudeTranscript.file(for: session.key, in: configDirectory) else { return [] }
        return ClaudeTranscript.history(try Data(contentsOf: file))
    }

    func contextUsage() async -> ContextUsage? {
        guard let usage = try? await control("get_context_usage"),
              let tokens = (usage["totalTokens"] as? NSNumber)?.intValue, tokens > 0,
              let window = (usage["maxTokens"] as? NSNumber)?.intValue, window > 0 else { return nil }
        return ContextUsage(tokens: tokens, window: window, percent: Double(tokens) / Double(window) * 100)
    }

    func setModel(_ model: AgentModel) async throws {
        _ = try await control("set_model", ["model": model.modelID], timeout: .seconds(60))
    }

    func setEffort(_ level: String) async throws {
        _ = try await control("apply_flag_settings", ["settings": ["effortLevel": level]])
    }

    func setPermission(_ preset: String) async throws -> String {
        let result = try await control("set_permission_mode", ["mode": preset])
        permissionMode = result["mode"] as? String ?? preset
        return permissionMode
    }

    func send(_ prompt: AgentPrompt) async throws -> Bool? {
        _ = try await initialized()
        var content: Any = prompt.message
        if !prompt.images.isEmpty {
            content = prompt.images.map { image -> JSONObject in
                ["type": "image", "source": ["type": "base64", "media_type": image.mimeType,
                                             "data": image.data.base64EncodedString()]]
            } + [["type": "text", "text": prompt.message]]
        }
        try process.write(["type": "user", "message": ["role": "user", "content": content]])
        running = true
        onEvent?(.turnStarted)
        onEvent?(.userMessage(prompt.message))
        return nil
    }

    // 중단 후 result가 와야 idle
    func abort() async throws -> Bool {
        guard running else { return true }
        interrupting = true
        _ = try await control("interrupt", timeout: .seconds(30))
        return !running
    }

    func answer(_ dialog: EngineDialog, with answer: DialogAnswer) async throws {
        guard let request = approvals.removeValue(forKey: dialog.id) else {
            throw EngineError("이미 처리된 확인 요청입니다.")
        }
        let input = request["input"] as? JSONObject ?? [:]
        let decision: JSONObject
        switch answer {
        case .confirm(true):
            decision = ["behavior": "allow", "updatedInput": input]
        case .value(let value):
            var updated = input
            if request["tool_name"] as? String == "AskUserQuestion" {
                let questions = (input["questions"] as? [JSONObject] ?? []).compactMap { $0["question"] as? String }
                updated["answers"] = Dictionary(questions.map { ($0, value) }, uniquingKeysWith: { first, _ in first })
            }
            decision = ["behavior": "allow", "updatedInput": updated]
        case .confirm(false):
            decision = ["behavior": "deny", "message": "사용자가 거부했습니다."]
        case .cancel:
            decision = ["behavior": "deny", "message": "사용자가 취소했습니다.", "interrupt": true]
        }
        try process.write(["type": "control_response",
                           "response": ["subtype": "success", "request_id": dialog.id, "response": decision]])
    }

    func close() {
        process.close()
        failPending(CancellationError())
    }

    private func initialized() async throws -> JSONObject {
        if let initialization { return try await initialization.value }
        let task = Task {
            let result = try await self.request("initialize", [:], timeout: .seconds(60))
            self.catalog = (result["models"] as? [JSONObject] ?? []).compactMap { entry in
                // default는 다른 항목과 같은 모델이라 현재 모델 표시가 겹침
                guard let value = entry["value"] as? String, value != "default" else { return nil }
                let model = AgentModel(modelID: value, provider: "anthropic", name: entry["displayName"] as? String ?? value,
                                       supportsImages: true, localEndpoint: nil,
                                       levels: entry["supportedEffortLevels"] as? [String] ?? [])
                return (model, entry["resolvedModel"] as? String ?? value)
            }
            return result
        }
        initialization = task
        return try await task.value
    }

    private func control(_ subtype: String, _ fields: JSONObject = [:], timeout: Duration = .seconds(25)) async throws -> JSONObject {
        _ = try await initialized()
        return try await request(subtype, fields, timeout: timeout)
    }

    private func request(_ subtype: String, _ fields: JSONObject, timeout: Duration) async throws -> JSONObject {
        nextID += 1
        let id = "app-\(nextID)"
        var body = fields
        body["subtype"] = subtype
        let record: JSONObject = ["type": "control_request", "request_id": id, "request": body]
        return try await withCheckedThrowingContinuation { continuation in
            do { try process.write(record) } catch {
                continuation.resume(throwing: error)
                return
            }
            pending[id] = continuation
            Task { [weak self] in
                try? await Task.sleep(for: timeout)
                self?.pending.removeValue(forKey: id)?.resume(throwing: EngineError("Claude 응답 시간 초과 (\(subtype))"))
            }
        }
    }

    private func model(resolved: String) -> AgentModel {
        catalog.first { $0.resolved == resolved || $0.model.modelID == resolved }?.model
            ?? AgentModel(modelID: resolved, provider: "anthropic", name: resolved, supportsImages: true, localEndpoint: nil, levels: [])
    }

    private func receive(_ record: JSONObject) {
        // 하위 에이전트 내부 메시지는 표시하지 않음
        guard record["parent_tool_use_id"] is NSNull || record["parent_tool_use_id"] == nil else { return }
        switch record["type"] as? String {
        case "control_response":
            let response = record["response"] as? JSONObject ?? [:]
            guard let id = response["request_id"] as? String, let reply = pending.removeValue(forKey: id) else { return }
            if response["subtype"] as? String == "success" {
                reply.resume(returning: response["response"] as? JSONObject ?? [:])
            } else {
                reply.resume(throwing: EngineError(response["error"] as? String ?? "Claude 요청에 실패했습니다."))
            }
        case "control_request":
            incoming(record)
        case "control_cancel_request":
            guard let id = record["request_id"] as? String, approvals.removeValue(forKey: id) != nil else { return }
            onEvent?(.dialogResolved(id))
        case "stream_event":
            let event = record["event"] as? JSONObject ?? [:]
            let delta = event["delta"] as? JSONObject
            if event["type"] as? String == "message_start" {
                onEvent?(.assistantStarted)
            } else if delta?["type"] as? String == "text_delta", let text = delta?["text"] as? String {
                onEvent?(.textDelta(text))
            }
        case "assistant":
            let message = record["message"] as? JSONObject ?? [:]
            let text = ClaudeTranscript.text(message["content"])
            if !text.isEmpty { onEvent?(.assistantMessage(text, failure: nil)) }
            for call in ClaudeTranscript.toolCalls(message) {
                onEvent?(.tool(ToolUpdate(id: call.id, name: call.name, input: call.input, output: nil, finished: false, failed: false)))
            }
        case "user":
            for result in ClaudeTranscript.toolResults(record["message"] as? JSONObject ?? [:]) {
                onEvent?(.tool(ToolUpdate(id: result.id, name: "도구", input: "", output: result.output,
                                          finished: true, failed: result.failed)))
            }
        case "result":
            finishTurn(record)
        case "system":
            switch record["subtype"] as? String {
            case "init":
                if let mode = record["permissionMode"] as? String { permissionMode = mode }
                if let model = record["model"] as? String { onEvent?(.modelChanged(self.model(resolved: model), effort: nil)) }
            case "status":
                if let mode = record["permissionMode"] as? String { permissionMode = mode }
            case "api_retry":
                onEvent?(.retrying)
            default:
                break
            }
        default:
            break
        }
    }

    private func incoming(_ record: JSONObject) {
        guard let id = record["request_id"] as? String else { return }
        let request = record["request"] as? JSONObject ?? [:]
        guard request["subtype"] as? String == "can_use_tool" else {
            // 응답이 없으면 claude가 계속 기다림
            try? process.write(["type": "control_response",
                                "response": ["subtype": "error", "request_id": id, "error": "지원하지 않는 요청입니다."]])
            return
        }
        approvals[id] = request
        onEvent?(.dialog(Self.dialog(id: id, request: request)))
    }

    static func dialog(id: String, request: JSONObject) -> EngineDialog {
        let tool = request["tool_name"] as? String ?? "도구"
        let input = request["input"] as? JSONObject ?? [:]
        if tool == "AskUserQuestion" {
            let questions = input["questions"] as? [JSONObject] ?? []
            let options = questions.count == 1 ? (questions[0]["options"] as? [JSONObject] ?? []).compactMap { $0["label"] as? String } : []
            let message = questions.compactMap { question -> String? in
                guard let text = question["question"] as? String else { return nil }
                let labels = (question["options"] as? [JSONObject] ?? []).compactMap { $0["label"] as? String }
                return labels.isEmpty || !options.isEmpty ? text : text + "\n" + labels.joined(separator: ", ")
            }.joined(separator: "\n\n")
            return EngineDialog(id: id, kind: options.isEmpty ? .question : .select, title: "Claude 질문", message: message,
                                options: options, prefill: "", placeholder: "응답", secret: false)
        }
        let name = request["display_name"] as? String ?? tool
        let detail = [request["description"] as? String, String(ClaudeTranscript.toolInput(input).prefix(2000))]
            .compactMap { $0 }.filter { !$0.isEmpty }
        let message = detail.count == 2 && detail[1].contains(detail[0]) ? detail[1] : detail.joined(separator: "\n\n")
        return EngineDialog(id: id, kind: .confirm, title: "\(name) 실행 확인", message: message,
                            options: [], prefill: "", placeholder: "", secret: false)
    }

    private func finishTurn(_ result: JSONObject) {
        let interrupted = interrupting
        running = false
        interrupting = false
        let resolved = approvals.keys
        approvals.removeAll()
        for id in resolved { onEvent?(.dialogResolved(id)) }
        if !interrupted, result["is_error"] as? Bool == true || result["subtype"] as? String != "success" {
            let errors = (result["errors"] as? [String] ?? []).joined(separator: "\n")
            let message = result["result"] as? String ?? (errors.isEmpty ? "Claude 응답이 실패했습니다." : errors)
            let lowered = message.lowercased()
            onEvent?(.assistantMessage("", failure: AgentFailure(message: message, isNetwork: lowered.contains("connection")
                                                                    || lowered.contains("network"))))
        }
        onEvent?(.idle)
    }

    private func ended(_ status: Int32) {
        running = false
        approvals.removeAll()
        failPending(EngineError("Claude 연결이 종료되었습니다."))
        onExit?(status)
    }

    private func failPending(_ error: Error) {
        let replies = pending
        pending.removeAll()
        for reply in replies.values { reply.resume(throwing: error) }
    }
}
