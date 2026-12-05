import AgentKit
import Foundation
import Testing
@testable import OmODesktop

@MainActor private final class FakeSession: AgentSession {
    var onEvent: ((AgentEvent) -> Void)?
    var onDiagnostic: ((String) -> Void)?
    var onExit: ((Int32) -> Void)?
    var reference: String?
    let options: SessionOptions
    var prompts: [AgentPrompt] = []
    var sendError: Error?
    var closed = false

    init(_ options: SessionOptions, reference: String?) {
        self.options = options
        self.reference = reference
    }

    func version() async throws -> String { "1" }
    func state() async throws -> AgentState { AgentState(model: nil, effort: "off", permission: nil, isStreaming: false) }
    func models() async throws -> [AgentModel] { [] }
    func history() async throws -> [TranscriptItem] { [] }
    func contextUsage() async -> ContextUsage? { nil }
    func setModel(_ model: AgentModel) async throws {}
    func setEffort(_ level: String) async throws {}
    func setPermission(_ preset: String) async throws -> String { preset }
    func send(_ prompt: AgentPrompt) async throws -> Bool? {
        if let sendError { throw sendError }
        prompts.append(prompt)
        return nil
    }
    func abort() async throws -> Bool { true }
    func answer(_ dialog: EngineDialog, with answer: DialogAnswer) async throws {}
    func close() { closed = true }
}

@MainActor private final class FakeAdapter: AgentAdapter {
    let id: String
    let name: String
    let executableName: String
    let permissionPresets: [PermissionPreset]
    let defaultPermission: String
    let fallbackVersion = ""
    let configDirectory = URL(fileURLWithPath: "/tmp")
    var sessions: [FakeSession] = []
    var deleted: [UUID] = []
    var reference: String?

    init(_ id: String, permission: String = "") {
        self.id = id
        name = id
        executableName = id
        defaultPermission = permission
        permissionPresets = permission.isEmpty ? [] : [PermissionPreset(id: permission, name: permission, detail: "")]
    }

    func resolveExecutable(_ override: String) throws -> URL { URL(fileURLWithPath: "/usr/bin/true") }
    func connect(_ options: SessionOptions) throws -> any AgentSession {
        let session = FakeSession(options, reference: reference)
        sessions.append(session)
        return session
    }
    func deleteSession(_ session: SessionRequest, executableOverride: String) { deleted.append(session.key) }
}

@MainActor private struct Fixture {
    let storage = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let omo = FakeAdapter("omo", permission: "auto")
    let pi = FakeAdapter("pi")

    func workspace() -> Workspace { Workspace(adapters: [omo, pi], storage: storage) }

    func settle(_ store: Workspace) async throws {
        for _ in 0..<200 {
            try await Task.sleep(for: .milliseconds(10))
            if store.connected && !store.opening { return }
        }
        Issue.record("연결 대기 초과")
    }

    func started() async throws -> Workspace {
        let store = workspace()
        await store.start()
        return store
    }
}

@MainActor struct WorkspaceTests {
    @Test func conversationKeepsItsEngine() async throws {
        let fixture = Fixture()
        let store = try await fixture.started()
        store.selectEngine("pi")
        try await fixture.settle(store)
        #expect(store.engineID == "pi")
        #expect(store.permission == "")
        store.draft = "hello"
        await store.send()
        let id = try #require(store.activeID)
        #expect(store.active?.engine == "pi")
        #expect(fixture.pi.sessions.last?.prompts.map(\.message) == ["hello"])

        store.busy = false
        store.selectEngine("omo")
        try await fixture.settle(store)
        #expect(store.activeID == nil)
        #expect(store.engineID == "omo")
        #expect(store.permission == "auto")

        store.navigate(id)
        try await fixture.settle(store)
        #expect(store.engineID == "pi")
        #expect(store.preferredEngineID == "omo")
    }

    @Test func switchingEngineKeepsDraft() async throws {
        let fixture = Fixture()
        let store = try await fixture.started()
        store.draft = "first"
        await store.send()
        store.busy = false
        store.draft = "unsent"
        store.selectEngine("pi")
        try await fixture.settle(store)
        #expect(store.activeID == nil)
        #expect(store.draft == "unsent")
    }

    @Test func busyBlocksEngineSwitch() async throws {
        let store = try await Fixture().started()
        store.busy = true
        store.selectEngine("pi")
        #expect(store.preferredEngineID == "omo")
        #expect(store.warning != nil)
    }

    @Test func conversationWithoutEngineOpensWithOmo() async throws {
        let fixture = Fixture()
        try FileManager.default.createDirectory(at: fixture.storage, withIntermediateDirectories: true)
        let id = UUID()
        try #"[{"id":"\#(id)","title":"old","directory":"file:///tmp/","mode":"chat","updated":0}]"#
            .write(to: fixture.storage.appending(path: "conversations.json"), atomically: true, encoding: .utf8)
        let store = try await fixture.started()
        store.selectEngine("pi")
        try await fixture.settle(store)
        store.navigate(id)
        try await fixture.settle(store)
        #expect(store.engineID == "omo")
        #expect(fixture.omo.sessions.last?.options.session?.key == id)
        store.deleteConversation(id)
        #expect(fixture.omo.deleted == [id])
        #expect(fixture.pi.deleted.isEmpty)
    }

    @Test func engineReferenceIsSavedAndReused() async throws {
        let fixture = Fixture()
        fixture.omo.reference = "thread-1"
        let store = try await fixture.started()
        store.draft = "x"
        await store.send()
        let reloaded = fixture.workspace()
        #expect(reloaded.conversations.first?.reference == "thread-1")
    }

    @Test func failedSendRestoresDraft() async throws {
        let fixture = Fixture()
        let store = try await fixture.started()
        store.draft = "x"
        await store.send()
        store.busy = false
        fixture.omo.sessions.last?.sendError = EngineError("fail")
        store.draft = "again"
        await store.send()
        #expect(store.draft == "again")
        #expect(store.warning == "fail")
        #expect(!store.busy)
    }

    @Test func streamedTextAndToolsBuildTranscript() async throws {
        let fixture = Fixture()
        let store = try await fixture.started()
        let emit = try #require(fixture.omo.sessions.last?.onEvent)
        emit(.turnStarted)
        emit(.textDelta("he"))
        emit(.textDelta("y"))
        emit(.tool(ToolUpdate(id: "t", name: "bash", input: "ls", output: nil, finished: false, failed: false)))
        emit(.tool(ToolUpdate(id: "t", name: "도구", input: "", output: "out", finished: true, failed: false)))
        #expect(store.busy)
        #expect(store.items.map(\.text) == ["hey", ""])
        #expect(store.activities == [ToolActivity(id: "t", name: "bash", input: "ls", output: "out", done: true)])
        emit(.idle)
        #expect(!store.busy)
    }

    @Test func unsupportedImageAttachmentIsRejected() async throws {
        let fixture = Fixture()
        let store = try await fixture.started()
        let image = fixture.storage.appending(path: "a.png")
        try Data([1]).write(to: image)
        store.attachments = [image]
        await store.send()
        #expect(store.warning != nil)
        #expect(store.activeID == nil)
        #expect(store.attachments == [image])
    }
}
