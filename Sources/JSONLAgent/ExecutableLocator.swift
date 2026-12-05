import AgentKit
import Foundation

public enum ExecutableLocator {
    // Finder에서 실행한 앱의 PATH에는 nvm 경로 없음
    public static var nvmDirectories: [String] {
        let root = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".nvm/versions/node").path
        let versions = (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []
        return versions.sorted { $0.localizedStandardCompare($1) == .orderedDescending }.map { "\(root)/\($0)/bin" }
    }

    // env node 스크립트가 같은 폴더의 node를 쓰도록 PATH 앞에 추가
    public static func environment(for executable: URL) -> [String: String] {
        var environment = LocalProcess.environment
        environment["PATH"] = executable.deletingLastPathComponent().path + ":" + (environment["PATH"] ?? "")
        return environment
    }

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
