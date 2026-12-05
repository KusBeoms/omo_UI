import AgentKit
import Foundation

enum JSONLDecoder {
    static func model(_ object: JSONObject?) -> AgentModel? {
        guard let object, let modelID = object["id"] as? String, let provider = object["provider"] as? String else { return nil }
        let url = (object["baseUrl"] as? String).flatMap(URL.init(string:))
        var localEndpoint: String?
        if let url, let host = url.host, ["127.0.0.1", "localhost", "::1", "[::1]"].contains(host) {
            localEndpoint = url.port.map { "\(host):\($0)" } ?? host
        }
        return AgentModel(
            modelID: modelID,
            provider: provider,
            name: object["name"] as? String ?? modelID,
            supportsImages: (object["input"] as? [String])?.contains("image") == true,
            localEndpoint: localEndpoint,
            levels: object["supportedThinkingLevels"] as? [String]
                ?? ((object["reasoning"] as? Bool == true) ? ["off", "minimal", "low", "medium", "high"] : ["off"]))
    }

    static func contextUsage(_ usage: JSONObject?) -> ContextUsage? {
        guard let tokens = (usage?["tokens"] as? NSNumber)?.intValue, tokens > 0,
              let window = (usage?["contextWindow"] as? NSNumber)?.intValue, window > 0 else { return nil }
        let percent = (usage?["percent"] as? NSNumber)?.doubleValue ?? Double(tokens) / Double(window) * 100
        return ContextUsage(tokens: tokens, window: window, percent: percent)
    }

    static func event(_ event: JSONObject, engineName: String) -> AgentEvent? {
        switch event["type"] as? String {
        case "agent_start":
            return .turnStarted
        case "agent_end":
            return event["willRetry"] as? Bool == true ? .retrying : nil
        case "agent_idle", "agent_settled":
            return .idle
        case "model_changed":
            return .modelChanged(model(event["model"] as? JSONObject), effort: event["thinkingLevel"] as? String)
        case "thinking_level_changed":
            return (event["level"] as? String).map { .effortChanged($0) }
        case "message_start":
            return (event["message"] as? JSONObject)?["role"] as? String == "assistant" ? .assistantStarted : nil
        case "message_update":
            guard let delta = event["assistantMessageEvent"] as? JSONObject,
                  delta["type"] as? String == "text_delta", let text = delta["delta"] as? String else { return nil }
            return .textDelta(text)
        case "message_end":
            return messageEnd(event["message"] as? JSONObject)
        case "tool_execution_start", "tool_execution_update", "tool_execution_end":
            return tool(event)
        case "extension_ui_request":
            return uiRequest(event, engineName: engineName)
        case "question_resolved", "ui_request_settled":
            return ((event["uiRequestId"] ?? event["id"]) as? String).map { .dialogResolved($0) }
        default:
            return nil
        }
    }

    static func history(_ messages: [JSONObject]) -> [TranscriptItem] {
        var history: [TranscriptItem] = []
        for message in messages {
            let text = content(message["content"])
            switch message["role"] as? String {
            case "user": history.append(TranscriptItem(kind: .user, text: text))
            case "assistant":
                if !text.isEmpty { history.append(TranscriptItem(kind: .assistant, text: text)) }
                for call in (message["content"] as? [JSONObject] ?? []) where call["type"] as? String == "toolCall" {
                    guard let id = call["id"] as? String else { continue }
                    let activity = ToolActivity(id: id, name: call["name"] as? String ?? "도구", input: toolInput(call["arguments"]), done: true)
                    history.append(TranscriptItem(kind: .tool(activity)))
                }
            case "toolResult":
                guard let id = message["toolCallId"] as? String,
                      let index = history.lastIndex(where: { if case .tool(let tool) = $0.kind { tool.id == id } else { false } }),
                      case .tool(var activity) = history[index].kind else { continue }
                activity.output = text
                activity.failed = message["isError"] as? Bool ?? false
                history[index].kind = .tool(activity)
            default: break
            }
        }
        return history
    }

    private static func messageEnd(_ message: JSONObject?) -> AgentEvent? {
        guard let message else { return nil }
        let body = content(message["content"])
        switch message["role"] as? String {
        case "user":
            return .userMessage(body)
        case "assistant":
            var failure: AgentFailure?
            if let error = message["errorMessage"] as? String, message["stopReason"] as? String != "aborted" {
                let category = (message["providerDiagnostic"] as? JSONObject)?["category"] as? String
                failure = AgentFailure(message: error, isNetwork: category == "network" || error == "Connection error.")
            }
            return .assistantMessage(body, failure: failure)
        default:
            return nil
        }
    }

    private static func tool(_ event: JSONObject) -> AgentEvent? {
        guard let id = event["toolCallId"] as? String else { return nil }
        let partial = (event["result"] ?? event["partialResult"]) as? JSONObject
        let finished = event["type"] as? String == "tool_execution_end"
        return .tool(ToolUpdate(id: id,
                                name: event["toolName"] as? String ?? "도구",
                                input: toolInput(event["args"]),
                                output: partial.map { content($0["content"]) },
                                finished: finished,
                                failed: finished && (event["isError"] as? Bool ?? false)))
    }

    private static func uiRequest(_ event: JSONObject, engineName: String) -> AgentEvent? {
        guard let method = event["method"] as? String else { return nil }
        if method == "notify" {
            guard event["notifyType"] as? String == "error", let message = event["message"] as? String else { return nil }
            return .errorNotice(message)
        }
        guard let kind = EngineDialog.Kind(rawValue: method), let id = event["id"] as? String else { return nil }
        let questions = (event["questions"] as? [JSONObject] ?? []).compactMap { question -> String? in
            guard let text = question["question"] as? String else { return nil }
            let options = (question["options"] as? [JSONObject] ?? []).compactMap { $0["label"] as? String }
            return options.isEmpty ? text : text + "\n" + options.joined(separator: " · ")
        }
        let message = ([event["message"] as? String ?? event["prompt"] as? String].compactMap { $0 } + questions)
            .joined(separator: "\n\n")
        return .dialog(EngineDialog(id: id, kind: kind, title: event["title"] as? String ?? engineName, message: message,
                                    options: event["options"] as? [String] ?? [],
                                    prefill: event["prefill"] as? String ?? "",
                                    placeholder: event["placeholder"] as? String ?? "응답",
                                    secret: event["secret"] as? Bool ?? false))
    }

    private static func content(_ value: Any?) -> String {
        if let text = value as? String { return text }
        return (value as? [JSONObject] ?? []).compactMap {
            $0["type"] as? String == "text" ? $0["text"] as? String : nil
        }.joined(separator: "\n\n")
    }

    private static func toolInput(_ value: Any?) -> String {
        guard let value = value as? JSONObject else { return "" }
        if let command = value["command"] as? String { return command }
        if let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]) {
            return String(decoding: data, as: UTF8.self)
        }
        return ""
    }
}
