import AgentKit
import Foundation
import JSONLAgent

struct CodexError: LocalizedError {
    let code: Int
    let message: String
    var errorDescription: String? { message }
}

// codex app-server JSON-RPC, "jsonrpc" 필드 없음
@MainActor
final class CodexClient {
    var onNotification: ((String, JSONObject) -> Void)?
    // 요청 id는 숫자나 문자열, 응답에 그대로 돌려줌
    var onRequest: ((Any, String, JSONObject) -> Void)?
    var onDiagnostic: ((String) -> Void)?
    var onExit: ((Int32) -> Void)?

    private let process: LineProcess
    private var nextID = 0
    private var pending: [Int: CheckedContinuation<JSONObject, Error>] = [:]

    init(executable: URL, directory: URL, environment: [String: String]) throws {
        process = try LineProcess(executable: executable, arguments: ["app-server"], directory: directory, environment: environment)
        process.onRecord = { [weak self] in self?.receive($0) }
        process.onDiagnostic = { [weak self] line in
            self?.onDiagnostic?(line.replacingOccurrences(of: "\u{1B}\\[[0-9;]*m", with: "", options: .regularExpression))
        }
        process.onExit = { [weak self] status in
            self?.failPending()
            self?.onExit?(status)
        }
    }

    func request(_ method: String, _ params: JSONObject = [:], timeout: Duration = .seconds(25)) async throws -> JSONObject {
        nextID += 1
        let id = nextID
        let record: JSONObject = ["id": id, "method": method, "params": params]
        return try await withCheckedThrowingContinuation { continuation in
            pending[id] = continuation
            do {
                try process.write(record)
            } catch {
                pending.removeValue(forKey: id)?.resume(throwing: error)
                return
            }
            Task { [weak self] in
                try? await Task.sleep(for: timeout)
                self?.pending.removeValue(forKey: id)?.resume(throwing: EngineError("Codex 응답 시간 초과 (\(method))"))
            }
        }
    }

    func notify(_ method: String) throws {
        try process.write(["method": method])
    }

    func respond(_ id: Any, result: JSONObject) throws {
        try process.write(["id": id, "result": result])
    }

    func reject(_ id: Any, code: Int, message: String) throws {
        try process.write(["id": id, "error": ["code": code, "message": message]])
    }

    func close() {
        process.close()
        failPending()
    }

    private func failPending() {
        let replies = pending
        pending.removeAll()
        for reply in replies.values { reply.resume(throwing: EngineError("Codex 연결이 종료되었습니다.")) }
    }

    private func receive(_ record: JSONObject) {
        if let method = record["method"] as? String {
            let params = record["params"] as? JSONObject ?? [:]
            if let id = record["id"] { onRequest?(id, method, params) } else { onNotification?(method, params) }
            return
        }
        guard let id = (record["id"] as? NSNumber)?.intValue, let reply = pending.removeValue(forKey: id) else { return }
        if let error = record["error"] as? JSONObject {
            reply.resume(throwing: CodexError(code: (error["code"] as? NSNumber)?.intValue ?? 0,
                                              message: error["message"] as? String ?? "Codex 요청에 실패했습니다."))
        } else {
            reply.resume(returning: record["result"] as? JSONObject ?? [:])
        }
    }
}
