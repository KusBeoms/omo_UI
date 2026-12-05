import AgentKit
import Foundation
import JSONLAgent

enum CodexItems {
    static let loginMessage = "Codex에 로그인되어 있지 않습니다. 터미널에서 codex login을 실행한 뒤 다시 시도하세요."

    static func userText(_ item: JSONObject) -> String {
        let content = item["content"] as? [JSONObject] ?? []
        return content.compactMap { input -> String? in
            switch input["type"] as? String {
            case "text": input["text"] as? String
            case "image", "localImage": "[이미지]"
            default: nil
            }
        }.joined(separator: "\n")
    }

    // started가 아니면 inProgress 상태라도 끝난 것으로 봄
    static func tool(_ item: JSONObject, completed: Bool) -> ToolUpdate? {
        guard let id = item["id"] as? String, let type = item["type"] as? String else { return nil }
        let status = item["status"] as? String
        let finished = completed || (status != nil && status != "inProgress")
        var failed = status == "failed" || status == "declined"
        let name: String
        let input: String
        var output: String?
        switch type {
        case "commandExecution":
            name = "명령"
            input = item["command"] as? String ?? ""
            output = item["aggregatedOutput"] as? String
            if let code = (item["exitCode"] as? NSNumber)?.intValue, code != 0 { failed = true }
        case "fileChange":
            let changes = item["changes"] as? [JSONObject] ?? []
            name = "파일 수정"
            input = changes.map { change in
                let kind = (change["kind"] as? JSONObject)?["type"] as? String ?? "update"
                return "\(kind) \(change["path"] as? String ?? "")"
            }.joined(separator: "\n")
            let diffs = changes.compactMap { $0["diff"] as? String }.filter { !$0.isEmpty }
            output = diffs.isEmpty ? nil : diffs.joined(separator: "\n")
        case "mcpToolCall":
            name = "\(item["server"] as? String ?? "mcp").\(item["tool"] as? String ?? "")"
            input = json(item["arguments"])
            if let message = (item["error"] as? JSONObject)?["message"] as? String {
                output = message
            } else if let result = item["result"] as? JSONObject {
                output = texts(result["content"])
            }
        case "dynamicToolCall":
            name = item["tool"] as? String ?? "도구"
            input = json(item["arguments"])
            output = item["contentItems"].map(texts)
            if item["success"] as? Bool == false { failed = true }
        case "webSearch":
            name = "웹 검색"
            input = item["query"] as? String ?? ""
        case "imageView":
            name = "이미지 보기"
            input = item["path"] as? String ?? ""
        default:
            return nil
        }
        return ToolUpdate(id: id, name: name, input: input, output: output, finished: finished, failed: finished && failed)
    }

    static func transcript(_ item: JSONObject) -> TranscriptItem? {
        switch item["type"] as? String {
        case "userMessage": return TranscriptItem(kind: .user, text: userText(item))
        case "agentMessage": return TranscriptItem(kind: .assistant, text: item["text"] as? String ?? "")
        default:
            guard let update = tool(item, completed: true) else { return nil }
            return TranscriptItem(kind: .tool(ToolActivity(id: update.id, name: update.name, input: update.input,
                                                            output: update.output ?? "", done: true, failed: update.failed)))
        }
    }

    static func failure(_ error: JSONObject?) -> AgentFailure {
        let info = error?["codexErrorInfo"]
        if isUnauthorized(info) { return AgentFailure(message: loginMessage, isNetwork: false) }
        var message = error?["message"] as? String ?? "Codex 응답이 실패했습니다."
        if let details = error?["additionalDetails"] as? String, !details.isEmpty { message += "\n" + details }
        var isNetwork = false
        if let info = info as? JSONObject {
            for key in ["httpConnectionFailed", "responseStreamConnectionFailed"] {
                if let detail = info[key] as? JSONObject, detail["httpStatusCode"] as? NSNumber == nil { isNetwork = true }
            }
        }
        return AgentFailure(message: message, isNetwork: isNetwork)
    }

    static func isUnauthorized(_ info: Any?) -> Bool {
        if let code = info as? String { return code == "unauthorized" }
        guard let info = info as? JSONObject else { return false }
        return info.values.contains { ($0 as? JSONObject)?["httpStatusCode"] as? NSNumber == 401 }
    }

    static func model(_ entry: JSONObject, provider: String) -> AgentModel? {
        guard let slug = entry["model"] as? String ?? entry["id"] as? String else { return nil }
        let modalities = entry["inputModalities"] as? [String] ?? ["text", "image"]
        let levels = (entry["supportedReasoningEfforts"] as? [JSONObject] ?? []).compactMap { $0["reasoningEffort"] as? String }
        return AgentModel(modelID: slug, provider: provider, name: entry["displayName"] as? String ?? slug,
                          supportsImages: modalities.contains("image"), localEndpoint: nil, levels: levels)
    }

    private static func texts(_ value: Any?) -> String {
        (value as? [JSONObject] ?? []).compactMap { $0["text"] as? String }.joined(separator: "\n")
    }

    private static func json(_ value: Any?) -> String {
        guard let value, !(value is NSNull) else { return "" }
        if let text = value as? String { return text }
        guard JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) else { return "\(value)" }
        return String(decoding: data, as: UTF8.self)
    }
}
