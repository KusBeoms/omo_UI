import AgentKit
import Foundation
import Testing
@testable import OpencodeAdapter

private struct FakeOpencode {
    let root: URL
    let executable: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        executable = root.appending(path: "opencode")
        try """
        #!/usr/bin/env python3
        import base64, json, os, queue, sys, threading
        from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
        here = os.path.dirname(os.path.abspath(__file__))
        if sys.argv[1] == '--version': print('9.9.9'); sys.exit(0)
        open(os.path.join(here, 'pid'), 'w').write(str(os.getpid()))
        log = open(os.path.join(here, 'log'), 'a')
        auth = 'Basic ' + base64.b64encode(('opencode:' + os.environ['OPENCODE_SERVER_PASSWORD']).encode()).decode()
        events = queue.Queue()
        sid = 'ses_x'
        def emit(t, **p): events.put({'type': t, 'properties': dict(sessionID=sid, **p)})
        model = {'id': 'm1', 'name': 'One', 'capabilities': {'input': {'image': True}}, 'limit': {'context': 1000},
                 'variants': {'max': {}, 'low': {}, 'high': {}}}
        providers = {'providers': [{'id': 'p', 'options': {'baseURL': 'http://localhost:9/v1'},
                                    'models': {'m1': model, 'm2': {'id': 'm2', 'name': 'Two'}}}], 'default': {'p': 'm2'}}
        class H(BaseHTTPRequestHandler):
            def log_message(self, *a): pass
            def reply(self, obj, code=200):
                data = json.dumps(obj).encode()
                self.send_response(code); self.send_header('Content-Length', str(len(data))); self.end_headers(); self.wfile.write(data)
            def handle_any(self, method):
                if self.headers.get('Authorization') != auth: return self.reply({}, 401)
                path = self.path.split('?')[0]
                n = int(self.headers.get('Content-Length') or 0)
                body = json.loads(self.rfile.read(n)) if n else None
                log.write(json.dumps({'method': method, 'path': path, 'body': body}) + '\\n'); log.flush()
                if path == '/event':
                    self.send_response(200); self.send_header('Content-Type', 'text/event-stream'); self.end_headers()
                    self.wfile.write(b'data: {"type":"server.connected","properties":{}}\\n\\n'); self.wfile.flush()
                    while True:
                        e = events.get(); self.wfile.write(('data: ' + json.dumps(e) + '\\n\\n').encode()); self.wfile.flush()
                if path == '/config': return self.reply({'model': 'p/m1', 'permission': {'task': 'deny'}})
                if path == '/config/providers': return self.reply(providers)
                if path == '/session' and method == 'POST': return self.reply({'id': 'ses_new'})
                if path == '/session/ses_gone': return self.reply({'data': {'message': 'not found'}}, 404)
                if path == '/session/ses_x' and method == 'GET':
                    return self.reply({'id': 'ses_x', 'model': {'id': 'm1', 'providerID': 'p', 'variant': 'high'}, 'permission': []})
                if path == '/session/ses_x/message':
                    return self.reply([
                        {'info': {'role': 'user'}, 'parts': [{'type': 'text', 'text': 'hi'}, {'type': 'text', 'text': 'x', 'synthetic': True}]},
                        {'info': {'role': 'assistant', 'providerID': 'p', 'modelID': 'm1', 'tokens': {'input': 100, 'output': 50, 'cache': {'read': 50}}},
                         'parts': [{'type': 'text', 'text': 'a'},
                                   {'type': 'tool', 'callID': 'c1', 'tool': 'bash', 'state': {'status': 'completed', 'input': {'command': 'ls'}, 'output': 'f'}}]}])
                if path == '/session/ses_x/prompt_async':
                    emit('message.updated', info={'id': 'msg_u', 'role': 'user'})
                    emit('message.part.updated', part={'id': 'prt_1', 'messageID': 'msg_u', 'type': 'text', 'text': 'go'})
                    emit('session.status', status={'type': 'busy'})
                    emit('message.updated', info={'id': 'msg_a', 'role': 'assistant', 'time': {}})
                    emit('message.part.updated', part={'id': 'prt_2', 'messageID': 'msg_a', 'type': 'text', 'text': ''})
                    emit('message.part.delta', messageID='msg_a', partID='prt_2', field='text', delta='ok')
                    emit('message.part.updated', part={'id': 'prt_3', 'messageID': 'msg_a', 'type': 'tool', 'callID': 'c1', 'tool': 'bash',
                                                       'state': {'status': 'running', 'input': {'command': 'ls'}}})
                    emit('permission.asked', id='per_1', permission='bash', patterns=['ls'], always=['ls *'], metadata={})
                    return self.reply(None, 204)
                if path == '/permission/per_1/reply':
                    emit('permission.replied', requestID='per_1', reply=body['reply'])
                    emit('session.status', status={'type': 'idle'})
                    emit('message.updated', info={'id': 'msg_a', 'role': 'assistant', 'time': {'completed': 1}})
                    return self.reply(True)
                return self.reply(True)
            def do_GET(self): self.handle_any('GET')
            def do_POST(self): self.handle_any('POST')
            def do_PATCH(self): self.handle_any('PATCH')
            def do_DELETE(self): self.handle_any('DELETE')
        server = ThreadingHTTPServer(('127.0.0.1', 0), H)
        server.daemon_threads = True
        print('opencode server listening on http://127.0.0.1:%d' % server.server_address[1], flush=True)
        server.serve_forever()
        """.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
    }

    func options(reference: String? = nil, persistent: Bool = true, permission: String = "ask") -> SessionOptions {
        SessionOptions(executable: executable, directory: root,
                       session: persistent ? SessionRequest(directory: root, key: UUID(), reference: reference) : nil,
                       permission: permission)
    }

    func requests() throws -> [[String: Any]] {
        try String(contentsOf: root.appending(path: "log"), encoding: .utf8).split(separator: "\n")
            .compactMap { try JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    }

    func request(_ method: String, _ path: String) throws -> [String: Any]? {
        try requests().last { $0["method"] as? String == method && $0["path"] as? String == path }
    }

    var pid: pid_t? { (try? String(contentsOf: root.appending(path: "pid"), encoding: .utf8)).flatMap { pid_t($0) } }
}

@MainActor private func waitFor(_ condition: () -> Bool) async throws {
    for _ in 0..<100 where !condition() { try await Task.sleep(for: .milliseconds(50)) }
}

@MainActor struct OpencodeTests {
    @Test func newSessionStartsServerAndCloseKillsIt() async throws {
        let fake = try FakeOpencode()
        let session = try OpencodeEngine().connect(fake.options())
        let state = try await session.state()
        #expect(session.reference == "ses_new")
        #expect(state.model?.id == "p/m1")
        #expect(state.permission == "ask")
        #expect(try await session.version() == "9.9.9")
        let models = try await session.models()
        #expect(models.map(\.id) == ["p/m1", "p/m2"])
        #expect(models[0].levels == ["off", "low", "high", "max"])
        #expect(models[0].supportsImages)
        #expect(models[0].localEndpoint == "localhost:9")
        let rules = try #require(try fake.request("POST", "/session")?["body"] as? [String: Any])["permission"] as? [[String: String]]
        #expect(rules?.first == ["permission": "*", "pattern": "*", "action": "ask"])
        #expect(rules?.last == ["permission": "task", "pattern": "*", "action": "deny"])
        let pid = try #require(fake.pid)
        session.close()
        try await waitFor { kill(pid, 0) != 0 }
        #expect(kill(pid, 0) != 0)
    }

    @Test func turnEventsAndPermissionAnswer() async throws {
        let fake = try FakeOpencode()
        let session = try OpencodeEngine().connect(fake.options(reference: "ses_x"))
        defer { session.close() }
        var events: [String] = []
        var dialog: EngineDialog?
        session.onEvent = { event in
            switch event {
            case .dialog(let d): dialog = d; events.append("dialog")
            case .textDelta(let text): events.append("delta:" + text)
            case .tool(let update): events.append("tool:\(update.name):\(update.input)")
            case .assistantMessage(let body, let failure): events.append("message:\(body):\(failure == nil)")
            case .userMessage(let text): events.append("user:" + text)
            default: events.append(String(describing: event))
            }
        }
        let state = try await session.state()
        #expect(state.model?.id == "p/m1")
        #expect(state.effort == "high")
        let image = PromptImage(data: Data([1, 2]), mimeType: "image/png")
        #expect(try await session.send(AgentPrompt(message: "go", images: [image])) == nil)
        let body = try #require(try fake.request("POST", "/session/ses_x/prompt_async")?["body"] as? [String: Any])
        #expect(body["variant"] as? String == "high")
        #expect(body["model"] as? [String: String] == ["providerID": "p", "modelID": "m1"])
        #expect((body["parts"] as? [[String: String]])?.last?["url"] == "data:image/png;base64,AQI=")
        try await waitFor { dialog != nil }
        let asked = try #require(dialog)
        #expect(asked.options == ["이번만 허용", "항상 허용", "거부"])
        try await session.answer(asked, with: .value("이번만 허용"))
        try await waitFor { events.last == "idle" }
        #expect((try fake.request("POST", "/permission/per_1/reply")?["body"] as? [String: String]) == ["reply": "once"])
        #expect(events == ["user:go", "turnStarted", "assistantStarted", "delta:ok", "tool:bash:ls", "dialog",
                           "dialogResolved(\"per_1\")", "message:ok:true", "idle"])
    }

    @Test func resumedSessionLoadsHistoryAndPatchesPermission() async throws {
        let fake = try FakeOpencode()
        let session = try OpencodeEngine().connect(fake.options(reference: "ses_x", permission: "read-only"))
        defer { session.close() }
        let items = try await session.history()
        #expect(session.reference == "ses_x")
        #expect(items.map(\.text) == ["hi", "a", ""])
        guard case .tool(let tool) = items.last?.kind else { Issue.record("tool missing"); return }
        #expect(tool.output == "f")
        #expect(tool.done)
        #expect(await session.contextUsage()?.tokens == 200)
        let patch = try #require(try fake.request("PATCH", "/session/ses_x")?["body"] as? [String: Any])
        #expect((patch["permission"] as? [[String: String]])?.first?["action"] == "deny")
        #expect(try await session.setPermission("auto") == "auto")
    }

    @Test func missingSessionIsRecreated() async throws {
        let fake = try FakeOpencode()
        let session = try OpencodeEngine().connect(fake.options(reference: "ses_gone"))
        defer { session.close() }
        _ = try await session.state()
        #expect(session.reference == "ses_new")
    }

    @Test func ephemeralSessionIsDeletedOnClose() async throws {
        let fake = try FakeOpencode()
        let session = try OpencodeEngine().connect(fake.options(persistent: false))
        _ = try await session.state()
        #expect(try fake.request("POST", "/session") == nil)
        _ = try await session.send(AgentPrompt(message: "go", images: []))
        #expect(session.reference == nil)
        let pid = try #require(fake.pid)
        session.close()
        try await waitFor { kill(pid, 0) != 0 }
        #expect(try fake.request("DELETE", "/session/ses_new") != nil)
        #expect(kill(pid, 0) != 0)
    }

    @Test func idleWaitsForFailedMessage() {
        var stream = OpencodeStream()
        stream.sessionID = "s"
        func event(_ type: String, _ properties: [String: Any]) -> [AgentEvent] {
            var properties = properties
            properties["sessionID"] = "s"
            return stream.receive(["type": type, "properties": properties])
        }
        _ = event("session.status", ["status": ["type": "busy"]])
        _ = event("message.updated", ["info": ["id": "m", "role": "assistant", "time": [:]]])
        #expect(event("session.status", ["status": ["type": "idle"]]).isEmpty)
        let error: [String: Any] = ["name": "APIError", "data": ["message": "limit"]]
        let done = event("message.updated", ["info": ["id": "m", "role": "assistant", "time": ["completed": 1], "error": error]])
        guard case .assistantMessage(_, let failure) = done.first, case .idle = done.last else { Issue.record("\(done)"); return }
        #expect(failure?.message == "limit")
        #expect(event("session.status", ["status": ["type": "idle"]]).isEmpty)
    }

    @Test func otherSessionsAreIgnored() {
        var stream = OpencodeStream()
        stream.sessionID = "s"
        #expect(stream.receive(["type": "session.status", "properties": ["sessionID": "t", "status": ["type": "busy"]]]).isEmpty)
        _ = stream.receive(["type": "session.created", "properties": ["sessionID": "c", "info": ["parentID": "s"]]])
        let asked = stream.receive(["type": "question.asked", "properties": ["sessionID": "c", "id": "que_1",
            "questions": [["question": "Q", "header": "H", "options": [["label": "A", "description": ""]]]]]])
        guard case .dialog(let dialog) = asked.first else { Issue.record("\(asked)"); return }
        #expect(dialog.kind == .select)
        #expect(dialog.options == ["A"])
    }

    @Test func presetsAskByDefault() {
        let engine = OpencodeEngine()
        #expect(engine.defaultPermission == "ask")
        #expect(engine.permissionPresets.map(\.id) == ["ask", "accept-edits", "read-only", "auto"])
        let rules = OpencodeDecoder.rules("accept-edits", denied: [])
        #expect(rules.last?["permission"] as? String == "edit")
        #expect(OpencodeDecoder.deniedRules(["permission": ["bash": ["rm *": "deny", "ls": "allow"], "task": "deny"]]).count == 2)
        #expect(OpencodeDecoder.permissionReply(.cancel) == "reject")
    }
}
