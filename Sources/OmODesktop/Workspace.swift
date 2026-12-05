import AgentKit
import AppKit
import Observation
import UniformTypeIdentifiers

enum WorkspaceMode: String, Codable { case chat, code }

struct Conversation: Identifiable, Codable, Equatable {
    let id: UUID
    var title: String
    let directory: URL
    let mode: WorkspaceMode
    var updated: Date
    // nil은 엔진 선택 이전에 저장된 omo 대화
    var engine: String?
    var reference: String?
}

struct Change: Identifiable {
    let status: String
    let path: String
    var id: String { path }
}

@MainActor @Observable
final class Workspace {
    var conversations: [Conversation] = []
    var activeID: UUID?
    var mode: WorkspaceMode = .chat
    var directory: URL
    var items: [TranscriptItem] = []
    var draft = ""
    var attachments: [URL] = []
    var models: [AgentModel] = []
    var currentModel: AgentModel?
    var providerAnswered: Bool?
    var effort = "off"
    var permission: String
    var connected = false
    var opening = false
    var busy = false
    var stopping = false
    private var sending = false
    var warning: String?
    var issue: String?
    var diagnostics: [String] = []
    var version = ""
    var contextUsage: ContextUsage?
    var dialogs: [EngineDialog] = []
    var branch = ""
    var changes: [Change] = []
    var projectFiles: [URL] = []
    /// Total entries in the working folder; `projectFiles` keeps only the first 150.
    var projectFileTotal = 0
    /// Transcript item the view should scroll to; set by search, cleared by the transcript.
    var focusItemID: UUID?
    var selectedChange: Change?
    var diff = ""
    var binaryOverride = ""
    private(set) var engineID: String
    private(set) var preferredEngineID: String
    private(set) var backStack: [UUID?] = []
    private(set) var forwardStack: [UUID?] = []

    let adapters: [any AgentAdapter]
    private let persistsSettings: Bool
    private let storage: URL
    private var session: (any AgentSession)?
    private var streamingID: UUID?
    private var directoryQuery: Task<Void, Never>?
    private var diffQuery: Task<Void, Never>?
    private var draftModel: AgentModel?
    private var draftEffort: String?

    init(adapters: [any AgentAdapter], storage: URL? = nil) {
        self.adapters = adapters
        persistsSettings = storage == nil
        let preferred = storage == nil ? UserDefaults.standard.string(forKey: "engine") : nil
        let initial = adapters.first { $0.id == preferred } ?? adapters[0]
        engineID = initial.id
        preferredEngineID = initial.id
        permission = initial.defaultPermission
        self.storage = storage ?? URL.applicationSupportDirectory.appending(path: "OmO Desktop", directoryHint: .isDirectory)
        let defaultDirectory = self.storage.appending(path: "Workspace", directoryHint: .isDirectory)
        let saved = UserDefaults.standard.string(forKey: "workspaceDirectory").map { URL(fileURLWithPath: $0) }
        directory = storage == nil ? (saved.flatMap { Self.isDirectory($0) ? $0 : nil } ?? defaultDirectory) : defaultDirectory
        binaryOverride = savedExecutable(initial.id)
        do {
            try FileManager.default.createDirectory(at: defaultDirectory, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: self.storage.appending(path: "Sessions"), withIntermediateDirectories: true)
            let index = self.storage.appending(path: "conversations.json")
            if FileManager.default.fileExists(atPath: index.path) {
                conversations = try JSONDecoder().decode([Conversation].self, from: Data(contentsOf: index))
            }
        } catch {
            issue = error.localizedDescription
        }
    }

    var active: Conversation? { conversations.first { $0.id == activeID } }
    var sorted: [Conversation] { conversations.sorted { $0.updated > $1.updated } }
    var activities: [ToolActivity] { items.compactMap { if case .tool(let activity) = $0.kind { activity } else { nil } } }
    var canSend: Bool { connected && !busy && !opening && !sending && (!draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty) }
    var canNavigate: Bool { !busy && !opening && !stopping && !sending }
    private var adapter: any AgentAdapter { adapters.first { $0.id == engineID } ?? adapters[0] }
    var engineName: String { adapter.name }
    var engineExecutableName: String { adapter.executableName }
    var executablePath: String { resolvedPath(binaryOverride) ?? "연결되지 않음" }
    var permissionPresets: [PermissionPreset] { adapter.permissionPresets }
    var engineConfigDirectory: URL { adapter.configDirectory }
    func resolvedPath(_ override: String) -> String? { try? adapter.resolveExecutable(override).path }
    var hasChosenDirectory: Bool { directory != storage.appending(path: "Workspace", directoryHint: .isDirectory) }

    static func isDirectory(_ url: URL) -> Bool {
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) && directory.boolValue
    }

    func start() async {
        guard session == nil, !opening else { return }
        refreshDirectory()
        await open(active)
    }

    func reconnect() async {
        guard canNavigate else { return }
        warning = nil
        await open(active)
    }

    func saveExecutable(_ path: String) async {
        guard canNavigate else { return }
        binaryOverride = path
        if persistsSettings { UserDefaults.standard.set(path, forKey: "\(engineID)Executable") }
        await reconnect()
    }

    // 새 대화에 쓸 엔진, 기존 대화는 만든 엔진 유지
    func selectEngine(_ id: String) {
        guard canNavigate else { explainBlock(); return }
        guard id != preferredEngineID || id != engineID, adapters.contains(where: { $0.id == id }) else { return }
        preferredEngineID = id
        if persistsSettings { UserDefaults.standard.set(id, forKey: "engine") }
        draftModel = nil
        draftEffort = nil
        warning = nil
        if activeID != nil {
            // 새 대화로 넘어가도 작성 중인 입력 유지
            let (text, files) = (draft, attachments)
            navigate(nil)
            (draft, attachments) = (text, files)
        } else { Task { await open(nil) } }
    }

    private func savedExecutable(_ id: String) -> String {
        persistsSettings ? (UserDefaults.standard.string(forKey: "\(id)Executable") ?? "") : ""
    }

    private func use(_ id: String) {
        guard id != engineID else { return }
        engineID = id
        binaryOverride = savedExecutable(id)
        permission = adapter.defaultPermission
        models = []
        currentModel = nil
        effort = "off"
        version = ""
    }

    private func sessionRequest(_ conversation: Conversation) -> SessionRequest {
        SessionRequest(directory: storage.appending(path: "Sessions"), key: conversation.id, reference: conversation.reference)
    }

    func close() {
        session?.close()
        session = nil
        connected = false
    }

    func newConversation(_ newMode: WorkspaceMode? = nil) {
        guard canNavigate else { explainBlock(); return }
        if let newMode { mode = newMode }
        if activeID == nil {
            draft = ""
            attachments = []
            return
        }
        navigate(nil)
    }

    func pickFolder() {
        guard canNavigate else { explainBlock(); return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.directoryURL = directory
        panel.prompt = "선택"
        panel.begin { [weak self] response in
            if response == .OK, let url = panel.url { self?.setDirectory(url) }
        }
    }

    func setDirectory(_ url: URL) {
        guard canNavigate else { explainBlock(); return }
        guard Self.isDirectory(url) else { return }
        let hadConversation = activeID != nil
        if hadConversation { backStack.append(activeID); forwardStack = [] }
        activeID = nil
        directory = url.standardizedFileURL
        if persistsSettings { UserDefaults.standard.set(directory.path, forKey: "workspaceDirectory") }
        if hadConversation { draft = ""; attachments = []; items = [] }
        refreshDirectory()
        Task { await open(nil) }
    }

    func pickAttachments() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.directoryURL = directory
        panel.prompt = "첨부"
        panel.begin { [weak self] response in
            guard response == .OK, let self else { return }
            for url in panel.urls where !self.attachments.contains(url) { self.attachments.append(url) }
        }
    }

    func navigate(_ id: UUID?) {
        guard canNavigate else { explainBlock(); return }
        guard activeID != id else { return }
        backStack.append(activeID)
        forwardStack = []
        activate(id)
    }

    func goBack() {
        guard canNavigate else { explainBlock(); return }
        guard !backStack.isEmpty else { return }
        forwardStack.append(activeID)
        activate(backStack.removeLast())
    }

    func goForward() {
        guard canNavigate else { explainBlock(); return }
        guard !forwardStack.isEmpty else { return }
        backStack.append(activeID)
        activate(forwardStack.removeLast())
    }

    private func activate(_ id: UUID?) {
        activeID = id
        if let active {
            directory = active.directory
            mode = active.mode
        }
        items = []
        draft = ""
        attachments = []
        refreshDirectory()
        Task { await open(active) }
    }

    func rename(_ id: UUID, to title: String) {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[index].title = name
        saveIndex()
    }

    func selectModel(_ model: AgentModel) async {
        guard let session, connected, !busy else { return }
        do {
            try await session.setModel(model)
            try await syncState(session)
            if activeID == nil { draftModel = currentModel; draftEffort = effort }
        } catch { warning = error.localizedDescription }
    }

    func selectEffort(_ level: String) async {
        guard let session, connected, !busy else { return }
        do {
            try await session.setEffort(level)
            try await syncState(session)
            if activeID == nil { draftEffort = effort }
        } catch { warning = error.localizedDescription }
    }

    func selectPermission(_ preset: String) async {
        guard let session, connected, !busy else { return }
        do {
            permission = try await session.setPermission(preset)
        } catch { warning = error.localizedDescription }
    }

    func send() async {
        guard canSend else { return }
        sending = true
        defer { sending = false }
        let original = draft
        let files = attachments
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let selected = currentModel
        let requestedEffort = effort
        let sessionPermission = permission
        warning = nil
        let prompt: AgentPrompt
        do { prompt = try makePrompt(text, files: files) }
        catch { warning = error.localizedDescription; return }

        if activeID == nil {
            let suggested = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? files.first?.lastPathComponent ?? "새 세션"
            let conversation = Conversation(id: UUID(), title: String(suggested.prefix(44)), directory: directory, mode: mode, updated: Date(), engine: engineID)
            conversations.append(conversation)
            backStack.append(nil)
            forwardStack = []
            activeID = conversation.id
            saveIndex()
            await open(conversation, permission: sessionPermission, loadHistory: false)
            guard connected, let session else { return }
            do {
                if let selected, selected.id != currentModel?.id {
                    try await session.setModel(selected)
                }
                if requestedEffort != effort {
                    try await session.setEffort(requestedEffort)
                }
                try await syncState(session)
            } catch { warning = error.localizedDescription; return }
        }

        guard let session else { return }
        busy = true
        draft = ""
        attachments = []
        do {
            if let stillBusy = try await session.send(prompt) { busy = stillBusy }
            if let index = conversations.firstIndex(where: { $0.id == activeID }) {
                conversations[index].updated = Date()
                saveIndex()
            }
        } catch {
            busy = false
            stopping = false
            // Restore the failed prompt, but keep anything the user typed or attached while it was in flight.
            draft = draft.isEmpty ? original : original + "\n" + draft
            attachments = files + attachments.filter { !files.contains($0) }
            warning = error.localizedDescription
        }
    }

    func stop() async {
        guard let session, busy, !stopping else { return }
        stopping = true
        do {
            if try await session.abort() {
                busy = false
                stopping = false
                dialogs = []
            }
        } catch {
            stopping = false
            if connected { warning = error.localizedDescription }
        }
    }

    func answer(_ dialog: EngineDialog, with answer: DialogAnswer) async {
        guard let session else { return }
        do {
            try await session.answer(dialog, with: answer)
            dialogs.removeAll { $0.id == dialog.id }
        } catch { warning = error.localizedDescription }
    }

    func refreshDirectory() {
        directoryQuery?.cancel()
        diffQuery?.cancel()
        let folder = directory
        branch = ""
        changes = []
        selectedChange = nil
        diff = ""
        projectFiles = []
        projectFileTotal = 0
        directoryQuery = Task {
            let git = URL(fileURLWithPath: "/usr/bin/git")
            async let ref = try? runLocal(git, ["rev-parse", "--abbrev-ref", "HEAD"], directory: folder)
            async let status = try? runLocal(git, ["status", "--porcelain=v1", "-z", "--untracked-files=normal"], directory: folder)
            let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
            let resolved = await (ref, status)
            guard !Task.isCancelled, folder == directory else { return }
            branch = resolved.0 ?? ""
            projectFileTotal = files.count
            projectFiles = Array(files.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }.prefix(150))
            var skipOriginalPath = false
            changes = (resolved.1 ?? "").split(separator: "\0").compactMap { record in
                if skipOriginalPath { skipOriginalPath = false; return nil }
                guard record.count > 3 else { return nil }
                let status = String(record.prefix(2))
                skipOriginalPath = status.contains("R") || status.contains("C")
                return Change(status: status, path: String(record.dropFirst(3)))
            }
        }
    }

    /// Why navigation is blocked right now; empty when it is allowed.
    var blockedReason: String {
        if stopping { return "응답을 중지하는 중입니다. 잠시 기다려 주세요." }
        if busy { return "응답이 끝나면 이동할 수 있습니다. 지금 멈추려면 ⌘.을 누르세요." }
        if opening || sending { return "\(engineName) 엔진과 연결하는 중입니다. 잠시 기다려 주세요." }
        return ""
    }

    /// Shows the reason a navigation action was refused, instead of ignoring the click silently.
    func explainBlock() {
        guard !canNavigate else { return }
        warning = blockedReason
    }

    func deleteConversation(_ id: UUID) {
        guard canNavigate else { explainBlock(); return }
        guard conversations.contains(where: { $0.id == id }) else { return }
        guard let conversation = conversations.first(where: { $0.id == id }) else { return }
        if activeID == id { activate(nil) }
        backStack.removeAll { $0 == id }
        forwardStack.removeAll { $0 == id }
        conversations.removeAll { $0.id == id }
        let owner = conversation.engine ?? "omo"
        adapters.first { $0.id == owner }?.deleteSession(sessionRequest(conversation), executableOverride: savedExecutable(owner))
        saveIndex()
    }

    func showDiff(_ change: Change) {
        selectedChange = change
        diff = ""
        diffQuery?.cancel()
        let folder = directory
        diffQuery = Task {
            let git = URL(fileURLWithPath: "/usr/bin/git")
            let arguments = change.status == "??"
                ? ["--no-pager", "diff", "--no-index", "--", "/dev/null", change.path]
                : ["--no-pager", "diff", "HEAD", "--", change.path]
            let text: String
            do { text = try await runLocal(git, arguments, directory: folder) }
            catch { text = error.localizedDescription }
            guard !Task.isCancelled, folder == directory else { return }
            diff = text
        }
    }

    func transcript() -> String {
        items.map { item in
            switch item.kind {
            case .user: return "사용자\n\n" + item.text
            case .assistant: return engineName + "\n\n" + item.text
            case .tool(let activity): return "\(activity.name)\n\n```\n\(activity.input)\n\(activity.output)\n```"
            case .notice: return item.text
            }
        }.joined(separator: "\n\n")
    }

    private func open(_ conversation: Conversation?, permission: String? = nil, loadHistory: Bool = true) async {
        close()
        opening = true
        contextUsage = nil
        providerAnswered = nil
        defer { opening = false }
        dialogs = []
        diagnostics = []
        streamingID = nil
        do {
            let requested = conversation.map { $0.engine ?? "omo" } ?? preferredEngineID
            guard adapters.contains(where: { $0.id == requested }) else {
                throw EngineError("이 대화를 만든 엔진을 지원하지 않습니다. \(requested)")
            }
            use(requested)
            let executable = try adapter.resolveExecutable(binaryOverride)
            let workingDirectory = conversation?.directory ?? directory
            guard Self.isDirectory(workingDirectory) else {
                throw EngineError("작업 폴더를 열 수 없습니다. \(workingDirectory.path)")
            }
            let pipe = try adapter.connect(SessionOptions(executable: executable, directory: workingDirectory,
                                                          session: conversation.map(sessionRequest), permission: permission ?? self.permission))
            session = pipe
            pipe.onEvent = { [weak self] event in self?.handle(event) }
            pipe.onDiagnostic = { [weak self] message in
                guard let self else { return }
                self.diagnostics.append(String(message.prefix(4000)))
                if self.diagnostics.count > 150 { self.diagnostics.removeFirst() }
            }
            pipe.onExit = { [weak self] status in
                guard let self else { return }
                self.connected = false
                self.busy = false
                self.stopping = false
                self.dialogs = []
                self.warning = "\(self.engineName) 연결이 종료되었습니다 (\(status))."
            }
            async let available = pipe.models()
            async let info = pipe.version()
            try await syncState(pipe)
            models = try await available
            if let conversation, loadHistory {
                items = try await pipe.history()
                activeID = conversation.id
            } else if conversation == nil, let draftModel, models.contains(where: { $0.id == draftModel.id }) {
                try await pipe.setModel(draftModel)
                if let draftEffort { try await pipe.setEffort(draftEffort) }
                try await syncState(pipe)
            }
            version = (try? await info) ?? adapter.fallbackVersion
            connected = true
            if let reference = pipe.reference, let index = conversations.firstIndex(where: { $0.id == conversation?.id }) {
                conversations[index].reference = reference
                saveIndex()
            }
            await refreshContextUsage()
            if currentModel == nil { warning = "\(engineName)에서 사용할 모델을 찾지 못했습니다. 모델 연결을 확인하세요." }
        } catch {
            close()
            warning = diagnostics.last ?? error.localizedDescription
        }
    }

    func refreshContextUsage() async {
        guard let pipe = session else { return }
        let usage = await pipe.contextUsage()
        guard pipe === session else { return }
        contextUsage = usage
    }

    private func syncState(_ session: any AgentSession) async throws {
        let state = try await session.state()
        currentModel = state.model
        effort = state.effort
        permission = state.permission ?? permission
    }

    private func handle(_ event: AgentEvent) {
        switch event {
        case .turnStarted:
            busy = true
        case .retrying:
            warning = nil
        case .idle:
            busy = false
            stopping = false
            dialogs = []
            streamingID = nil
            refreshDirectory()
            Task { await refreshContextUsage() }
        case .modelChanged(let model, let level):
            if let model {
                if currentModel?.id != model.id { providerAnswered = nil }
                currentModel = model
            }
            if let level { effort = level }
        case .effortChanged(let level):
            effort = level
        case .assistantStarted:
            // Each assistant message can contain text before a separate tool call.
            streamingID = nil
        case .textDelta(let text):
            if let index = items.firstIndex(where: { $0.id == streamingID }) { items[index].text += text }
            else {
                let item = TranscriptItem(kind: .assistant, text: text)
                items.append(item)
                streamingID = item.id
            }
        case .userMessage(let body):
            items.append(TranscriptItem(kind: .user, text: body))
        case .assistantMessage(let body, let failure):
            finishAssistant(body, failure: failure)
        case .tool(let update):
            apply(update)
        case .dialog(let dialog):
            dialogs.append(dialog)
        case .dialogResolved(let id):
            dialogs.removeAll { $0.id == id }
        case .errorNotice(let message):
            diagnostics.append(String(message.prefix(4000)))
        }
    }

    private func finishAssistant(_ body: String, failure: AgentFailure?) {
        if let index = items.firstIndex(where: { $0.id == streamingID }) {
            if !body.isEmpty { items[index].text = body }
        } else if !body.isEmpty { items.append(TranscriptItem(kind: .assistant, text: body)) }
        if let failure {
            providerAnswered = false
            diagnostics.append(String(failure.message.prefix(4000)))
            if let endpoint = currentModel?.localEndpoint, failure.isNetwork {
                warning = "모델 제공자 \(endpoint)에 연결할 수 없습니다."
            } else { warning = failure.message }
        } else if !body.isEmpty {
            providerAnswered = true
            warning = nil
        }
        streamingID = nil
    }

    private func apply(_ update: ToolUpdate) {
        var activity = activities.first { $0.id == update.id }
            ?? ToolActivity(id: update.id, name: update.name, input: update.input)
        if let output = update.output { activity.output = output }
        if update.finished {
            activity.done = true
            activity.failed = update.failed
        }
        if let index = items.firstIndex(where: { if case .tool(let tool) = $0.kind { tool.id == update.id } else { false } }) {
            items[index].kind = .tool(activity)
        } else { items.append(TranscriptItem(kind: .tool(activity))) }
    }

    private func makePrompt(_ text: String, files: [URL]) throws -> AgentPrompt {
        var images: [PromptImage] = []
        var blocks: [String] = []
        var total = 0
        for file in files {
            let size = try file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard size.isRegularFile == true, let length = size.fileSize else { throw EngineError("일반 파일만 첨부할 수 있습니다.") }
            let mime = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? ""
            if ["image/png", "image/jpeg", "image/gif", "image/webp"].contains(mime) {
                guard currentModel?.supportsImages == true else { throw EngineError("현재 모델은 이미지 첨부를 지원하지 않습니다.") }
                total += length
                guard total <= 12 * 1024 * 1024 else { throw EngineError("이미지 첨부는 전체 12 MB까지 지원합니다.") }
                images.append(PromptImage(data: try Data(contentsOf: file), mimeType: mime))
            } else {
                guard length <= 256 * 1024,
                      let body = try? String(contentsOf: file, encoding: .utf8) else {
                    throw EngineError("이미지 또는 256 KB 이하 UTF-8 텍스트 파일을 첨부하세요. (\(file.lastPathComponent))")
                }
                blocks.append("첨부 파일: \(file.lastPathComponent)\n\(body)")
            }
        }
        let parts = ([text] + blocks).filter { !$0.isEmpty }
        let content = parts.joined(separator: "\n\n")
        guard content.utf16.count <= 1_000_000 else { throw EngineError("메시지와 텍스트 첨부의 총 길이가 너무 깁니다.") }
        return AgentPrompt(message: parts.isEmpty ? "첨부한 이미지를 확인해줘." : content, images: images)
    }

    private func saveIndex() {
        do {
            let data = try JSONEncoder().encode(conversations)
            try data.write(to: storage.appending(path: "conversations.json"), options: .atomic)
        } catch { issue = error.localizedDescription }
    }
}
