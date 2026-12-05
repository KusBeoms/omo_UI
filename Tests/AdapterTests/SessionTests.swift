import AgentKit
import Foundation
import Testing
@testable import OmoAdapter
@testable import PiAdapter

private struct FakeEngine {
    let root: URL
    let executable: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        executable = root.appending(path: "engine")
        try """
        #!/usr/bin/env python3
        import json, os, sys
        log = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'log'), 'a')
        def record(o): log.write(json.dumps(o) + '\\n'); log.flush()
        record({'args': sys.argv[1:]})
        for line in sys.stdin:
            c = json.loads(line); record(c); t = c['type']
            if t == 'extension_ui_response' and 'uiRequestId' not in c: continue
            if t == 'set_model' and c['modelId'] == 'bad':
                print(json.dumps({'type': 'response', 'id': c['id'], 'success': False, 'error': 'nope'}), flush=True); continue
            data = {}
            if t == 'get_state': data = {'model': {'id': 'm', 'provider': 'p'}, 'thinkingLevel': 'low'}
            if t == 'get_available_thinking_levels': data = {'levels': ['off', 'max']}
            if t == 'abort': data = {'idle': True}
            print(json.dumps({'type': 'response', 'id': c['id'], 'success': True, 'data': data}), flush=True)
        """.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
    }

    func options(session: SessionRequest? = nil, permission: String = "ask") -> SessionOptions {
        SessionOptions(executable: executable, directory: root, session: session, permission: permission)
    }

    func records() throws -> [[String: Any]] {
        try String(contentsOf: root.appending(path: "log"), encoding: .utf8)
            .split(separator: "\n")
            .compactMap { try JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    }

    // 응답 없는 기록까지 읽히도록 왕복 한 번
    @MainActor func flushed(_ session: any AgentSession) async throws -> [[String: Any]] {
        try await session.setEffort("low")
        return try records()
    }
}

private func dialog(_ kind: EngineDialog.Kind) -> EngineDialog {
    EngineDialog(id: "d", kind: kind, title: "", message: "", options: [], prefill: "", placeholder: "", secret: false)
}

@MainActor struct SessionTests {
    @Test func omoLaunchArguments() async throws {
        let fake = try FakeEngine()
        let request = SessionRequest(directory: fake.root, key: UUID(), reference: nil)
        let session = try OmoEngine().connect(fake.options(session: request))
        defer { session.close() }
        let args = try await fake.flushed(session).first?["args"] as? [String]
        #expect(args == ["--mode", "rpc", "--permission-preset", "ask", "--session", request.file.path])
    }

    @Test func piHasNoPermissionFlag() async throws {
        let fake = try FakeEngine()
        let session = try PiEngine().connect(fake.options())
        defer { session.close() }
        let args = try await fake.flushed(session).first?["args"] as? [String]
        #expect(args == ["--mode", "rpc", "--no-session"])
        await #expect(throws: EngineError.self) { _ = try await session.setPermission("auto") }
    }

    @Test func piReadsThinkingLevelsSeparately() async throws {
        let session = try PiEngine().connect(try FakeEngine().options())
        defer { session.close() }
        let state = try await session.state()
        #expect(state.model?.levels == ["off", "max"])
        #expect(state.effort == "low")
        #expect(state.permission == nil)
    }

    @Test func omoDialogAnswerWaitsForResponse() async throws {
        let fake = try FakeEngine()
        let session = try OmoEngine().connect(fake.options())
        defer { session.close() }
        try await session.answer(dialog(.question), with: .value("v"))
        let sent = try #require(try fake.records().last)
        #expect(sent["uiRequestId"] as? String == "d")
        #expect(sent["comment"] as? String == "v")
        #expect(sent["value"] == nil)
    }

    @Test func piDialogAnswerUsesRequestID() async throws {
        let fake = try FakeEngine()
        let session = try PiEngine().connect(fake.options())
        defer { session.close() }
        try await session.answer(dialog(.confirm), with: .confirm(false))
        let records = try await fake.flushed(session)
        let sent = try #require(records.first { $0["type"] as? String == "extension_ui_response" })
        #expect(sent["id"] as? String == "d")
        #expect(sent["confirmed"] as? Bool == false)
    }

    @Test func piAbortClearsQueueFirst() async throws {
        let fake = try FakeEngine()
        let session = try PiEngine().connect(fake.options())
        defer { session.close() }
        #expect(try await session.abort())
        #expect(try fake.records().compactMap { $0["type"] as? String } == ["clear_queue", "abort"])
    }

    @Test func engineErrorIsThrown() async throws {
        let session = try OmoEngine().connect(try FakeEngine().options())
        defer { session.close() }
        let model = AgentModel(modelID: "bad", provider: "p", name: "bad", supportsImages: false, localEndpoint: nil, levels: [])
        await #expect(throws: EngineError.self) { try await session.setModel(model) }
    }

    @Test func closedSessionRejectsRequests() async throws {
        let session = try OmoEngine().connect(try FakeEngine().options())
        session.close()
        await #expect(throws: EngineError.self) { try await session.setEffort("low") }
    }

    @Test func missingExecutable() {
        #expect(throws: EngineError.self) { try OmoEngine().resolveExecutable("/nonexistent/omo") }
        #expect(throws: EngineError.self) { try PiEngine().resolveExecutable("relative/pi") }
    }
}
