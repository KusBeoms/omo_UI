import AgentKit
import Foundation

public enum ExecutableLocator {
    public static func resolve(_ name: String, override: String, extraDirectories: [String] = []) throws -> URL {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let path = override.trimmingCharacters(in: .whitespacesAndNewlines)
        let directories = [home + "/.local/bin", home + "/.bun/bin", "/opt/homebrew/bin", "/usr/local/bin"]
            + (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
            + extraDirectories
        let candidates = path.isEmpty ? directories.map { $0 + "/" + name } : [(path as NSString).expandingTildeInPath]
        guard let found = candidates.first(where: { $0.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw EngineError("\(name) 실행 파일을 찾을 수 없습니다. 설정에서 경로를 확인하세요.")
        }
        return URL(fileURLWithPath: found)
    }
}
