import AgentKit
import Foundation
import JSONLAgent

// claude가 저장하는 대화 기록 파일: <설정 폴더>/projects/<작업 폴더 이름>/<세션 id>.jsonl
enum ClaudeTranscript {
    static var configDirectory: URL {
        if let path = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"], !path.isEmpty {
            return URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appending(path: ".claude")
    }

    // 작업 폴더 이름 변환 규칙을 따라 하지 않고 전체 검색
    static func file(for session: UUID, in root: URL = configDirectory) -> URL? {
        projectFolders(root).map { $0.appending(path: "\(session.uuidString.lowercased()).jsonl") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    static func delete(_ session: UUID, in root: URL = configDirectory) {
        let id = session.uuidString.lowercased()
        var targets = projectFolders(root).flatMap { [$0.appending(path: "\(id).jsonl"), $0.appending(path: id)] }
        targets += ["file-history", "session-env"].map { root.appending(path: $0).appending(path: id) }
        for target in targets where FileManager.default.fileExists(atPath: target.path) {
            try? FileManager.default.removeItem(at: target)
        }
    }

    static func history(_ data: Data) -> [TranscriptItem] {
        var items: [TranscriptItem] = []
        for line in data.split(separator: 10) {
            guard let entry = (try? JSONSerialization.jsonObject(with: line)) as? JSONObject,
                  entry["isSidechain"] as? Bool != true, entry["isMeta"] as? Bool != true,
                  entry["isCompactSummary"] as? Bool != true,
                  let message = entry["message"] as? JSONObject else { continue }
            switch entry["type"] as? String {
            case "assistant":
                let text = text(message["content"])
                if !text.isEmpty { items.append(TranscriptItem(kind: .assistant, text: text)) }
                for call in toolCalls(message) {
                    items.append(TranscriptItem(kind: .tool(ToolActivity(id: call.id, name: call.name, input: call.input, done: true))))
                }
            case "user":
                let results = toolResults(message)
                for result in results {
                    guard let index = items.lastIndex(where: { if case .tool(let tool) = $0.kind { tool.id == result.id } else { false } }),
                          case .tool(var activity) = items[index].kind else { continue }
                    activity.output = result.output
                    activity.failed = result.failed
                    items[index].kind = .tool(activity)
                }
                let body = text(message["content"])
                if results.isEmpty, !body.isEmpty {
                    items.append(TranscriptItem(kind: body.hasPrefix("[Request interrupted") ? .notice : .user, text: body))
                }
            default:
                break
            }
        }
        return items
    }

    static func toolCalls(_ message: JSONObject) -> [(id: String, name: String, input: String)] {
        (message["content"] as? [JSONObject] ?? []).compactMap { block in
            guard block["type"] as? String == "tool_use", let id = block["id"] as? String else { return nil }
            return (id, block["name"] as? String ?? "도구", toolInput(block["input"]))
        }
    }

    static func toolResults(_ message: JSONObject) -> [(id: String, output: String, failed: Bool)] {
        (message["content"] as? [JSONObject] ?? []).compactMap { block in
            guard block["type"] as? String == "tool_result", let id = block["tool_use_id"] as? String else { return nil }
            return (id, text(block["content"]), block["is_error"] as? Bool ?? false)
        }
    }

    static func text(_ value: Any?) -> String {
        if let text = value as? String { return text }
        return (value as? [JSONObject] ?? []).compactMap {
            $0["type"] as? String == "text" ? $0["text"] as? String : nil
        }.joined(separator: "\n\n")
    }

    static func toolInput(_ value: Any?) -> String {
        guard let value = value as? JSONObject else { return "" }
        if let command = value["command"] as? String { return command }
        if let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) {
            return String(decoding: data, as: UTF8.self)
        }
        return ""
    }

    private static func projectFolders(_ root: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: root.appending(path: "projects"), includingPropertiesForKeys: nil)) ?? []
    }
}
