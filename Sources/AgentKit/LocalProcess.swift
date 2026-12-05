import Foundation

public struct EngineError: LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public enum LocalProcess {
    public static var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let extra = ["\(home)/.local/bin", "\(home)/.bun/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        env["PATH"] = ([env["PATH"]].compactMap { $0 } + extra).joined(separator: ":")
        return env
    }
}

public func runLocal(_ executable: URL, _ arguments: [String], directory: URL,
                     environment: [String: String] = LocalProcess.environment) async throws -> String {
    try await withCheckedThrowingContinuation { continuation in
        DispatchQueue.global(qos: .utility).async {
            let process = Process()
            let output = Pipe()
            process.executableURL = executable
            process.arguments = arguments
            process.currentDirectoryURL = directory
            process.environment = environment
            process.standardOutput = output
            process.standardError = output
            do {
                try process.run()
                let result = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                let text = String(decoding: result, as: UTF8.self).trimmingCharacters(in: .newlines)
                if process.terminationStatus == 0 { continuation.resume(returning: text) }
                else { continuation.resume(throwing: EngineError(text.isEmpty ? "명령이 종료되었습니다 (\(process.terminationStatus))." : text)) }
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }
}
