import AgentKit
import Foundation
import Testing
@testable import CodexAdapter

// codex app-server 0.174.0 스키마를 따르는 가짜 서버
private struct CodexFake {
    let root: URL
    let executable: URL

    init(loggedIn: Bool = true) throws {
        root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        if !loggedIn { try Data().write(to: root.appending(path: "logged_out")) }
        executable = root.appending(path: "codex")
        try """
        #!/usr/bin/env python3
        import json, os, sys
        here = os.path.dirname(os.path.abspath(__file__))
        log = open(os.path.join(here, 'log'), 'a')
        def record(o): log.write(json.dumps(o) + '\\n'); log.flush()
        def send(o): print(json.dumps(o), flush=True)
        def note(m, p): send({'method': m, 'params': p})
        record({'args': sys.argv[1:]})
        if sys.argv[1:] == ['--version']: print('codex-cli 0.174.0'); sys.exit(0)
        effort = [{'reasoningEffort': e, 'description': ''} for e in ('low', 'medium', 'high')]
        models = [{'id': 'm1', 'model': 'm1', 'displayName': 'M1', 'description': '', 'hidden': False, 'isDefault': True,
                   'defaultReasoningEffort': 'medium', 'supportedReasoningEfforts': effort, 'inputModalities': ['text', 'image']},
                  {'id': 'm2', 'model': 'm2', 'displayName': 'M2', 'description': '', 'hidden': False, 'isDefault': False,
                   'defaultReasoningEffort': 'low', 'supportedReasoningEfforts': effort[:1], 'inputModalities': ['text']},
                  {'id': 'h', 'model': 'h', 'displayName': 'H', 'description': '', 'hidden': True, 'isDefault': False,
                   'defaultReasoningEffort': 'low', 'supportedReasoningEfforts': []}]
        def thread(i): return {'id': i, 'turns': [], 'status': {'type': 'idle'}, 'ephemeral': False}
        T = 'thread-1'; turn = 'turn-1'; waiting = {}
        def item(kind, **kw): return dict({'type': kind, 'id': kw.pop('id', kind)}, **kw)
        def started(i): note('item/started', {'threadId': T, 'turnId': turn, 'item': i, 'startedAtMs': 0})
        def completed(i): note('item/completed', {'threadId': T, 'turnId': turn, 'item': i, 'completedAtMs': 0})
        def finish(status='completed', error=None):
            note('turn/completed', {'threadId': T, 'turn': {'id': turn, 'items': [], 'status': status, 'error': error}})
        for line in sys.stdin:
            c = json.loads(line); record(c)
            m = c.get('method'); i = c.get('id'); p = c.get('params', {})
            if m is None:
                kind = waiting.pop(i, None)
                if kind == 'approval':
                    command = item('commandExecution', id='cmd', command='ls', cwd='/', commandActions=[], status='completed',
                                   aggregatedOutput=None, exitCode=0)
                    completed(command)
                finish()
                continue
            if i is None: continue
            r = {}
            if m == 'initialize': r = {'userAgent': 'fake', 'codexHome': here, 'platformFamily': 'unix', 'platformOs': 'macos'}
            elif m == 'account/read':
                out = os.path.exists(os.path.join(here, 'logged_out'))
                r = {'account': None if out else {'type': 'apiKey'}, 'requiresOpenaiAuth': True}
            elif m == 'model/list':
                r = {'data': models[:1], 'nextCursor': 'next'} if not p.get('cursor') else {'data': models[1:], 'nextCursor': None}
            elif m == 'thread/start':
                T = 'thread-ephemeral' if p.get('ephemeral') else 'thread-new'
                r = {'thread': thread(T), 'model': 'm1', 'modelProvider': 'openai', 'reasoningEffort': None,
                     'approvalPolicy': p.get('approvalPolicy'), 'sandbox': {'type': 'workspaceWrite'}, 'cwd': p.get('cwd')}
            elif m == 'thread/resume':
                if p['threadId'] != 'known':
                    send({'id': i, 'error': {'code': -32600, 'message': 'no rollout found for thread id ' + p['threadId']}}); continue
                T = 'known'
                r = {'thread': thread(T), 'model': 'm2', 'modelProvider': 'openai', 'reasoningEffort': 'low',
                     'approvalPolicy': 'untrusted', 'sandbox': {'type': 'workspaceWrite'}, 'cwd': p.get('cwd')}
            elif m == 'thread/items/list':
                entries = [item('userMessage', id='u', content=[{'type': 'text', 'text': 'hi', 'text_elements': []}, {'type': 'image', 'url': 'x'}]),
                           item('reasoning', id='r'),
                           item('commandExecution', id='c', command='pwd', cwd='/', commandActions=[], status='failed', aggregatedOutput='boom', exitCode=1),
                           item('agentMessage', id='a', text='hello')]
                page = entries[:2] if not p.get('cursor') else entries[2:]
                r = {'data': [{'turnId': 't', 'item': e} for e in page], 'nextCursor': None if p.get('cursor') else 'c2'}
            elif m == 'thread/delete' and p['threadId'] == 'locked' and not os.path.exists(os.path.join(here, 'unlocked')):
                open(os.path.join(here, 'unlocked'), 'w').close()
                send({'id': i, 'error': {'code': -32600, 'message': 'thread locked already has an active writer'}}); continue
            elif m == 'thread/delete': r = {}
            elif m == 'turn/interrupt':
                send({'id': i, 'result': {}}); finish('interrupted'); continue
            elif m == 'turn/start':
                text = p['input'][0]['text']
                if text == 'early':
                    note('turn/started', {'threadId': T, 'turn': {'id': turn, 'items': [], 'status': 'inProgress'}})
                    finish()
                    send({'id': i, 'result': {'turn': {'id': turn, 'items': [], 'status': 'inProgress'}}})
                    continue
                send({'id': i, 'result': {'turn': {'id': turn, 'items': [], 'status': 'inProgress'}}})
                note('turn/started', {'threadId': T, 'turn': {'id': turn, 'items': [], 'status': 'inProgress'}})
                note('turn/started', {'threadId': 'other', 'turn': {'id': 'x', 'items': [], 'status': 'inProgress'}})
                started(item('userMessage', id='u1', content=p['input']))
                if text == 'hello':
                    started(item('agentMessage', id='a1', text=''))
                    for d in ('Hel', 'lo'): note('item/agentMessage/delta', {'threadId': T, 'turnId': turn, 'itemId': 'a1', 'delta': d})
                    completed(item('agentMessage', id='a1', text='Hello'))
                    cmd = item('commandExecution', id='c1', command='ls', cwd='/', commandActions=[], status='inProgress')
                    started(cmd)
                    for d in ('a\\n', 'b\\n'): note('item/commandExecution/outputDelta', {'threadId': T, 'turnId': turn, 'itemId': 'c1', 'delta': d})
                    completed(dict(cmd, status='completed', exitCode=0))
                    completed(item('fileChange', id='f1', status='completed',
                                   changes=[{'path': 'a.txt', 'kind': {'type': 'add'}, 'diff': '+x'}]))
                    usage = {'totalTokens': 300, 'inputTokens': 200, 'outputTokens': 100, 'cachedInputTokens': 0, 'reasoningOutputTokens': 0}
                    note('thread/tokenUsage/updated', {'threadId': T, 'turnId': turn,
                         'tokenUsage': {'last': usage, 'total': usage, 'modelContextWindow': 1000}})
                    finish()
                elif text == 'approve':
                    started(item('commandExecution', id='cmd', command='ls', cwd='/', commandActions=[], status='inProgress'))
                    waiting[900] = 'approval'
                    send({'id': 900, 'method': 'item/commandExecution/requestApproval',
                          'params': {'threadId': T, 'turnId': turn, 'itemId': 'cmd', 'startedAtMs': 0, 'command': 'ls', 'reason': 'why'}})
                elif text == 'ask':
                    waiting['q'] = 'input'
                    qs = [{'id': 'color', 'header': 'Color', 'question': 'Pick', 'options': [{'label': 'red', 'description': ''}]},
                          {'id': 'name', 'header': 'Name', 'question': 'Type', 'isSecret': True}]
                    send({'id': 'q', 'method': 'item/tool/requestUserInput',
                          'params': {'threadId': T, 'turnId': turn, 'itemId': 'i', 'isBlocking': True, 'questions': qs}})
                elif text == 'resolve':
                    send({'id': 901, 'method': 'item/fileChange/requestApproval',
                          'params': {'threadId': T, 'turnId': turn, 'itemId': 'f', 'startedAtMs': 0}})
                    note('serverRequest/resolved', {'threadId': T, 'requestId': 901})
                    finish()
                elif text == 'unknown':
                    waiting['dyn'] = 'unknown'
                    send({'id': 'dyn', 'method': 'item/tool/call', 'params': {'threadId': T, 'turnId': turn}})
                elif text == 'fail':
                    error = {'message': 'unexpected status 401 Unauthorized', 'codexErrorInfo': {'httpConnectionFailed': {'httpStatusCode': 401}}}
                    note('error', {'threadId': T, 'turnId': turn, 'error': error, 'willRetry': False})
                    finish('failed', error)
                continue
            send({'id': i, 'result': r})
        """.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
    }

    func options(reference: String? = nil, persistent: Bool = false, permission: String = "ask") -> SessionOptions {
        let request = persistent ? SessionRequest(directory: root, key: UUID(), reference: reference) : nil
        return SessionOptions(executable: executable, directory: root, session: request, permission: permission)
    }

    func records() throws -> [[String: Any]] {
        try String(contentsOf: root.appending(path: "log"), encoding: .utf8)
            .split(separator: "\n")
            .compactMap { try JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    }

    func sent(_ method: String) throws -> [[String: Any]] {
        try records().filter { $0["method"] as? String == method }.map { $0["params"] as? [String: Any] ?? [:] }
    }

    func reply(to id: Any) throws -> [String: Any]? {
        try records().last { $0["method"] == nil && "\($0["id"] ?? "")" == "\(id)" }
    }
}

@MainActor private final class Recorder {
    var events: [AgentEvent] = []

    init(_ session: any AgentSession) {
        session.onEvent = { [weak self] in self?.events.append($0) }
    }

    func wait(_ condition: () throws -> Bool) async throws {
        for _ in 0..<250 where try !condition() { try await Task.sleep(for: .milliseconds(20)) }
        #expect(try condition())
    }

    var idle: Bool { events.contains { if case .idle = $0 { true } else { false } } }
    var dialogs: [EngineDialog] { events.compactMap { if case .dialog(let dialog) = $0 { dialog } else { nil } } }
}

private func prompt(_ text: String, images: [PromptImage] = []) -> AgentPrompt {
    AgentPrompt(message: text, images: images)
}

@MainActor struct CodexTests {
    @Test func presetsDefaultToAsking() {
        let engine = CodexEngine()
        #expect(engine.defaultPermission == "ask")
        let ask = CodexPermission.preset(engine.defaultPermission)
        #expect(ask.approval == "untrusted")
        #expect(ask.sandbox == "workspace-write")
        #expect(CodexPermission.preset("unknown").sandbox == "workspace-write")
        #expect(CodexPermission.preset("full-access").sandbox == "danger-full-access")
        #expect(engine.permissionPresets.map(\.id) == ["read-only", "ask", "workspace", "full-access"])
    }

    @Test func handshakeStartsEphemeralThread() async throws {
        let fake = try CodexFake()
        let session = try CodexEngine().connect(fake.options())
        defer { session.close() }
        let state = try await session.state()
        #expect(state.model?.modelID == "m1")
        #expect(state.model?.levels == ["low", "medium", "high"])
        #expect(state.effort == "medium")
        #expect(state.permission == "ask")
        #expect(try await session.models().map(\.modelID) == ["m1", "m2"])
        #expect(try await session.version() == "Codex 0.174.0")
        #expect(session.reference == nil)
        #expect(try await session.history().isEmpty)
        let methods = try fake.records().compactMap { $0["method"] as? String }
        #expect(Array(methods.prefix(4)) == ["initialize", "initialized", "account/read", "thread/start"])
        let start = try #require(try fake.sent("thread/start").first)
        #expect(start["ephemeral"] as? Bool == true)
        #expect(start["approvalPolicy"] as? String == "untrusted")
        #expect(start["sandbox"] as? String == "workspace-write")
        #expect(start["cwd"] as? String == fake.root.path)
        #expect(try fake.records().first?["args"] as? [String] == ["app-server"])
    }

    @Test func persistentThreadReturnsReference() async throws {
        let fake = try CodexFake()
        let session = try CodexEngine().connect(fake.options(persistent: true, permission: "read-only"))
        defer { session.close() }
        _ = try await session.state()
        #expect(session.reference == "thread-new")
        let start = try #require(try fake.sent("thread/start").first)
        #expect(start["ephemeral"] as? Bool == false)
        #expect(start["sandbox"] as? String == "read-only")
    }

    @Test func resumeWithoutRolloutStartsNewThread() async throws {
        let fake = try CodexFake()
        let session = try CodexEngine().connect(fake.options(reference: "empty", persistent: true))
        defer { session.close() }
        #expect(try await session.history().isEmpty)
        #expect(session.reference == "thread-new")
        #expect(try fake.sent("thread/resume").first?["threadId"] as? String == "empty")
    }

    @Test func resumedThreadLoadsHistory() async throws {
        let fake = try CodexFake()
        let session = try CodexEngine().connect(fake.options(reference: "known", persistent: true))
        defer { session.close() }
        let state = try await session.state()
        #expect(state.model?.modelID == "m2")
        #expect(state.effort == "low")
        let items = try await session.history()
        #expect(session.reference == "known")
        #expect(items.count == 3)
        #expect(items[0].kind == .user && items[0].text == "hi\n[이미지]")
        guard case .tool(let tool) = items[1].kind else { Issue.record("도구 항목 없음"); return }
        #expect(tool.name == "명령" && tool.input == "pwd" && tool.output == "boom" && tool.done && tool.failed)
        #expect(items[2].kind == .assistant && items[2].text == "hello")
        #expect(try fake.sent("thread/resume").first?["excludeTurns"] as? Bool == true)
        #expect(try fake.sent("thread/items/list").map { $0["cursor"] as? String } == [nil, "c2"])
    }

    @Test func streamsTurn() async throws {
        let fake = try CodexFake()
        let session = try CodexEngine().connect(fake.options())
        defer { session.close() }
        let recorder = Recorder(session)
        let image = PromptImage(data: Data([1, 2]), mimeType: "image/png")
        #expect(try await session.send(prompt("hello", images: [image])) == nil)
        try await recorder.wait { recorder.idle }
        var text = ""
        var final = ""
        var tools: [ToolUpdate] = []
        var turnStarts = 0
        for event in recorder.events {
            switch event {
            case .textDelta(let delta): text += delta
            case .assistantMessage(let body, let failure): final = body; #expect(failure == nil)
            case .tool(let update): tools.append(update)
            case .turnStarted: turnStarts += 1
            default: break
            }
        }
        #expect(turnStarts == 1)
        #expect(text == "Hello" && final == "Hello")
        let command = tools.filter { $0.id == "c1" }
        #expect(command.map(\.output) == [nil, "a\n", "a\nb\n", "a\nb\n"])
        #expect(command.last?.finished == true && command.last?.failed == false)
        #expect(tools.last?.name == "파일 수정" && tools.last?.input == "add a.txt" && tools.last?.output == "+x")
        if case .userMessage(let body) = recorder.events.first(where: { if case .userMessage = $0 { true } else { false } }) {
            #expect(body == "hello\n[이미지]")
        } else { Issue.record("사용자 메시지 없음") }
        let usage = await session.contextUsage()
        #expect(usage == ContextUsage(tokens: 300, window: 1000, percent: 30))
        let start = try #require(try fake.sent("turn/start").first)
        #expect(start["threadId"] as? String == "thread-ephemeral")
        #expect(start["model"] as? String == "m1")
        #expect(start["approvalPolicy"] as? String == "untrusted")
        #expect((start["sandboxPolicy"] as? [String: Any])?["type"] as? String == "workspaceWrite")
        let input = start["input"] as? [[String: Any]] ?? []
        #expect(input.last?["url"] as? String == "data:image/png;base64,AQI=")
        #expect(try await session.state().isStreaming == false)
    }

    @Test func completionBeforeResponseLeavesTurnFinished() async throws {
        let session = try CodexEngine().connect(try CodexFake().options())
        defer { session.close() }
        let recorder = Recorder(session)
        _ = try await session.send(prompt("early"))
        try await recorder.wait { recorder.idle }
        #expect(try await session.state().isStreaming == false)
    }

    @Test func settingsApplyToNextTurn() async throws {
        let fake = try CodexFake()
        let session = try CodexEngine().connect(fake.options())
        defer { session.close() }
        try await session.setEffort("high")
        let m2 = try #require(try await session.models().last)
        try await session.setModel(m2)
        var state = try await session.state()
        #expect(state.model?.modelID == "m2")
        #expect(state.effort == "low")
        await #expect(throws: EngineError.self) { try await session.setEffort("high") }
        #expect(try await session.setPermission("full-access") == "full-access")
        await #expect(throws: EngineError.self) { _ = try await session.setPermission("auto") }
        let unknown = AgentModel(modelID: "zz", provider: "openai", name: "zz", supportsImages: false, localEndpoint: nil, levels: [])
        await #expect(throws: EngineError.self) { try await session.setModel(unknown) }
        let recorder = Recorder(session)
        _ = try await session.send(prompt("hello"))
        try await recorder.wait { recorder.idle }
        let start = try #require(try fake.sent("turn/start").first)
        #expect(start["model"] as? String == "m2")
        #expect(start["effort"] == nil)
        #expect(start["approvalPolicy"] as? String == "never")
        #expect((start["sandboxPolicy"] as? [String: Any])?["type"] as? String == "dangerFullAccess")
        state = try await session.state()
        #expect(state.permission == "full-access")
    }

    @Test func approvalRequestBecomesDialog() async throws {
        let fake = try CodexFake()
        let session = try CodexEngine().connect(fake.options())
        defer { session.close() }
        let recorder = Recorder(session)
        _ = try await session.send(prompt("approve"))
        try await recorder.wait { !recorder.dialogs.isEmpty }
        let dialog = try #require(recorder.dialogs.first)
        #expect(dialog.id == "900")
        #expect(dialog.kind == .select)
        #expect(dialog.title == "명령 실행 확인")
        #expect(dialog.message == "ls\n\nwhy")
        #expect(dialog.options == ["허용", "세션 동안 허용", "거부"])
        try await session.answer(dialog, with: .value("세션 동안 허용"))
        try await recorder.wait { recorder.idle }
        let reply = try #require(try fake.reply(to: 900))
        #expect((reply["result"] as? [String: Any])?["decision"] as? String == "acceptForSession")
        await #expect(throws: EngineError.self) { try await session.answer(dialog, with: .confirm(true)) }
    }

    @Test func userInputCollectsEveryQuestion() async throws {
        let fake = try CodexFake()
        let session = try CodexEngine().connect(fake.options())
        defer { session.close() }
        let recorder = Recorder(session)
        _ = try await session.send(prompt("ask"))
        try await recorder.wait { recorder.dialogs.count == 2 }
        let dialogs = recorder.dialogs
        #expect(dialogs.map(\.kind) == [.select, .input])
        #expect(dialogs[0].options == ["red"])
        #expect(dialogs[1].secret)
        try await session.answer(dialogs[0], with: .value("red"))
        #expect(try fake.reply(to: "q") == nil)
        try await session.answer(dialogs[1], with: .value("Kim"))
        try await recorder.wait { recorder.idle }
        let reply = try #require(try fake.reply(to: "q"))
        let answers = (reply["result"] as? [String: Any])?["answers"] as? [String: [String: [String]]]
        #expect(answers == ["color": ["answers": ["red"]], "name": ["answers": ["Kim"]]])
    }

    @Test func resolvedRequestClosesDialog() async throws {
        let fake = try CodexFake()
        let session = try CodexEngine().connect(fake.options())
        defer { session.close() }
        let recorder = Recorder(session)
        _ = try await session.send(prompt("resolve"))
        try await recorder.wait { recorder.idle }
        #expect(recorder.events.contains { if case .dialogResolved("901") = $0 { true } else { false } })
    }

    @Test func unknownServerRequestGetsError() async throws {
        let fake = try CodexFake()
        let session = try CodexEngine().connect(fake.options())
        defer { session.close() }
        let recorder = Recorder(session)
        _ = try await session.send(prompt("unknown"))
        try await recorder.wait { recorder.idle }
        let reply = try #require(try fake.reply(to: "dyn"))
        #expect((reply["error"] as? [String: Any])?["code"] as? Int == -32601)
        #expect(recorder.dialogs.isEmpty)
    }

    @Test func unauthorizedTurnAsksForLogin() async throws {
        let fake = try CodexFake()
        let session = try CodexEngine().connect(fake.options())
        defer { session.close() }
        let recorder = Recorder(session)
        _ = try await session.send(prompt("fail"))
        try await recorder.wait { recorder.idle }
        let failure = recorder.events.compactMap { if case .assistantMessage(_, let failure) = $0 { failure } else { nil } }.first
        #expect(failure?.message == CodexItems.loginMessage)
    }

    @Test func loggedOutSendThrowsBeforeTurn() async throws {
        let fake = try CodexFake(loggedIn: false)
        let session = try CodexEngine().connect(fake.options())
        defer { session.close() }
        _ = try await session.state()
        do {
            _ = try await session.send(prompt("hello"))
            Issue.record("로그인 오류 없음")
        } catch {
            #expect(error.localizedDescription == CodexItems.loginMessage)
        }
        #expect(try fake.sent("turn/start").isEmpty)
        #expect(try fake.sent("account/read").count == 2)
    }

    @Test func abortInterruptsActiveTurn() async throws {
        let fake = try CodexFake()
        let session = try CodexEngine().connect(fake.options())
        defer { session.close() }
        #expect(try await session.abort())
        let recorder = Recorder(session)
        _ = try await session.send(prompt("approve"))
        try await recorder.wait { !recorder.dialogs.isEmpty }
        #expect(try await session.state().isStreaming)
        _ = try await session.abort()
        try await recorder.wait { recorder.idle }
        let interrupt = try #require(try fake.sent("turn/interrupt").first)
        #expect(interrupt["threadId"] as? String == "thread-ephemeral")
        #expect(interrupt["turnId"] as? String == "turn-1")
    }

    @Test func deleteRetriesWhileThreadIsLocked() async throws {
        let fake = try CodexFake()
        CodexEngine.delete(thread: "locked", executable: fake.executable)
        for _ in 0..<250 where (try? fake.sent("thread/delete"))?.count ?? 0 < 2 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(try fake.sent("thread/delete").map { $0["threadId"] as? String } == ["locked", "locked"])
        #expect(try fake.sent("initialize").count == 1)
    }

    @Test func toolMapping() throws {
        let mcp = try #require(CodexItems.tool(["type": "mcpToolCall", "id": "x", "server": "s", "tool": "t", "status": "failed",
                                                "arguments": ["a": 1], "error": ["message": "bad"]], completed: true))
        #expect(mcp.name == "s.t" && mcp.input == "{\"a\":1}" && mcp.output == "bad" && mcp.failed)
        let running = try #require(CodexItems.tool(["type": "webSearch", "id": "w", "query": "q"], completed: false))
        #expect(!running.finished && !running.failed)
        #expect(CodexItems.tool(["type": "reasoning", "id": "r"], completed: true) == nil)
        #expect(CodexItems.failure(["message": "x", "codexErrorInfo": "unauthorized"]).message == CodexItems.loginMessage)
        let network = CodexItems.failure(["message": "x", "codexErrorInfo": ["httpConnectionFailed": ["httpStatusCode": NSNull()]]])
        #expect(network.isNetwork && network.message == "x")
    }
}
