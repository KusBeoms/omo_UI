import AgentKit
import Foundation

typealias JSONObject = [String: Any]

enum EngineLocation {
    static func resolve(_ override: String) throws -> URL {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let path = override.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidates = path.isEmpty
            ? [home + "/.local/bin/omo", home + "/.bun/bin/omo", "/opt/homebrew/bin/omo", "/usr/local/bin/omo"]
                + (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map { $0 + "/omo" }
            : [(path as NSString).expandingTildeInPath]
        guard let found = candidates.first(where: { $0.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw EngineError("omo 실행 파일을 찾을 수 없습니다. 설정에서 경로를 확인하세요.")
        }
        return URL(fileURLWithPath: found)
    }
}

@MainActor
final class RPC {
    var onEvent: ((JSONObject) -> Void)?
    var onDiagnostic: ((String) -> Void)?
    var onExit: ((Int32) -> Void)?

    private let process = Process()
    private let input = Pipe()
    private var pending: [String: CheckedContinuation<JSONObject, Error>] = [:]
    private var isClosed = false

    init(executable: URL, directory: URL, session: URL?, permission: String) throws {
        let output = Pipe()
        let errors = Pipe()
        process.executableURL = executable
        process.currentDirectoryURL = directory
        process.arguments = ["--mode", "rpc", "--permission-preset", permission]
            + (session.map { ["--session", $0.path] } ?? ["--no-session"])
        process.environment = LocalProcess.environment
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        read(output.fileHandleForReading, json: true)
        read(errors.fileHandleForReading, json: false)
    }

    func request(_ type: String, _ arguments: JSONObject = [:], timeout: Duration = .seconds(25)) async throws -> JSONObject {
        guard !isClosed, process.isRunning else { throw EngineError("OmO 연결이 종료되었습니다.") }
        let id = UUID().uuidString
        var command = arguments
        command["id"] = id
        command["type"] = type
        var data = try JSONSerialization.data(withJSONObject: command)
        data.append(10)
        return try await withCheckedThrowingContinuation { continuation in
            pending[id] = continuation
            do {
                try input.fileHandleForWriting.write(contentsOf: data)
            } catch {
                pending.removeValue(forKey: id)?.resume(throwing: error)
                return
            }
            Task { [weak self] in
                try? await Task.sleep(for: timeout)
                self?.pending.removeValue(forKey: id)?.resume(throwing: EngineError("OmO 응답 시간 초과 (\(type))"))
            }
        }
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        try? input.fileHandleForWriting.close()
        let replies = pending
        pending.removeAll()
        for reply in replies.values { reply.resume(throwing: CancellationError()) }
        if process.isRunning { process.terminate() }
    }

    private func read(_ handle: FileHandle, json: Bool) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var buffer = Data()
            while true {
                let chunk = handle.availableData
                guard !chunk.isEmpty else { break }
                buffer.append(chunk)
                var next = buffer.startIndex
                while let end = buffer[next...].firstIndex(of: 10) {
                    let line = Data(buffer[next..<end])
                    DispatchQueue.main.async { [weak self] in self?.receive(line, json: json) }
                    next = buffer.index(after: end)
                }
                buffer.removeSubrange(..<next)
            }
            if !buffer.isEmpty {
                let tail = buffer
                DispatchQueue.main.async { [weak self] in self?.receive(tail, json: json) }
            }
            if json {
                DispatchQueue.main.async { [weak self] in self?.ended() }
            }
        }
    }

    private func receive(_ line: Data, json: Bool) {
        guard !isClosed else { return }
        guard json, let event = (try? JSONSerialization.jsonObject(with: line)) as? JSONObject else {
            if let text = String(data: line, encoding: .utf8), !text.isEmpty { onDiagnostic?(text) }
            return
        }
        if event["type"] as? String == "response" {
            guard let id = event["id"] as? String, let reply = pending.removeValue(forKey: id) else { return }
            if event["success"] as? Bool == true {
                reply.resume(returning: event["data"] as? JSONObject ?? [:])
            } else {
                reply.resume(throwing: EngineError(event["error"] as? String ?? "OmO 요청에 실패했습니다."))
            }
        } else {
            onEvent?(event)
        }
    }

    private func ended() {
        guard !isClosed else { return }
        let status = process.isRunning ? -1 : process.terminationStatus
        close()
        onExit?(status)
    }
}
