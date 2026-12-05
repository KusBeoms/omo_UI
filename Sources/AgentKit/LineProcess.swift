import Foundation

// 줄 단위 JSON 자식 프로세스, 프로토콜 해석은 사용하는 쪽
@MainActor
public final class LineProcess {
    public var onRecord: (([String: Any]) -> Void)?
    // JSON 객체가 아닌 stdout 줄과 stderr
    public var onDiagnostic: ((String) -> Void)?
    // close() 호출 시에는 부르지 않음
    public var onExit: ((Int32) -> Void)?

    private let process = Process()
    private let input = Pipe()
    private var isClosed = false

    public var isRunning: Bool { !isClosed && process.isRunning }

    public init(executable: URL, arguments: [String], directory: URL, environment: [String: String]) throws {
        let output = Pipe()
        let errors = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.environment = environment
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        read(output.fileHandleForReading, primary: true)
        read(errors.fileHandleForReading, primary: false)
    }

    public func write(_ record: [String: Any]) throws {
        guard isRunning else { throw EngineError("엔진 연결이 종료되었습니다.") }
        var data = try JSONSerialization.data(withJSONObject: record)
        data.append(10)
        try input.fileHandleForWriting.write(contentsOf: data)
    }

    public func close() {
        guard !isClosed else { return }
        isClosed = true
        try? input.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
    }

    private func read(_ handle: FileHandle, primary: Bool) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var buffer = Data()
            while true {
                let chunk = handle.availableData
                guard !chunk.isEmpty else { break }
                buffer.append(chunk)
                var next = buffer.startIndex
                while let end = buffer[next...].firstIndex(of: 10) {
                    let line = Data(buffer[next..<end])
                    DispatchQueue.main.async { [weak self] in self?.receive(line, primary: primary) }
                    next = buffer.index(after: end)
                }
                buffer.removeSubrange(..<next)
            }
            let tail = buffer
            DispatchQueue.main.async { [weak self] in
                if !tail.isEmpty { self?.receive(tail, primary: primary) }
                if primary { self?.ended() }
            }
        }
    }

    private func receive(_ line: Data, primary: Bool) {
        guard !isClosed else { return }
        if primary, let record = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] {
            onRecord?(record)
        } else if let text = String(data: line, encoding: .utf8), !text.isEmpty {
            onDiagnostic?(text)
        }
    }

    private func ended() {
        guard !isClosed else { return }
        process.waitUntilExit()
        let status = process.terminationStatus
        close()
        onExit?(status)
    }
}
