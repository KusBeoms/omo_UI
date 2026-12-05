import AgentKit
import Foundation
import Testing
@testable import ClaudeAdapter

private struct FakeClaude {
    let root: URL
    let config: URL
    let executable: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        config = root.appending(path: "config")
        try FileManager.default.createDirectory(at: config.appending(path: "projects/p"), withIntermediateDirectories: true)
        executable = root.appending(path: "claude")
        try """
        #!/usr/bin/env python3
        import json, os, sys
        log = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'log'), 'a')
        def record(o): log.write(json.dumps(o) + '\\n'); log.flush()
        def emit(o): print(json.dumps(o), flush=True)
        def ok(rid, body=None):
            r = {'subtype': 'success', 'request_id': rid}
            if body is not None: r['response'] = body
            emit({'type': 'control_response', 'response': r})
        record({'args': sys.argv[1:], 'env': sorted(os.environ)})
        models = [{'value': 'default', 'resolvedModel': 'big', 'displayName': 'Default'},
                  {'value': 'opus', 'resolvedModel': 'big', 'displayName': 'Opus', 'supportedEffortLevels': ['low', 'max']},
                  {'value': 'old', 'resolvedModel': 'old', 'displayName': 'Old'}]
        model, effort, mode = 'big', 'low', 'default'
        for line in sys.stdin:
            c = json.loads(line); record(c); t = c['type']
            if t == 'control_request':
                rid, r = c['request_id'], c['request']; s = r['subtype']
                if s == 'initialize': ok(rid, {'models': models})
                elif s == 'get_settings': ok(rid, {'applied': {'model': model, 'effort': effort}})
                elif s == 'set_model': model = r['model']; ok(rid, {'model': model})
                elif s == 'apply_flag_settings': effort = r['settings']['effortLevel']; ok(rid)
                elif s == 'set_permission_mode':
                    if r['mode'] == 'bad': emit({'type': 'control_response', 'response': {'subtype': 'error', 'request_id': rid, 'error': 'nope'}})
                    else: mode = r['mode']; ok(rid, {'mode': mode})
                elif s == 'get_context_usage': ok(rid, {'totalTokens': 50, 'maxTokens': 200})
                elif s == 'interrupt':
                    ok(rid, {}); emit({'type': 'result', 'subtype': 'error_during_execution', 'is_error': True})
            elif t == 'user':
                text = c['message']['content']
                if text == 'wait': continue
                if text == 'fail':
                    emit({'type': 'result', 'subtype': 'success', 'is_error': True, 'result': 'Connection error.'}); continue
                emit({'type': 'system', 'subtype': 'init', 'model': model, 'permissionMode': mode})
                emit({'type': 'stream_event', 'event': {'type': 'message_start'}, 'parent_tool_use_id': None})
                emit({'type': 'stream_event', 'event': {'type': 'content_block_delta', 'delta': {'type': 'text_delta', 'text': 'he'}}, 'parent_tool_use_id': None})
                emit({'type': 'stream_event', 'event': {'type': 'content_block_delta', 'delta': {'type': 'text_delta', 'text': 'x'}}, 'parent_tool_use_id': 'sub'})
                emit({'type': 'assistant', 'message': {'content': [{'type': 'text', 'text': 'hello'}]}, 'parent_tool_use_id': None})
                emit({'type': 'assistant', 'message': {'content': [{'type': 'tool_use', 'id': 't1', 'name': 'Bash', 'input': {'command': 'ls'}}]}, 'parent_tool_use_id': None})
                emit({'type': 'control_request', 'request_id': 'perm', 'request': {'subtype': 'can_use_tool', 'tool_name': 'Bash', 'input': {'command': 'ls'}, 'description': 'List', 'tool_use_id': 't1'}})
            elif t == 'control_response' and c['response']['request_id'] == 'perm':
                emit({'type': 'user', 'message': {'content': [{'type': 'tool_result', 'tool_use_id': 't1', 'content': 'a.txt', 'is_error': False}]}, 'parent_tool_use_id': None})
                emit({'type': 'result', 'subtype': 'success', 'is_error': False, 'result': 'hello'})
        """.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
    }

    @MainActor func connect(session: SessionRequest? = nil, permission: String = "default") throws -> ClaudeSession {
        try ClaudeSession(SessionOptions(executable: executable, directory: root, session: session, permission: permission),
                          permission: permission, configDirectory: config)
    }

    func records() throws -> [[String: Any]] {
        try String(contentsOf: root.appending(path: "log"), encoding: .utf8)
            .split(separator: "\n")
            .compactMap { try JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    }
}

@MainActor private final class Recorder {
    var events: [AgentEvent] = []

    init(_ session: ClaudeSession) {
        session.onEvent = { [weak self] in self?.events.append($0) }
    }

    func waitFor(_ predicate: (AgentEvent) -> Bool) async throws -> AgentEvent {
        for _ in 0..<500 {
            if let event = events.first(where: predicate) { return event }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw EngineError("이벤트 없음")
    }
}

private func isIdle(_ event: AgentEvent) -> Bool { if case .idle = event { true } else { false } }

@MainActor struct ClaudeTests {
    @Test func ephemeralLaunchArguments() async throws {
        let fake = try FakeClaude()
        let session = try ClaudeEngine().connect(SessionOptions(executable: fake.executable, directory: fake.root,
                                                                session: nil, permission: "ask"))
        defer { session.close() }
        _ = try await session.models()
        let args = try #require(try fake.records().first?["args"] as? [String])
        #expect(args.contains("--no-session-persistence"))
        #expect(!args.contains("--dangerously-skip-permissions"))
        let mode = try #require(args.firstIndex(of: "--permission-mode"))
        #expect(args[mode + 1] == "default")
        #expect(Array(args.prefix(5)) == ["-p", "--input-format", "stream-json", "--output-format", "stream-json"])
    }

    @Test func nestedSessionVariablesAreRemoved() async throws {
        setenv("CLAUDECODE", "1", 1)
        setenv("CLAUDE_CODE_SESSION_ID", "x", 1)
        let fake = try FakeClaude()
        let session = try fake.connect()
        defer { session.close() }
        _ = try await session.models()
        let env = try #require(try fake.records().first?["env"] as? [String])
        #expect(!env.contains("CLAUDECODE"))
        #expect(!env.contains("CLAUDE_CODE_SESSION_ID"))
        #expect(env.contains("PATH"))
    }

    @Test func savedSessionResumes() async throws {
        let fake = try FakeClaude()
        let key = UUID()
        let request = SessionRequest(directory: fake.root, key: key, reference: nil)
        let first = try fake.connect(session: request)
        _ = try await first.models()
        first.close()
        let id = key.uuidString.lowercased()
        try Data().write(to: fake.config.appending(path: "projects/p/\(id).jsonl"))
        let second = try fake.connect(session: request)
        defer { second.close() }
        _ = try await second.models()
        let launches = try fake.records().compactMap { $0["args"] as? [String] }
        #expect(launches.count == 2)
        #expect(launches[0].suffix(2) == ["--session-id", id])
        #expect(launches[1].suffix(2) == ["--resume", id])
    }

    @Test func modelsAndState() async throws {
        let session = try FakeClaude().connect()
        defer { session.close() }
        let models = try await session.models()
        #expect(models.map(\.modelID) == ["opus", "old"])
        #expect(models[0].levels == ["low", "max"])
        #expect(models.allSatisfy { $0.supportsImages })
        var state = try await session.state()
        #expect(state.model?.modelID == "opus")
        #expect(state.effort == "low")
        #expect(state.permission == "default")
        #expect(!state.isStreaming)
        try await session.setModel(models[1])
        try await session.setEffort("max")
        state = try await session.state()
        #expect(state.model?.modelID == "old")
        #expect(state.effort == "max")
        #expect(await session.contextUsage() == ContextUsage(tokens: 50, window: 200, percent: 25))
    }

    @Test func permissionChange() async throws {
        let session = try FakeClaude().connect()
        defer { session.close() }
        #expect(try await session.setPermission("plan") == "plan")
        #expect(try await session.state().permission == "plan")
        await #expect(throws: EngineError.self) { _ = try await session.setPermission("bad") }
    }

    @Test func turnWithToolApproval() async throws {
        let fake = try FakeClaude()
        let session = try fake.connect()
        defer { session.close() }
        let recorder = Recorder(session)
        #expect(try await session.send(AgentPrompt(message: "hi", images: [])) == nil)
        let event = try await recorder.waitFor { if case .dialog = $0 { true } else { false } }
        guard case .dialog(let dialog) = event else { return }
        #expect(dialog.kind == .confirm)
        #expect(dialog.id == "perm")
        #expect(dialog.message.contains("ls"))
        #expect(try await session.state().isStreaming)
        try await session.answer(dialog, with: .confirm(true))
        _ = try await recorder.waitFor(isIdle)
        let reply = try #require(try fake.records().first { $0["type"] as? String == "control_response" })
        let decision = (reply["response"] as? [String: Any])?["response"] as? [String: Any]
        #expect(decision?["behavior"] as? String == "allow")
        #expect((decision?["updatedInput"] as? [String: Any])?["command"] as? String == "ls")

        var deltas: [String] = []
        var finished: ToolUpdate?
        var assistant: String?
        for event in recorder.events {
            switch event {
            case .textDelta(let text): deltas.append(text)
            case .assistantMessage(let text, let failure): assistant = text; #expect(failure == nil)
            case .tool(let update) where update.finished: finished = update
            default: break
            }
        }
        #expect(deltas == ["he"])
        #expect(assistant == "hello")
        #expect(finished?.id == "t1")
        #expect(finished?.output == "a.txt")
        if case .turnStarted = recorder.events.first {} else { Issue.record("turnStarted 없음") }
        #expect(recorder.events.contains { if case .userMessage("hi") = $0 { true } else { false } })
        #expect(recorder.events.contains { if case .modelChanged(let model, _) = $0 { model?.modelID == "opus" } else { false } })
        #expect(try await session.state().isStreaming == false)
        await #expect(throws: EngineError.self) { try await session.answer(dialog, with: .confirm(true)) }
    }

    @Test func deniedApproval() async throws {
        let fake = try FakeClaude()
        let session = try fake.connect()
        defer { session.close() }
        let recorder = Recorder(session)
        _ = try await session.send(AgentPrompt(message: "hi", images: []))
        guard case .dialog(let dialog) = try await recorder.waitFor({ if case .dialog = $0 { true } else { false } }) else { return }
        try await session.answer(dialog, with: .confirm(false))
        _ = try await recorder.waitFor(isIdle)
        let reply = try #require(try fake.records().first { $0["type"] as? String == "control_response" })
        let decision = (reply["response"] as? [String: Any])?["response"] as? [String: Any]
        #expect(decision?["behavior"] as? String == "deny")
        #expect(decision?["updatedInput"] == nil)
    }

    @Test func imagesBecomeContentBlocks() async throws {
        let fake = try FakeClaude()
        let session = try fake.connect()
        defer { session.close() }
        _ = try await session.send(AgentPrompt(message: "wait", images: [PromptImage(data: Data([1, 2]), mimeType: "image/png")]))
        _ = try await session.state()
        let sent = try #require(try fake.records().first { $0["type"] as? String == "user" })
        let content = try #require((sent["message"] as? [String: Any])?["content"] as? [[String: Any]])
        let source = content.first?["source"] as? [String: Any]
        #expect(source?["type"] as? String == "base64")
        #expect(source?["media_type"] as? String == "image/png")
        #expect(source?["data"] as? String == "AQI=")
        #expect(content.last?["text"] as? String == "wait")
    }

    @Test func abortWaitsForResult() async throws {
        let session = try FakeClaude().connect()
        defer { session.close() }
        let recorder = Recorder(session)
        #expect(try await session.abort())
        _ = try await session.send(AgentPrompt(message: "wait", images: []))
        _ = try await session.abort()
        _ = try await recorder.waitFor(isIdle)
        #expect(!recorder.events.contains { if case .assistantMessage(_, let failure) = $0 { failure != nil } else { false } })
    }

    @Test func failedTurnReportsFailure() async throws {
        let session = try FakeClaude().connect()
        defer { session.close() }
        let recorder = Recorder(session)
        _ = try await session.send(AgentPrompt(message: "fail", images: []))
        _ = try await recorder.waitFor(isIdle)
        let failure = recorder.events.compactMap { if case .assistantMessage(_, let failure) = $0 { failure } else { nil } }.first
        #expect(failure?.message == "Connection error.")
        #expect(failure?.isNetwork == true)
    }

    @Test func questionDialog() {
        let one: [String: Any] = ["tool_name": "AskUserQuestion", "input": ["questions": [
            ["question": "색?", "options": [["label": "빨강"], ["label": "파랑"]]]]]]
        let select = ClaudeSession.dialog(id: "q", request: one)
        #expect(select.kind == .select)
        #expect(select.options == ["빨강", "파랑"])
        let two: [String: Any] = ["tool_name": "AskUserQuestion", "input": ["questions": [
            ["question": "a?", "options": [["label": "x"]]], ["question": "b?"]]]]
        let question = ClaudeSession.dialog(id: "q", request: two)
        #expect(question.kind == .question)
        #expect(question.message == "a?\nx\n\nb?")
    }

    @Test func historyAndDelete() async throws {
        let fake = try FakeClaude()
        let key = UUID()
        let id = key.uuidString.lowercased()
        let lines: [[String: Any]] = [
            ["type": "user", "message": ["role": "user", "content": "hi"]],
            ["type": "user", "isMeta": true, "message": ["role": "user", "content": "hidden"]],
            ["type": "assistant", "isSidechain": true, "message": ["content": [["type": "text", "text": "side"]]]],
            ["type": "assistant", "message": ["content": [["type": "thinking", "thinking": ""]]]],
            ["type": "assistant", "message": ["content": [["type": "text", "text": "ok"]]]],
            ["type": "assistant", "message": ["content": [["type": "tool_use", "id": "t", "name": "Write", "input": ["file_path": "a"]]]]],
            ["type": "user", "message": ["content": [["type": "tool_result", "tool_use_id": "t", "content": [["type": "text", "text": "done"]], "is_error": true]]]],
            ["type": "attachment"]
        ]
        let data = try lines.map { String(decoding: try JSONSerialization.data(withJSONObject: $0), as: UTF8.self) }.joined(separator: "\n")
        try data.write(to: fake.config.appending(path: "projects/p/\(id).jsonl"), atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: fake.config.appending(path: "projects/p/\(id)"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: fake.config.appending(path: "file-history/\(id)"), withIntermediateDirectories: true)
        try Data().write(to: fake.config.appending(path: "projects/p/other.jsonl"))

        let session = try fake.connect(session: SessionRequest(directory: fake.root, key: key, reference: nil))
        defer { session.close() }
        let history = try await session.history()
        #expect(history.map(\.text) == ["hi", "ok", ""])
        #expect(history[0].kind == .user)
        guard case .tool(let tool) = history[2].kind else { Issue.record("도구 없음"); return }
        #expect(tool.name == "Write")
        #expect(tool.output == "done")
        #expect(tool.failed)
        #expect(tool.done)

        ClaudeTranscript.delete(key, in: fake.config)
        let left = try FileManager.default.contentsOfDirectory(atPath: fake.config.appending(path: "projects/p").path)
        #expect(left == ["other.jsonl"])
        #expect(!FileManager.default.fileExists(atPath: fake.config.appending(path: "file-history/\(id)").path))
    }

    @Test func presetsDefaultAsks() {
        let engine = ClaudeEngine()
        #expect(engine.defaultPermission == "default")
        #expect(engine.permissionPresets.first?.id == "default")
        #expect(throws: EngineError.self) { try engine.resolveExecutable("/nonexistent/claude") }
    }
}
