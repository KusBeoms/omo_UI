import AgentKit
import Foundation
import JSONLAgent

@MainActor
final class CodexSession: AgentSession {
    var onEvent: ((AgentEvent) -> Void)?
    var onDiagnostic: ((String) -> Void)?
    var onExit: ((Int32) -> Void)?

    var reference: String? { options.session == nil ? nil : threadID }

    private struct PendingRequest {
        let id: Any
        let method: String
        let params: JSONObject
    }

    private let options: SessionOptions
    private let environment: [String: String]
    private let client: CodexClient
    private var preparation: Task<Void, Error>?
    private var threadID: String?
    private var turnID: String?
    private var completedTurnID: String?
    private var provider = "openai"
    private var modelSlug = ""
    private var effort: String?
    private var permission: String
    private var catalog: [AgentModel] = []
    private var defaultEfforts: [String: String] = [:]
    private var needsLogin = false
    private var usage: ContextUsage?
    private var tools: [String: ToolUpdate] = [:]
    private var outputs: [String: String] = [:]
    private var requests: [String: PendingRequest] = [:]
    // 질문 여러 개를 대화상자 하나씩 받고 모두 모이면 응답
    private var answers: [String: [String: [String]]] = [:]

    init(_ options: SessionOptions) throws {
        self.options = options
        let presets = CodexEngine().permissionPresets.map(\.id)
        permission = presets.contains(options.permission) ? options.permission : CodexEngine().defaultPermission
        environment = ExecutableLocator.environment(for: options.executable)
        client = try CodexClient(executable: options.executable, directory: options.directory, environment: environment)
        client.onNotification = { [weak self] method, params in self?.notification(method, params) }
        client.onRequest = { [weak self] id, method, params in self?.serverRequest(id, method, params) }
        client.onDiagnostic = { [weak self] line in self?.onDiagnostic?(line) }
        client.onExit = { [weak self] status in self?.onExit?(status) }
    }

    static func initialize(_ client: CodexClient) async throws -> JSONObject {
        let result = try await client.request("initialize", ["clientInfo": ["name": "omo_desktop", "title": "OmO Desktop", "version": "1.0"]])
        try client.notify("initialized")
        return result
    }

    private func prepare() async throws {
        if preparation == nil {
            preparation = Task { try await self.connectThread() }
        }
        try await preparation?.value
    }

    private func connectThread() async throws {
        _ = try await Self.initialize(client)
        try await readAccount()
        let settings = CodexPermission.preset(permission)
        var params: JSONObject = ["cwd": options.directory.path, "approvalPolicy": settings.approval, "sandbox": settings.sandbox]
        var result: JSONObject?
        if let reference = options.session?.reference {
            do {
                result = try await client.request("thread/resume", params.merging(["threadId": reference, "excludeTurns": true]) { $1 })
            } catch let error as CodexError where error.code == -32600 {
                // 턴이 없는 스레드는 기록이 없어 다시 열 수 없음
                onDiagnostic?(error.message)
            }
        }
        if result == nil {
            params["ephemeral"] = options.session == nil
            result = try await client.request("thread/start", params)
        }
        let thread = result?["thread"] as? JSONObject
        guard let id = thread?["id"] as? String else { throw EngineError("Codex 대화를 시작하지 못했습니다.") }
        threadID = id
        provider = result?["modelProvider"] as? String ?? provider
        modelSlug = result?["model"] as? String ?? ""
        effort = result?["reasoningEffort"] as? String
        catalog = try await fetchModels()
    }

    private func readAccount() async throws {
        let account = try await client.request("account/read", [:])
        needsLogin = account["requiresOpenaiAuth"] as? Bool == true && account["account"] as? JSONObject == nil
    }

    private func fetchModels() async throws -> [AgentModel] {
        var models: [AgentModel] = []
        var cursor: String?
        repeat {
            var params: JSONObject = [:]
            if let cursor { params["cursor"] = cursor }
            let page = try await client.request("model/list", params)
            let entries = (page["data"] as? [JSONObject] ?? []).filter { $0["hidden"] as? Bool != true }
            models += entries.compactMap { CodexItems.model($0, provider: provider) }
            cursor = page["nextCursor"] as? String
            defaultEfforts.merge(entries.compactMap { entry in
                (entry["model"] as? String).flatMap { slug in (entry["defaultReasoningEffort"] as? String).map { (slug, $0) } }
            }) { $1 }
        } while cursor != nil
        return models
    }

    private var currentModel: AgentModel? {
        guard !modelSlug.isEmpty else { return nil }
        return catalog.first { $0.modelID == modelSlug }
            ?? AgentModel(modelID: modelSlug, provider: provider, name: modelSlug, supportsImages: true, localEndpoint: nil, levels: [])
    }

    func version() async throws -> String {
        let text = try await runLocal(options.executable, ["--version"], directory: options.directory, environment: environment)
        return text.replacingOccurrences(of: "codex-cli ", with: "Codex ")
    }

    func state() async throws -> AgentState {
        try await prepare()
        return AgentState(model: currentModel, effort: effort ?? defaultEfforts[modelSlug] ?? "medium",
                          permission: permission, isStreaming: turnID != nil)
    }

    func models() async throws -> [AgentModel] {
        try await prepare()
        return catalog
    }

    func history() async throws -> [TranscriptItem] {
        try await prepare()
        guard let threadID, options.session?.reference == threadID else { return [] }
        var items: [TranscriptItem] = []
        var cursor: String?
        repeat {
            var params: JSONObject = ["threadId": threadID, "sortDirection": "asc", "limit": 200]
            if let cursor { params["cursor"] = cursor }
            let page = try await client.request("thread/items/list", params)
            items += (page["data"] as? [JSONObject] ?? []).compactMap { ($0["item"] as? JSONObject).flatMap(CodexItems.transcript) }
            cursor = page["nextCursor"] as? String
        } while cursor != nil
        return items
    }

    func contextUsage() async -> ContextUsage? { usage }

    func setModel(_ model: AgentModel) async throws {
        try await prepare()
        guard let selected = catalog.first(where: { $0.modelID == model.modelID }) else {
            throw EngineError("Codex에서 \(model.name) 모델을 찾지 못했습니다.")
        }
        modelSlug = selected.modelID
        if let effort, !selected.levels.contains(effort) { self.effort = nil }
    }

    func setEffort(_ level: String) async throws {
        try await prepare()
        if let levels = currentModel?.levels, !levels.isEmpty, !levels.contains(level) {
            throw EngineError("이 모델은 추론 수준 \(level)을 지원하지 않습니다.")
        }
        effort = level
    }

    // 다음 turn/start부터 적용
    func setPermission(_ preset: String) async throws -> String {
        guard CodexEngine().permissionPresets.contains(where: { $0.id == preset }) else {
            throw EngineError("알 수 없는 권한 설정입니다. \(preset)")
        }
        permission = preset
        return preset
    }

    func send(_ prompt: AgentPrompt) async throws -> Bool? {
        try await prepare()
        guard let threadID else { throw EngineError("Codex 대화가 연결되지 않았습니다.") }
        if needsLogin { try await readAccount() }
        if needsLogin { throw EngineError(CodexItems.loginMessage) }
        var input: [JSONObject] = [["type": "text", "text": prompt.message, "text_elements": []]]
        input += prompt.images.map { ["type": "image", "url": "data:\($0.mimeType);base64,\($0.data.base64EncodedString())"] }
        let settings = CodexPermission.preset(permission)
        var params: JSONObject = ["threadId": threadID, "input": input, "approvalPolicy": settings.approval,
                                  "sandboxPolicy": ["type": settings.sandboxPolicy]]
        if !modelSlug.isEmpty { params["model"] = modelSlug }
        if let effort { params["effort"] = effort }
        completedTurnID = nil
        let result = try await client.request("turn/start", params, timeout: .seconds(120))
        // 완료 알림이 이 응답 처리보다 먼저 올 수 있음
        if let turn = result["turn"] as? JSONObject, turn["status"] as? String == "inProgress", turnID == nil,
           turn["id"] as? String != completedTurnID {
            turnID = turn["id"] as? String
        }
        return nil
    }

    // 중단 결과는 turn/completed의 idle로 전달
    func abort() async throws -> Bool {
        guard let threadID, let turnID else { return true }
        do {
            _ = try await client.request("turn/interrupt", ["threadId": threadID, "turnId": turnID], timeout: .seconds(30))
        } catch {
            if self.turnID == nil { return true }
            throw error
        }
        return self.turnID == nil
    }

    func answer(_ dialog: EngineDialog, with answer: DialogAnswer) async throws {
        let key = dialog.id.components(separatedBy: "\n").first ?? dialog.id
        guard let request = requests[key] else { throw EngineError("이미 처리된 요청입니다.") }
        switch request.method {
        case "item/tool/requestUserInput":
            guard case .value(let value) = answer else {
                finish(key)
                for other in dialogIDs(key, request) where other != dialog.id { onEvent?(.dialogResolved(other)) }
                try client.respond(request.id, result: ["answers": [:]])
                return
            }
            let question = String(dialog.id.dropFirst(key.count + 1))
            answers[key, default: [:]][question] = [value]
            let total = (request.params["questions"] as? [JSONObject] ?? []).count
            guard answers[key]?.count ?? 0 >= total else { return }
            let collected = answers[key] ?? [:]
            finish(key)
            try client.respond(request.id, result: ["answers": collected.mapValues { ["answers": $0] }])
        default:
            finish(key)
            try client.respond(request.id, result: Self.decision(request, answer))
        }
    }

    func close() {
        client.close()
    }

    private func dialogIDs(_ key: String, _ request: PendingRequest) -> [String] {
        guard request.method == "item/tool/requestUserInput" else { return [key] }
        return (request.params["questions"] as? [JSONObject] ?? []).map { key + "\n" + ($0["id"] as? String ?? "") }
    }

    private func finish(_ key: String) {
        requests.removeValue(forKey: key)
        answers.removeValue(forKey: key)
    }

    nonisolated private static let approvalOptions = ["허용", "세션 동안 허용", "거부"]

    private static func decision(_ request: PendingRequest, _ answer: DialogAnswer) -> JSONObject {
        let choice: Int? = switch answer {
        case .confirm(let allowed): allowed ? 0 : 2
        case .value(let value): approvalOptions.firstIndex(of: value) ?? 2
        case .cancel: nil
        }
        switch request.method {
        case "item/permissions/requestApproval":
            guard let choice, choice < 2 else { return ["permissions": [:]] }
            return ["permissions": request.params["permissions"] as? JSONObject ?? [:], "scope": choice == 0 ? "turn" : "session"]
        case "mcpServer/elicitation/request":
            guard let choice else { return ["action": "cancel"] }
            return choice < 2 ? ["action": "accept", "content": [:]] : ["action": "decline"]
        case "execCommandApproval", "applyPatchApproval":
            guard let choice else { return ["decision": "abort"] }
            let decisions: [Any] = ["approved", "approved_for_session", ["denied": ["rejection": "사용자가 거부했습니다."]]]
            return ["decision": decisions[choice]]
        default:
            guard let choice else { return ["decision": "cancel"] }
            return ["decision": ["accept", "acceptForSession", "decline"][choice]]
        }
    }

    private func serverRequest(_ id: Any, _ method: String, _ params: JSONObject) {
        let key = "\(id)"
        let request = PendingRequest(id: id, method: method, params: params)
        func ask(_ title: String, _ message: String, kind: EngineDialog.Kind = .select, options: [String] = CodexSession.approvalOptions) {
            requests[key] = request
            onEvent?(.dialog(EngineDialog(id: key, kind: kind, title: title, message: message, options: options,
                                          prefill: "", placeholder: "", secret: false)))
        }
        let reason = params["reason"] as? String ?? ""
        switch method {
        case "item/commandExecution/requestApproval":
            let command = params["command"] as? String ?? tools[params["itemId"] as? String ?? ""]?.input ?? ""
            ask("명령 실행 확인", [command, reason].filter { !$0.isEmpty }.joined(separator: "\n\n"))
        case "item/fileChange/requestApproval":
            let files = tools[params["itemId"] as? String ?? ""]?.input ?? ""
            ask("파일 수정 확인", [files, reason].filter { !$0.isEmpty }.joined(separator: "\n\n"))
        case "item/permissions/requestApproval":
            ask("추가 권한 요청", [reason, Self.describe(params["permissions"])].filter { !$0.isEmpty }.joined(separator: "\n\n"),
                options: ["이번 턴만 허용", "세션 동안 허용", "거부"])
        case "execCommandApproval":
            let command = (params["command"] as? [String] ?? []).joined(separator: " ")
            ask("명령 실행 확인", [command, reason].filter { !$0.isEmpty }.joined(separator: "\n\n"))
        case "applyPatchApproval":
            let files = (params["fileChanges"] as? JSONObject ?? [:]).keys.sorted().joined(separator: "\n")
            ask("파일 수정 확인", [files, reason].filter { !$0.isEmpty }.joined(separator: "\n\n"))
        case "mcpServer/elicitation/request":
            let message = [params["message"] as? String ?? "", params["url"] as? String ?? ""].filter { !$0.isEmpty }
            ask("\(params["serverName"] as? String ?? "MCP") 요청", message.joined(separator: "\n\n"), kind: .confirm, options: [])
        case "item/tool/requestUserInput":
            let questions = params["questions"] as? [JSONObject] ?? []
            guard !questions.isEmpty else {
                try? client.respond(id, result: ["answers": [:]])
                return
            }
            requests[key] = request
            for question in questions {
                let choices = (question["options"] as? [JSONObject] ?? []).compactMap { $0["label"] as? String }
                onEvent?(.dialog(EngineDialog(id: key + "\n" + (question["id"] as? String ?? ""),
                                              kind: choices.isEmpty ? .input : .select,
                                              title: question["header"] as? String ?? "Codex 질문",
                                              message: question["question"] as? String ?? "", options: choices,
                                              prefill: "", placeholder: "", secret: question["isSecret"] as? Bool ?? false)))
            }
        default:
            try? client.reject(id, code: -32601, message: "OmO Desktop은 \(method) 요청을 지원하지 않습니다.")
        }
    }

    private static func describe(_ value: Any?) -> String {
        guard let value, JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    private func notification(_ method: String, _ params: JSONObject) {
        if let thread = params["threadId"] as? String, thread != threadID { return }
        switch method {
        case "turn/started":
            turnID = (params["turn"] as? JSONObject)?["id"] as? String
            onEvent?(.turnStarted)
        case "turn/completed":
            let turn = params["turn"] as? JSONObject
            if turn?["status"] as? String == "failed" {
                onEvent?(.assistantMessage("", failure: CodexItems.failure(turn?["error"] as? JSONObject)))
            }
            completedTurnID = turn?["id"] as? String ?? turnID
            turnID = nil
            tools = [:]
            outputs = [:]
            onEvent?(.idle)
        case "item/started":
            guard let item = params["item"] as? JSONObject else { return }
            switch item["type"] as? String {
            case "userMessage": onEvent?(.userMessage(CodexItems.userText(item)))
            case "agentMessage": onEvent?(.assistantStarted)
            default: track(CodexItems.tool(item, completed: false))
            }
        case "item/completed":
            guard let item = params["item"] as? JSONObject else { return }
            if item["type"] as? String == "agentMessage" {
                onEvent?(.assistantMessage(item["text"] as? String ?? "", failure: nil))
            } else if let update = CodexItems.tool(item, completed: true) {
                let id = update.id
                track(ToolUpdate(id: id, name: update.name, input: update.input, output: update.output ?? outputs[id],
                                 finished: true, failed: update.failed))
            }
        case "item/agentMessage/delta":
            if let delta = params["delta"] as? String { onEvent?(.textDelta(delta)) }
        case "item/commandExecution/outputDelta", "item/fileChange/outputDelta":
            guard let id = params["itemId"] as? String, let delta = params["delta"] as? String, let tool = tools[id] else { return }
            outputs[id, default: ""] += delta
            track(ToolUpdate(id: id, name: tool.name, input: tool.input, output: outputs[id], finished: false, failed: false))
        case "thread/tokenUsage/updated":
            guard let tokenUsage = params["tokenUsage"] as? JSONObject,
                  let window = (tokenUsage["modelContextWindow"] as? NSNumber)?.intValue, window > 0,
                  let tokens = ((tokenUsage["last"] as? JSONObject)?["totalTokens"] as? NSNumber)?.intValue else { return }
            usage = ContextUsage(tokens: tokens, window: window, percent: Double(tokens) / Double(window) * 100)
        case "thread/settings/updated":
            guard let settings = params["threadSettings"] as? JSONObject, let slug = settings["model"] as? String else { return }
            modelSlug = slug
            effort = settings["effort"] as? String
            onEvent?(.modelChanged(currentModel, effort: effort))
        case "serverRequest/resolved":
            guard let id = params["requestId"], let request = requests["\(id)"] else { return }
            finish("\(id)")
            for dialog in dialogIDs("\(id)", request) { onEvent?(.dialogResolved(dialog)) }
        case "error":
            guard let error = params["error"] as? JSONObject else { return }
            onEvent?(.errorNotice(CodexItems.failure(error).message))
        case "warning", "configWarning", "deprecationNotice":
            if let message = params["message"] as? String ?? params["summary"] as? String { onEvent?(.errorNotice(message)) }
        default:
            break
        }
    }

    private func track(_ update: ToolUpdate?) {
        guard let update else { return }
        tools[update.id] = update
        onEvent?(.tool(update))
    }
}
