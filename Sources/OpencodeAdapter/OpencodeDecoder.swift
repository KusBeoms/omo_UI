import AgentKit
import Foundation

typealias JSON = [String: Any]

enum OpencodeDecoder {
    static let levelOrder = ["none", "minimal", "low", "medium", "high", "xhigh", "max"]
    static let readTools = ["read", "glob", "grep", "list", "lsp", "todoread", "todowrite", "question", "skill"]
    static let permissionOptions = ["이번만 허용", "항상 허용", "거부"]

    static func models(_ providers: JSON?) -> [AgentModel] {
        (providers?["providers"] as? [JSON] ?? []).flatMap { provider -> [AgentModel] in
            guard let providerID = provider["id"] as? String else { return [] }
            let baseURL = (provider["options"] as? JSON)?["baseURL"] as? String
            return (provider["models"] as? JSON ?? [:]).compactMap { key, value in
                (value as? JSON).map { model($0, id: key, provider: providerID, baseURL: baseURL) }
            }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    static func model(_ object: JSON, id: String, provider: String, baseURL: String?) -> AgentModel {
        let capabilities = object["capabilities"] as? JSON
        let api = (object["api"] as? JSON)?["url"] as? String
        return AgentModel(modelID: object["id"] as? String ?? id, provider: provider,
                          name: object["name"] as? String ?? id,
                          supportsImages: (capabilities?["input"] as? JSON)?["image"] as? Bool ?? false,
                          localEndpoint: localEndpoint(baseURL) ?? localEndpoint(api),
                          levels: levels(object["variants"] as? JSON))
    }

    static func contextWindows(_ providers: JSON?) -> [String: Int] {
        var windows: [String: Int] = [:]
        for provider in providers?["providers"] as? [JSON] ?? [] {
            guard let providerID = provider["id"] as? String else { continue }
            for (key, value) in provider["models"] as? JSON ?? [:] {
                if let limit = ((value as? JSON)?["limit"] as? JSON)?["context"] as? NSNumber { windows["\(providerID)/\(key)"] = limit.intValue }
            }
        }
        return windows
    }

    static func localEndpoint(_ address: String?) -> String? {
        guard let url = address.flatMap(URL.init(string:)), let host = url.host,
              ["127.0.0.1", "localhost", "::1", "[::1]"].contains(host) else { return nil }
        return url.port.map { "\(host):\($0)" } ?? host
    }

    // JSON 객체 순서 유실, 알려진 순서로 정렬
    static func levels(_ variants: JSON?) -> [String] {
        let keys = (variants ?? [:]).keys.sorted {
            let (a, b) = (levelOrder.firstIndex(of: $0) ?? levelOrder.count, levelOrder.firstIndex(of: $1) ?? levelOrder.count)
            return a == b ? $0 < $1 : a < b
        }
        return ["off"] + keys
    }

    static func defaultModel(config: JSON?, providers: JSON?) -> String? {
        if let configured = config?["model"] as? String { return configured }
        let defaults = providers?["default"] as? [String: String] ?? [:]
        guard let provider = (providers?["providers"] as? [JSON])?.compactMap({ $0["id"] as? String }).first(where: { defaults[$0] != nil }) else { return nil }
        return "\(provider)/\(defaults[provider] ?? "")"
    }

    static func variant(_ value: String?) -> String {
        guard let value, value != "default", !value.isEmpty else { return "off" }
        return value
    }

    static func rules(_ preset: String, denied: [JSON]) -> [JSON] {
        func rule(_ permission: String, _ action: String) -> JSON { ["permission": permission, "pattern": "*", "action": action] }
        let reads = readTools.map { rule($0, "allow") }
        let base: [JSON] = switch preset {
        case "auto": [rule("*", "allow")]
        case "read-only": [rule("*", "deny")] + reads
        case "accept-edits": [rule("*", "ask")] + reads + [rule("edit", "allow")]
        default: [rule("*", "ask")] + reads
        }
        // 사용자 설정의 deny는 프리셋보다 우선
        return base + denied
    }

    static func deniedRules(_ config: JSON?) -> [JSON] {
        guard let permission = config?["permission"] as? JSON else { return [] }
        return permission.keys.sorted().flatMap { name -> [JSON] in
            if permission[name] as? String == "deny" { return [["permission": name, "pattern": "*", "action": "deny"]] }
            let patterns = permission[name] as? [String: String] ?? [:]
            return patterns.keys.sorted().filter { patterns[$0] == "deny" }
                .map { ["permission": name, "pattern": $0, "action": "deny"] }
        }
    }

    static func endsWith(_ rules: [JSON]?, _ tail: [JSON]) -> Bool {
        guard let rules, rules.count >= tail.count else { return false }
        return zip(rules.suffix(tail.count), tail).allSatisfy { NSDictionary(dictionary: $0).isEqual(to: $1) }
    }

    static func history(_ messages: [JSON]) -> [TranscriptItem] {
        var items: [TranscriptItem] = []
        for message in messages {
            let info = message["info"] as? JSON ?? [:]
            let parts = message["parts"] as? [JSON] ?? []
            let body = text(parts)
            switch info["role"] as? String {
            case "user":
                if !body.isEmpty { items.append(TranscriptItem(kind: .user, text: body)) }
            case "assistant":
                for part in parts {
                    if part["type"] as? String == "text", let text = visibleText(part), !text.isEmpty {
                        if case .assistant = items.last?.kind { items[items.count - 1].text += "\n\n" + text }
                        else { items.append(TranscriptItem(kind: .assistant, text: text)) }
                    } else if let update = tool(part) {
                        let activity = ToolActivity(id: update.id, name: update.name, input: update.input, output: update.output ?? "",
                                                    done: true, failed: update.failed)
                        items.append(TranscriptItem(kind: .tool(activity)))
                    }
                }
                if let failure = failure(info["error"] as? JSON) { items.append(TranscriptItem(kind: .notice, text: failure.message)) }
            default: break
            }
        }
        return items
    }

    static func visibleText(_ part: JSON) -> String? {
        guard part["synthetic"] as? Bool != true, part["ignored"] as? Bool != true else { return nil }
        return part["text"] as? String
    }

    static func text(_ parts: [JSON]) -> String {
        parts.filter { $0["type"] as? String == "text" }.compactMap(visibleText).filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    static func tool(_ part: JSON) -> ToolUpdate? {
        guard part["type"] as? String == "tool", let state = part["state"] as? JSON else { return nil }
        let status = state["status"] as? String
        let output: String? = switch status {
        case "completed": state["output"] as? String ?? ""
        case "error": state["error"] as? String ?? ""
        default: (state["metadata"] as? JSON)?["output"] as? String
        }
        return ToolUpdate(id: part["callID"] as? String ?? part["id"] as? String ?? "",
                          name: part["tool"] as? String ?? "도구", input: input(state["input"]),
                          output: output, finished: status == "completed" || status == "error", failed: status == "error")
    }

    static func input(_ value: Any?) -> String {
        guard let value = value as? JSON, !value.isEmpty else { return "" }
        if let command = value["command"] as? String { return command }
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    static func failure(_ error: JSON?) -> AgentFailure? {
        guard let error, let name = error["name"] as? String, name != "MessageAbortedError" else { return nil }
        let data = error["data"] as? JSON
        let message = data?["message"] as? String ?? name
        let network = ["ECONNREFUSED", "fetch failed", "Unable to connect", "ConnectionRefused"].contains { message.contains($0) }
        return AgentFailure(message: message, isNetwork: network)
    }

    static func usage(_ tokens: JSON?, window: Int?) -> ContextUsage? {
        guard let tokens, let window, window > 0 else { return nil }
        func number(_ value: Any?) -> Int { (value as? NSNumber)?.intValue ?? 0 }
        let cache = tokens["cache"] as? JSON
        let total = number(tokens["input"]) + number(tokens["output"]) + number(tokens["reasoning"])
            + number(cache?["read"]) + number(cache?["write"])
        guard total > 0 else { return nil }
        return ContextUsage(tokens: total, window: window, percent: Double(total) / Double(window) * 100)
    }

    static func permissionDialog(_ request: JSON) -> EngineDialog? {
        guard let id = request["id"] as? String else { return nil }
        let patterns = (request["patterns"] as? [String] ?? []).filter { $0 != "*" }
        let canAlways = !(request["always"] as? [String] ?? []).isEmpty
        return EngineDialog(id: id, kind: .select, title: "opencode 권한 요청",
                            message: ([request["permission"] as? String ?? "도구"] + patterns).joined(separator: "\n"),
                            options: canAlways ? permissionOptions : [permissionOptions[0], permissionOptions[2]],
                            prefill: "", placeholder: "", secret: false)
    }

    static func questionDialog(_ request: JSON) -> EngineDialog? {
        guard let id = request["id"] as? String else { return nil }
        let questions = request["questions"] as? [JSON] ?? []
        let labels = { (question: JSON) in (question["options"] as? [JSON] ?? []).compactMap { $0["label"] as? String } }
        if questions.count == 1, let question = questions.first, !labels(question).isEmpty,
           question["multiple"] as? Bool != true, question["custom"] as? Bool != true {
            return EngineDialog(id: id, kind: .select, title: question["header"] as? String ?? "opencode 질문",
                                message: question["question"] as? String ?? "", options: labels(question),
                                prefill: "", placeholder: "", secret: false)
        }
        let message = questions.map { question in
            let text = question["question"] as? String ?? ""
            let options = labels(question)
            return options.isEmpty ? text : text + "\n" + options.joined(separator: " · ")
        }.joined(separator: "\n\n")
        return EngineDialog(id: id, kind: .question, title: "opencode 질문", message: message, options: [],
                            prefill: "", placeholder: "응답", secret: false)
    }

    static func permissionReply(_ answer: DialogAnswer) -> String {
        switch answer {
        case .confirm(true), .value(permissionOptions[0]): "once"
        case .value(permissionOptions[1]): "always"
        default: "reject"
        }
    }
}

// SSE 이벤트를 세션 하나의 AgentEvent로 변환
struct OpencodeStream {
    var sessionID: String?
    private(set) var busy = false
    private(set) var tokens: JSON?
    private(set) var tokenModel: String?
    private(set) var questionCounts: [String: Int] = [:]
    private var children: Set<String> = []
    private var roles: [String: String] = [:]
    private var textParts: [String: String] = [:]
    private var partMessage: [String: String] = [:]
    private var announced: Set<String> = []
    private var open: [String] = []
    private var finished: Set<String> = []
    // 오류 응답은 idle 뒤에 완료되므로 idle을 미룸
    private(set) var idlePending = false

    mutating func restore(tokens: JSON?, model: String?) {
        self.tokens = tokens
        tokenModel = model
    }

    mutating func receive(_ event: JSON) -> [AgentEvent] {
        let properties = event["properties"] as? JSON ?? [:]
        let type = event["type"] as? String
        if type == "tui.toast.show" {
            guard properties["variant"] as? String == "error", let message = properties["message"] as? String else { return [] }
            return [.errorNotice(message)]
        }
        guard let sessionID, let owner = properties["sessionID"] as? String else { return [] }
        if type == "session.created", let info = properties["info"] as? JSON, let parent = info["parentID"] as? String,
           parent == sessionID || children.contains(parent) {
            children.insert(owner)
            return []
        }
        if owner != sessionID {
            guard children.contains(owner) else { return [] }
            return dialogEvent(type, properties)
        }
        switch type {
        case "session.status":
            switch (properties["status"] as? JSON)?["type"] as? String {
            case "busy":
                guard !busy else { return [] }
                busy = true
                return flush() + [.turnStarted]
            case "idle":
                guard busy else { return [] }
                busy = false
                if open.isEmpty { return [.idle] }
                idlePending = true
                return []
            case "retry":
                let message = (properties["status"] as? JSON)?["message"] as? String
                return [.retrying] + (message.map { [.errorNotice($0)] } ?? [])
            default: return []
            }
        case "session.error":
            let error = properties["error"] as? JSON
            guard let name = error?["name"] as? String, name != "MessageAbortedError" else { return [] }
            return [.errorNotice((error?["data"] as? JSON)?["message"] as? String ?? name)]
        case "message.updated":
            return message(properties["info"] as? JSON ?? [:])
        case "message.part.updated":
            return part(properties["part"] as? JSON ?? [:])
        case "message.part.delta":
            guard properties["field"] as? String == "text", let id = properties["partID"] as? String,
                  let delta = properties["delta"] as? String, textParts[id] != nil,
                  roles[properties["messageID"] as? String ?? ""] == "assistant" else { return [] }
            textParts[id, default: ""] += delta
            return [.textDelta(delta)]
        default:
            return dialogEvent(type, properties)
        }
    }

    mutating func flush() -> [AgentEvent] {
        guard idlePending else { return [] }
        idlePending = false
        let events = open.map { AgentEvent.assistantMessage(body($0), failure: nil) }
        finished.formUnion(open)
        open = []
        return events + [.idle]
    }

    private func body(_ messageID: String) -> String {
        partMessage.filter { $0.value == messageID }.keys.sorted().compactMap { textParts[$0] }
            .filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    private mutating func dialogEvent(_ type: String?, _ properties: JSON) -> [AgentEvent] {
        switch type {
        case "permission.asked": OpencodeDecoder.permissionDialog(properties).map { [.dialog($0)] } ?? []
        case "question.asked":
            OpencodeDecoder.questionDialog(properties).map { dialog in
                questionCounts[dialog.id] = (properties["questions"] as? [JSON])?.count ?? 1
                return [.dialog(dialog)]
            } ?? []
        case "permission.replied", "question.replied", "question.rejected":
            (properties["requestID"] as? String).map { [.dialogResolved($0)] } ?? []
        default: []
        }
    }

    private mutating func message(_ info: JSON) -> [AgentEvent] {
        guard let id = info["id"] as? String, let role = info["role"] as? String else { return [] }
        roles[id] = role
        guard role == "assistant" else { return [] }
        var events: [AgentEvent] = []
        if !announced.contains(id) {
            announced.insert(id)
            open.append(id)
            events.append(.assistantStarted)
        }
        if let tokens = info["tokens"] as? JSON, let provider = info["providerID"] as? String, let model = info["modelID"] as? String {
            self.tokens = tokens
            tokenModel = "\(provider)/\(model)"
        }
        let done = (info["time"] as? JSON)?["completed"] != nil || info["error"] != nil
        if done, !finished.contains(id) {
            finished.insert(id)
            open.removeAll { $0 == id }
            events.append(.assistantMessage(body(id), failure: OpencodeDecoder.failure(info["error"] as? JSON)))
            if idlePending, open.isEmpty {
                idlePending = false
                events.append(.idle)
            }
        }
        return events
    }

    private mutating func part(_ part: JSON) -> [AgentEvent] {
        guard let id = part["id"] as? String, let messageID = part["messageID"] as? String else { return [] }
        if let update = OpencodeDecoder.tool(part) { return [.tool(update)] }
        guard part["type"] as? String == "text", let text = OpencodeDecoder.visibleText(part) else { return [] }
        partMessage[id] = messageID
        textParts[id] = text
        guard roles[messageID] == "user", !text.isEmpty, !announced.contains(messageID) else { return [] }
        announced.insert(messageID)
        return [.userMessage(text)]
    }
}
