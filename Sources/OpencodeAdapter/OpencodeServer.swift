import AgentKit
import Foundation

struct OpencodeHTTPError: LocalizedError {
    let status: Int
    let message: String
    var errorDescription: String? { "opencode 요청 실패 (\(status)): \(message)" }
}

// opencode serve 자식 프로세스와 HTTP, SSE 연결
@MainActor
final class OpencodeServer {
    var onEvent: ((JSON) -> Void)?
    var onDiagnostic: ((String) -> Void)?
    var onExit: ((Int32) -> Void)?

    // 앱이 강제 종료되어도 stdin EOF로 서버 종료, fd 3은 감시용 stdin 사본
    static let script = """
    exec 3<&0
    "$0" serve --hostname 127.0.0.1 --port 0 3<&- </dev/null &
    server=$!
    (while read -r _; do :; done; kill "$server" 2>/dev/null) <&3 >/dev/null 2>&1 &
    watcher=$!
    exec 3<&-
    trap 'kill "$server" 2>/dev/null' TERM INT HUP
    wait "$server"; status=$?
    while kill -0 "$server" 2>/dev/null; do wait "$server"; status=$?; done
    kill "$watcher" 2>/dev/null
    exit "$status"
    """

    let directory: URL
    private let process: LineProcess
    private let authorization: String
    private let http: URLSession
    private var base: URL?
    private var failure: Error?
    private var waiters: [CheckedContinuation<URL, Error>] = []
    private var stream: Task<Void, Never>?
    private var isClosed = false

    init(executable: URL, directory: URL, environment: [String: String], startTimeout: Duration = .seconds(30)) throws {
        self.directory = directory
        var bytes = [UInt8](repeating: 0, count: 24)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw EngineError("opencode 서버 암호를 만들 수 없습니다.")
        }
        let password = Data(bytes).base64EncodedString()
        authorization = "Basic " + Data("opencode:\(password)".utf8).base64EncodedString()
        var environment = environment
        environment["OPENCODE_SERVER_USERNAME"] = "opencode"
        environment["OPENCODE_SERVER_PASSWORD"] = password
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = .infinity
        http = URLSession(configuration: configuration)
        process = try LineProcess(executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", Self.script, executable.path],
                                  directory: directory, environment: environment)
        process.onDiagnostic = { [weak self] line in self?.receive(line) }
        process.onExit = { [weak self] status in
            guard let self else { return }
            self.fail(EngineError("opencode 서버가 종료되었습니다 (\(status))."))
            self.onExit?(status)
        }
        Task { [weak self] in
            try? await Task.sleep(for: startTimeout)
            self?.fail(EngineError("opencode 서버가 응답하지 않습니다."))
        }
    }

    func url() async throws -> URL {
        if let base { return base }
        if let failure { throw failure }
        return try await withCheckedThrowingContinuation { waiters.append($0) }
    }

    // 첫 이벤트 server.connected 수신 후 반환, 이후 이벤트 누락 없음
    func subscribe() async throws {
        let (bytes, response) = try await http.bytes(for: try await makeRequest("GET", "/event", timeout: 120))
        try check(response, body: nil)
        var lines = bytes.lines.makeAsyncIterator()
        while let line = try await lines.next() {
            if let event = Self.event(line) {
                onEvent?(event)
                break
            }
        }
        stream = Task { [weak self, lines] in
            var lines = lines
            do {
                while let line = try await lines.next() {
                    guard let self, !self.isClosed else { return }
                    if let event = Self.event(line) { self.onEvent?(event) }
                }
            } catch {}
            guard let self, !self.isClosed else { return }
            self.onDiagnostic?("opencode 이벤트 연결이 끊어졌습니다.")
        }
    }

    static func event(_ line: String) -> JSON? {
        guard line.hasPrefix("data:") else { return nil }
        return (try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8))) as? JSON
    }

    @discardableResult
    func request(_ method: String, _ path: String, body: Any? = nil, timeout: TimeInterval = 25) async throws -> Any? {
        var request = try await makeRequest(method, path, timeout: timeout)
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await http.data(for: request)
        try check(response, body: data)
        return data.isEmpty ? nil : try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        stream?.cancel()
        http.invalidateAndCancel()
        process.close()
        fail(EngineError("opencode 연결이 종료되었습니다."))
    }

    private func makeRequest(_ method: String, _ path: String, timeout: TimeInterval) async throws -> URLRequest {
        guard !isClosed else { throw EngineError("opencode 연결이 종료되었습니다.") }
        var components = URLComponents(url: try await url().appending(path: path), resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "directory", value: directory.path)]
        guard let address = components?.url else { throw EngineError("opencode 요청 주소가 올바르지 않습니다.") }
        var request = URLRequest(url: address, timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        return request
    }

    private func check(_ response: URLResponse, body: Data?) throws {
        guard let status = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) else { return }
        let object = body.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? JSON
        let message = (object?["data"] as? JSON)?["message"] as? String ?? object?["message"] as? String
            ?? body.map { String(decoding: $0.prefix(500), as: UTF8.self) } ?? ""
        throw OpencodeHTTPError(status: status, message: message)
    }

    private func receive(_ line: String) {
        if base == nil, let range = line.range(of: #"listening on (http://127\.0\.0\.1:\d+)"#, options: .regularExpression),
           let url = URL(string: String(line[range].dropFirst("listening on ".count))) {
            base = url
            let pending = waiters
            waiters = []
            pending.forEach { $0.resume(returning: url) }
            return
        }
        onDiagnostic?(line)
    }

    private func fail(_ error: Error) {
        guard base == nil || isClosed else { return }
        failure = error
        let pending = waiters
        waiters = []
        pending.forEach { $0.resume(throwing: error) }
    }
}
