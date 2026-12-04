import AppKit
import Observation
import UniformTypeIdentifiers

struct OmoModel: Identifiable, Equatable {
    let modelID: String
    let provider: String
    let name: String
    let supportsImages: Bool
    let localEndpoint: String?
    let levels: [String]

    var id: String { "\(provider)/\(modelID)" }

    init?(_ object: JSONObject?) {
        guard let object, let modelID = object["id"] as? String, let provider = object["provider"] as? String else { return nil }
        self.modelID = modelID
        self.provider = provider
        let url = (object["baseUrl"] as? String).flatMap(URL.init(string:))
        if let url, let host = url.host, ["127.0.0.1", "localhost", "::1", "[::1]"].contains(host) {
            self.localEndpoint = url.port.map { "\(host):\($0)" } ?? host
        } else {
            self.localEndpoint = nil
        }
        self.name = object["name"] as? String ?? modelID
        self.supportsImages = (object["input"] as? [String])?.contains("image") == true
        self.levels = object["supportedThinkingLevels"] as? [String]
            ?? ((object["reasoning"] as? Bool == true) ? ["off", "minimal", "low", "medium", "high"] : ["off"])
    }
}

enum WorkspaceMode: String, Codable { case chat, code }

struct Conversation: Identifiable, Codable, Equatable {
    let id: UUID
    var title: String
    let directory: URL
    let mode: WorkspaceMode
    var updated: Date
}

struct ToolActivity: Equatable {
    let id: String
    var name: String
    var input: String
    var output = ""
    var done = false
    var failed = false
}

struct TranscriptItem: Identifiable, Equatable {
    enum Kind: Equatable { case user, assistant, tool(ToolActivity), notice }
    let id = UUID()
    var kind: Kind
    var text = ""
}

struct EngineDialog: Identifiable {
    let id: String
    let method: String
    let title: String
    let message: String
    let options: [String]
    let prefill: String
    let placeholder: String
    let secret: Bool
}

struct ContextUsage: Equatable {
    let tokens: Int
    let window: Int
    let percent: Double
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
    var models: [OmoModel] = []
    var currentModel: OmoModel?
    var providerAnswered: Bool?
    var effort = "off"
    var permission = "auto"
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
    var binaryOverride: String
    private(set) var backStack: [UUID?] = []
    private(set) var forwardStack: [UUID?] = []

    private let storage: URL
    private var rpc: RPC?
    private var streamingID: UUID?
    private var directoryQuery: Task<Void, Never>?
    private var diffQuery: Task<Void, Never>?
    private var draftModel: OmoModel?
    private var draftEffort: String?

    init(storage: URL? = nil) {
        self.storage = storage ?? URL.applicationSupportDirectory.appending(path: "OmO Desktop", directoryHint: .isDirectory)
        let defaultDirectory = self.storage.appending(path: "Workspace", directoryHint: .isDirectory)
        let saved = UserDefaults.standard.string(forKey: "workspaceDirectory").map { URL(fileURLWithPath: $0) }
        directory = storage == nil ? (saved.flatMap { Self.isDirectory($0) ? $0 : nil } ?? defaultDirectory) : defaultDirectory
        binaryOverride = storage == nil ? (UserDefaults.standard.string(forKey: "omoExecutable") ?? "") : ""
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
    var executablePath: String { (try? EngineLocation.resolve(binaryOverride).path) ?? "연결되지 않음" }
    var hasChosenDirectory: Bool { directory != storage.appending(path: "Workspace", directoryHint: .isDirectory) }

    static func isDirectory(_ url: URL) -> Bool {
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) && directory.boolValue
    }

    func start() async {
        guard rpc == nil, !opening else { return }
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
        UserDefaults.standard.set(path, forKey: "omoExecutable")
        await reconnect()
    }

    func close() {
        rpc?.close()
        rpc = nil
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
        UserDefaults.standard.set(directory.path, forKey: "workspaceDirectory")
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

    func selectModel(_ model: OmoModel) async {
        guard let rpc, connected, !busy else { return }
        do {
            _ = try await rpc.request("set_model", ["provider": model.provider, "modelId": model.modelID, "scope": "session"])
            try await syncState(rpc)
            if activeID == nil { draftModel = currentModel; draftEffort = effort }
        } catch { warning = error.localizedDescription }
    }

    func selectEffort(_ level: String) async {
        guard let rpc, connected, !busy else { return }
        do {
            _ = try await rpc.request("set_thinking_level", ["level": level])
            try await syncState(rpc)
            if activeID == nil { draftEffort = effort }
        } catch { warning = error.localizedDescription }
    }

    func selectPermission(_ preset: String) async {
        guard let rpc, connected, !busy else { return }
        do {
            let result = try await rpc.request("set_permission_preset", ["permissionPreset": preset])
            permission = result["permissionPreset"] as? String ?? preset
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
        let command: JSONObject
        do { command = try makePrompt(text, files: files) }
        catch { warning = error.localizedDescription; return }

        if activeID == nil {
            let suggested = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? files.first?.lastPathComponent ?? "새 세션"
            let conversation = Conversation(id: UUID(), title: String(suggested.prefix(44)), directory: directory, mode: mode, updated: Date())
            conversations.append(conversation)
            backStack.append(nil)
            forwardStack = []
            activeID = conversation.id
            saveIndex()
            await open(conversation, permission: sessionPermission, loadHistory: false)
            guard connected, let rpc else { return }
            do {
                if let selected, selected.id != currentModel?.id {
                    _ = try await rpc.request("set_model", ["provider": selected.provider, "modelId": selected.modelID, "scope": "session"])
                }
                if requestedEffort != effort {
                    _ = try await rpc.request("set_thinking_level", ["level": requestedEffort])
                }
                try await syncState(rpc)
            } catch { warning = error.localizedDescription; return }
        }

        guard let rpc else { return }
        busy = true
        draft = ""
        attachments = []
        do {
            let response = try await rpc.request("prompt", command, timeout: .seconds(120))
            if response["disposition"] as? String == "handled",
               let state = try? await rpc.request("get_state") {
                busy = state["isStreaming"] as? Bool ?? false
            }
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
        guard let rpc, busy, !stopping else { return }
        stopping = true
        do {
            let status = try await rpc.request("abort", ["awaitIdle": true, "clearQueue": true], timeout: .seconds(30))
            if status["idle"] as? Bool == true {
                busy = false
                stopping = false
                dialogs = []
            }
        } catch {
            stopping = false
            if connected { warning = error.localizedDescription }
        }
    }

    func answer(_ dialog: EngineDialog, with value: String? = nil, confirmed: Bool? = nil) async {
        guard let rpc else { return }
        var payload: JSONObject = ["uiRequestId": dialog.id]
        if let confirmed { payload["confirmed"] = confirmed }
        else if let value {
            if dialog.method == "question" { payload["answers"] = [:] as JSONObject; payload["comment"] = value }
            else { payload["value"] = value; if dialog.secret { payload["secret"] = true } }
        } else { payload["cancelled"] = true }
        do {
            _ = try await rpc.request("extension_ui_response", payload, timeout: .seconds(8))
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
        if opening || sending { return "OmO 엔진과 연결하는 중입니다. 잠시 기다려 주세요." }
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
        if activeID == id { activate(nil) }
        backStack.removeAll { $0 == id }
        forwardStack.removeAll { $0 == id }
        conversations.removeAll { $0.id == id }
        try? FileManager.default.removeItem(at: storage.appending(path: "Sessions/\(id.uuidString).jsonl"))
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
            case .assistant: return "OmO\n\n" + item.text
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
            let exe = try EngineLocation.resolve(binaryOverride)
            let workingDirectory = conversation?.directory ?? directory
            guard Self.isDirectory(workingDirectory) else {
                throw EngineError("작업 폴더를 열 수 없습니다. \(workingDirectory.path)")
            }
            let session = conversation.map { storage.appending(path: "Sessions/\($0.id.uuidString).jsonl") }
            let pipe = try RPC(executable: exe, directory: workingDirectory, session: session, permission: permission ?? self.permission)
            rpc = pipe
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
                self.warning = "OmO 연결이 종료되었습니다 (\(status))."
            }
            async let available = pipe.request("get_available_models")
            async let info = runLocal(exe, ["--version"], directory: workingDirectory)
            try await syncState(pipe)
            models = (try await available)["models"].flatMap { $0 as? [JSONObject] }?.compactMap { OmoModel($0) } ?? []
            if let conversation, loadHistory {
                let history = try await pipe.request("get_messages")
                items = restore(history["messages"] as? [JSONObject] ?? [])
                activeID = conversation.id
            } else if conversation == nil, let draftModel, models.contains(where: { $0.id == draftModel.id }) {
                _ = try await pipe.request("set_model", ["provider": draftModel.provider, "modelId": draftModel.modelID, "scope": "session"])
                if let draftEffort { _ = try await pipe.request("set_thinking_level", ["level": draftEffort]) }
                try await syncState(pipe)
            }
            version = (try? await info) ?? "OmO Native"
            connected = true
            await refreshContextUsage()
            if currentModel == nil { warning = "OmO에서 사용할 모델을 찾지 못했습니다. 모델 연결을 확인하세요." }
        } catch {
            close()
            warning = diagnostics.last ?? error.localizedDescription
        }
    }

    func refreshContextUsage() async {
        guard let pipe = rpc else { return }
        let stats = try? await pipe.request("get_session_stats")
        guard pipe === rpc else { return }
        let usage = stats?["contextUsage"] as? JSONObject
        if let tokens = (usage?["tokens"] as? NSNumber)?.intValue, tokens > 0,
           let window = (usage?["contextWindow"] as? NSNumber)?.intValue, window > 0 {
            let percent = (usage?["percent"] as? NSNumber)?.doubleValue ?? Double(tokens) / Double(window) * 100
            contextUsage = ContextUsage(tokens: tokens, window: window, percent: percent)
        } else {
            contextUsage = nil
        }
    }

    private func syncState(_ pipe: RPC) async throws {
        let state = try await pipe.request("get_state")
        currentModel = OmoModel(state["model"] as? JSONObject)
        effort = state["thinkingLevel"] as? String ?? "off"
        permission = state["permissionPreset"] as? String ?? permission
    }

    private func handle(_ event: JSONObject) {
        switch event["type"] as? String {
        case "agent_start":
            busy = true
        case "agent_end":
            if event["willRetry"] as? Bool == true { warning = nil }
        case "agent_idle", "agent_settled":
            busy = false
            stopping = false
            dialogs = []
            streamingID = nil
            refreshDirectory()
            Task { await refreshContextUsage() }
        case "model_changed":
            if let model = OmoModel(event["model"] as? JSONObject) {
                if currentModel?.id != model.id { providerAnswered = nil }
                currentModel = model
            }
            if let level = event["thinkingLevel"] as? String { effort = level }
        case "thinking_level_changed":
            if let level = event["level"] as? String { effort = level }
        case "message_start":
            // Each assistant message can contain text before a separate tool call.
            if (event["message"] as? JSONObject)?["role"] as? String == "assistant" { streamingID = nil }
        case "message_update":
            guard let delta = event["assistantMessageEvent"] as? JSONObject,
                  delta["type"] as? String == "text_delta", let text = delta["delta"] as? String else { return }
            if let index = items.firstIndex(where: { $0.id == streamingID }) { items[index].text += text }
            else {
                let item = TranscriptItem(kind: .assistant, text: text)
                items.append(item)
                streamingID = item.id
            }
        case "message_end":
            guard let message = event["message"] as? JSONObject else { return }
            let body = Self.content(message["content"])
            switch message["role"] as? String {
            case "user":
                items.append(TranscriptItem(kind: .user, text: body))
            case "assistant":
                if let index = items.firstIndex(where: { $0.id == streamingID }) {
                    if !body.isEmpty { items[index].text = body }
                } else if !body.isEmpty { items.append(TranscriptItem(kind: .assistant, text: body)) }
                if let error = message["errorMessage"] as? String, message["stopReason"] as? String != "aborted" {
                    providerAnswered = false
                    diagnostics.append(String(error.prefix(4000)))
                    let category = (message["providerDiagnostic"] as? JSONObject)?["category"] as? String
                    if let endpoint = currentModel?.localEndpoint, category == "network" || error == "Connection error." {
                        warning = "모델 제공자 \(endpoint)에 연결할 수 없습니다."
                    } else { warning = error }
                } else if !body.isEmpty {
                    providerAnswered = true
                    warning = nil
                }
                streamingID = nil
            default: break
            }
        case "tool_execution_start", "tool_execution_update", "tool_execution_end":
            handleTool(event)
        case "extension_ui_request":
            recordDialog(event)
        case "question_resolved", "ui_request_settled":
            if let id = (event["uiRequestId"] ?? event["id"]) as? String { dialogs.removeAll { $0.id == id } }
        default: break
        }
    }

    private func handleTool(_ event: JSONObject) {
        guard let id = event["toolCallId"] as? String else { return }
        var activity = activities.first { $0.id == id }
            ?? ToolActivity(id: id, name: event["toolName"] as? String ?? "도구", input: Self.toolInput(event["args"]))
        if let partial = (event["result"] ?? event["partialResult"]) as? JSONObject {
            activity.output = Self.content(partial["content"])
        }
        if event["type"] as? String == "tool_execution_end" {
            activity.done = true
            activity.failed = event["isError"] as? Bool ?? false
        }
        if let index = items.firstIndex(where: { if case .tool(let tool) = $0.kind { tool.id == id } else { false } }) {
            items[index].kind = .tool(activity)
        } else { items.append(TranscriptItem(kind: .tool(activity))) }
    }

    private func recordDialog(_ event: JSONObject) {
        guard let method = event["method"] as? String else { return }
        if method == "notify", event["notifyType"] as? String == "error",
           let message = event["message"] as? String {
            diagnostics.append(String(message.prefix(4000)))
        }
        guard ["select", "confirm", "input", "editor", "question"].contains(method),
              let id = event["id"] as? String else { return }
        let title = event["title"] as? String ?? "OmO"
        let questions = (event["questions"] as? [JSONObject] ?? []).compactMap { question -> String? in
            guard let text = question["question"] as? String else { return nil }
            let options = (question["options"] as? [JSONObject] ?? []).compactMap { $0["label"] as? String }
            return options.isEmpty ? text : text + "\n" + options.joined(separator: " · ")
        }
        let message = ([event["message"] as? String ?? event["prompt"] as? String].compactMap { $0 } + questions)
            .joined(separator: "\n\n")
        dialogs.append(EngineDialog(id: id, method: method, title: title, message: message,
                                    options: event["options"] as? [String] ?? [],
                                    prefill: event["prefill"] as? String ?? "",
                                    placeholder: event["placeholder"] as? String ?? "응답",
                                    secret: event["secret"] as? Bool ?? false))
    }

    private func restore(_ messages: [JSONObject]) -> [TranscriptItem] {
        var history: [TranscriptItem] = []
        for message in messages {
            let text = Self.content(message["content"])
            switch message["role"] as? String {
            case "user": history.append(TranscriptItem(kind: .user, text: text))
            case "assistant":
                if !text.isEmpty { history.append(TranscriptItem(kind: .assistant, text: text)) }
                for call in (message["content"] as? [JSONObject] ?? []) where call["type"] as? String == "toolCall" {
                    guard let id = call["id"] as? String else { continue }
                    let activity = ToolActivity(id: id, name: call["name"] as? String ?? "도구", input: Self.toolInput(call["arguments"]), done: true)
                    history.append(TranscriptItem(kind: .tool(activity)))
                }
            case "toolResult":
                guard let id = message["toolCallId"] as? String,
                      let index = history.lastIndex(where: { if case .tool(let tool) = $0.kind { tool.id == id } else { false } }),
                      case .tool(var activity) = history[index].kind else { continue }
                activity.output = text
                activity.failed = message["isError"] as? Bool ?? false
                history[index].kind = .tool(activity)
            default: break
            }
        }
        return history
    }

    private static func content(_ value: Any?) -> String {
        if let text = value as? String { return text }
        return (value as? [JSONObject] ?? []).compactMap {
            $0["type"] as? String == "text" ? $0["text"] as? String : nil
        }.joined(separator: "\n\n")
    }

    private static func toolInput(_ value: Any?) -> String {
        guard let value = value as? JSONObject else { return "" }
        if let command = value["command"] as? String { return command }
        if let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]) {
            return String(decoding: data, as: UTF8.self)
        }
        return ""
    }

    private func makePrompt(_ text: String, files: [URL]) throws -> JSONObject {
        var images: [JSONObject] = []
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
                images.append(["type": "image", "data": try Data(contentsOf: file).base64EncodedString(), "mimeType": mime])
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
        var result: JSONObject = ["message": parts.isEmpty ? "첨부한 이미지를 확인해줘." : content]
        if !images.isEmpty { result["images"] = images }
        return result
    }

    private func saveIndex() {
        do {
            let data = try JSONEncoder().encode(conversations)
            try data.write(to: storage.appending(path: "conversations.json"), options: .atomic)
        } catch { issue = error.localizedDescription }
    }
}
