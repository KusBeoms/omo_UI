import AgentKit
import AppKit
import SwiftUI

enum DesktopPanel: String, CaseIterable {
    case changes = "변경 사항"
    case browser = "브라우저"
    case files = "파일"
    case terminal = "명령 출력"
    case chat = "사이드 채팅"
    case tasks = "도구 실행 기록"

    var icon: String {
        switch self {
        case .changes: "d18d6"
        case .browser: "c591f"
        case .files: "a3e4e"
        case .terminal: "94507"
        case .chat: "757cd"
        case .tasks: "93165"
        }
    }
}

enum SettingsPage: String, CaseIterable {
    case account = "계정"
    case models = "모델 연결"
    case appearance = "표시"
    case workspace = "워크스페이스"
    case features = "기능"
    case notifications = "알림"
    case privacy = "개인정보보호"
    case plugins = "플러그인"
    case code = "Code"
    case desktop = "데스크톱 앱"

    var icon: String {
        switch self {
        case .account: "08b57"
        case .models: "da7cb"
        case .appearance: "7a26a"
        case .workspace: "fac94"
        case .features: "6fbca"
        case .notifications: "2b24f"
        case .privacy: "71e49"
        case .plugins: "02219"
        case .code: "33e59"
        case .desktop: "9dee5"
        }
    }
}

/// One row in the ⌘K results: either a whole conversation or a message in the open one.
enum SearchHit: Identifiable {
    case conversation(Conversation)
    case message(TranscriptItem)

    var id: String {
        switch self {
        case .conversation(let conversation): "conversation-\(conversation.id)"
        case .message(let item): "message-\(item.id)"
        }
    }
}

struct DesktopView: View {
    @Bindable var store: Workspace
    @AppStorage("sidebarVisible") private var sidebar = false
    @AppStorage("showOmOLog") private var showLog = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var settings: SettingsPage?
    @State private var modelMenu: ComposerMenu?
    @State private var modelMenuEntered = false
    @State private var search = false
    @State private var query = ""
    @State private var searchIndex = 0
    @State private var renaming = false
    @State private var renameTarget: UUID?
    @State private var newTitle = ""
    @State private var deleteTarget: UUID?
    @State private var environment = false
    @State private var contextExpanded = true
    @State private var hoveredSession: UUID?
    @State private var tools = false
    @State private var panel: DesktopPanel?
    @State private var device = false
    @State private var collapseRecent = false
    @State private var trafficLightTrailingEdge: CGFloat = 0

    private var navigationInset: CGFloat {
        trafficLightTrailingEdge > 0 ? trafficLightTrailingEdge + z(8) : 0
    }

    var body: some View {
        GeometryReader { layout in
            let sidebarWidth = sidebar ? max(min(z(226.5), layout.size.width * 0.30), navigationInset + z(138)) : 0
            HStack(spacing: 0) {
                if sidebar {
                    sidebarView.frame(width: sidebarWidth)
                        .transition(reduceMotion ? .identity : .move(edge: .leading))
                }
                VStack(spacing: 0) {
                    if store.active != nil { conversationBar }
                    HStack(spacing: 0) {
                        if store.active != nil { conversation }
                        else { home(width: layout.size.width - sidebarWidth) }
                        if store.active != nil {
                            if tools {
                                panelBody.frame(width: min(z(415), max(z(220), layout.size.width * 0.405)))
                            } else if environment {
                                environmentBody.frame(width: min(z(252), layout.size.width * 0.32))
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .overlay(alignment: .bottomTrailing) {
                if let warning = store.warning {
                    ToastView(
                        message: warning,
                        showLog: { settings = .models; showLog = true },
                        reconnect: store.connected ? nil : { Task { await store.reconnect() } },
                        dismiss: { store.warning = nil }
                    )
                    .padding(z(12))
                    .padding(.bottom, store.active == nil ? 0 : z(68))
                    .transition(.offset(y: z(7)).combined(with: .opacity))
                }
            }
            .overlay {
                if let settings {
                    SettingsView(store: store, initialPage: settings) { self.settings = nil }
                        .transition(.offset(y: z(6)).combined(with: .opacity))
                }
                if search { searchLayer }
            }
        }
        .overlayPreferenceValue(ModelButtonAnchor.self) { anchor in
            if modelMenu != nil, settings == nil, !search, let anchor {
                modelMenuLayer(anchor)
            }
        }
        .onChange(of: store.activeID) { _, _ in modelMenu = nil }
        .onChange(of: settings) { _, _ in modelMenu = nil }
        .onChange(of: search) { _, _ in modelMenu = nil }
        .onChange(of: tools) { _, _ in modelMenu = nil }
        .onChange(of: panel) { _, _ in modelMenu = nil }
        .background(Palette.background)
        .background(AppWindow(trafficLightTrailingEdge: $trafficLightTrailingEdge, zoom: UIScale.shared.value))
        .foregroundStyle(Palette.primary)
        .font(.system(size: z(13)))
        .preferredColorScheme(.dark)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.23), value: settings)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.27), value: store.warning != nil)
        .task { await store.start() }
        .onReceive(NotificationCenter.default.publisher(for: .showOmOSettings)) { _ in settings = .models }
        .onReceive(NotificationCenter.default.publisher(for: .showOmOSearch)) { _ in showSearch() }
        .onReceive(NotificationCenter.default.publisher(for: .renameOmOConversation)) { _ in beginRename(store.activeID) }
        .alert("대화 이름 바꾸기", isPresented: $renaming) {
            TextField("대화 이름", text: $newTitle)
            Button("저장") { if let id = renameTarget { store.rename(id, to: newTitle) } }
            Button("취소", role: .cancel) {}
        }
        .alert("대화를 삭제할까요?", isPresented: Binding(
            get: { deleteTarget != nil },
            set: { if !$0 { deleteTarget = nil } }
        )) {
            Button("삭제", role: .destructive) { if let id = deleteTarget { store.deleteConversation(id) } }
            Button("취소", role: .cancel) {}
        } message: {
            Text("이 Mac에 저장된 대화 기록이 삭제됩니다. 되돌릴 수 없습니다.")
        }
    }

    private func modelMenuLayer(_ anchor: Anchor<CGRect>) -> some View {
        let home = store.active == nil
        let visible = modelMenuEntered || reduceMotion
        return GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                Color.clear.contentShape(Rectangle()).onTapGesture { modelMenu = nil }
                if modelMenu?.kind == .engine {
                    EnginePicker(
                        engines: store.adapters, current: store.engineID, opensNewConversation: store.activeID != nil,
                        button: proxy[anchor], bounds: proxy.size,
                        select: { id in modelMenu = nil; store.selectEngine(id) }
                    )
                } else {
                    ModelPicker(
                        models: store.models, current: store.currentModel, effort: store.effort, busy: store.busy,
                        button: proxy[anchor], bounds: proxy.size,
                        selectModel: { model in modelMenu = nil; Task { await store.selectModel(model) } },
                        selectEffort: { level in modelMenu = nil; Task { await store.selectEffort(level) } },
                        openSettings: { modelMenu = nil; settings = .models }
                    )
                    .opacity(visible ? 1 : home ? 0.2 : 0.28)
                    .animation(reduceMotion ? nil : home ? .easeOut(duration: 0.18) : .easeInOut(duration: 0.20), value: modelMenuEntered)
                    .offset(y: visible ? 0 : z(4))
                    .animation(reduceMotion ? nil : home ? .easeOut(duration: 0.19) : .easeInOut(duration: 0.21), value: modelMenuEntered)
                }
                Button("메뉴 닫기") { modelMenu = nil }
                    .keyboardShortcut(.cancelAction)
                    .opacity(0)
                    .allowsHitTesting(false)
            }
        }
        .onAppear { modelMenuEntered = true }
        .onDisappear { modelMenuEntered = false }
    }

    private func home(width: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            TitleBarArea().frame(height: z(34))
            VStack(spacing: z(32.5)) {
                HStack(spacing: z(7.5)) {
                    Glyph("08f95")
                    Text(store.mode == .code ? "어떤 코드를 작업할까요?" : "무엇을 작업할까요?")
                        .korean(24)
                        .lineLimit(1)
                }
                .frame(height: z(28.5))
                if !store.connected && !store.opening { connectCard }
                ComposerView(store: store, home: true, chooseFolder: chooseFolder, openMenu: $modelMenu)
                if store.connected && store.draft.isEmpty { suggestions }
            }
            .frame(maxWidth: z(516))
            .padding(.horizontal, z(22))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .offset(x: sidebar ? -min(z(28), max(0, (width - z(516)) / 2 - z(14))) : 0)
            if !sidebar {
                HStack(spacing: z(6)) {
                    navControls
                    quickActions(newChat: false)
                }
                .padding(.leading, z(8.5))
                .padding(.top, z(5))
            }
        }
    }

    /// Shown when no engine is attached: says what is missing and offers the two ways out.
    private var connectCard: some View {
        VStack(alignment: .leading, spacing: z(7)) {
            Text("\(store.engineName) 엔진에 연결되지 않았습니다").korean(12)
            Text("\(store.engineExecutableName)가 설치되어 있는지 확인하고, 모델 제공자 인증을 마쳤다면 다시 연결해 보세요.")
                .korean(10).foregroundStyle(Palette.secondary)
            if let issue = store.issue {
                Text(issue).korean(9.5).foregroundStyle(.orange).textSelection(.enabled)
            }
            HStack(spacing: z(6)) {
                chip("모델 연결 설정") { settings = .models }
                chip("다시 연결") { Task { await store.reconnect() } }
            }
        }
        .padding(z(10))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: z(9)))
        .overlay { RoundedRectangle(cornerRadius: z(9)).strokeBorder(Palette.border, lineWidth: 0.6).allowsHitTesting(false) }
    }

    /// Starter prompts for an empty composer. Tapping one fills the composer; it does not send.
    private var suggestions: some View {
        let prompts = store.mode == .code
            ? ["이 프로젝트 구조를 설명해줘", "테스트가 부족한 부분을 찾아줘", "README 초안을 작성해줘"]
            : ["이 내용을 세 줄로 요약해줘", "아이디어를 다섯 가지 제안해줘", "이 문장을 자연스럽게 고쳐줘"]
        return HStack(spacing: z(6)) {
            ForEach(prompts, id: \.self) { prompt in
                chip(prompt) { store.draft = prompt }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func chip(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).korean(10).lineLimit(1).padding(.horizontal, z(9)).frame(height: z(24))
        }
        .buttonStyle(HoverButton(radius: 12))
        .overlay { Capsule().strokeBorder(Palette.border, lineWidth: 0.5).allowsHitTesting(false) }
    }

    private var sidebarView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                navControls
                Spacer(minLength: z(2))
                HStack(spacing: 0) {
                    icon("e56fa", title: "Chat", width: 27, selected: store.mode == .chat) { switchMode(.chat) }
                    icon("33e59", title: "Code", width: 27, selected: store.mode == .code) { switchMode(.code) }
                }
                .background(Palette.raised, in: RoundedRectangle(cornerRadius: z(7)))
            }
            .frame(height: z(34))
            .padding(.horizontal, z(7))
            .background(TitleBarArea())
            sidebarRow("7eeab", "새로 만들기", help: store.canNavigate ? "새 대화 (⌘N)" : store.blockedReason, dimmed: true) { store.newConversation() }
            sidebarRow("6058e", "검색", help: "대화 검색 (⌘K)") { showSearch() }
            sidebarRow("41079", "프로젝트", help: store.canNavigate ? "프로젝트 또는 폴더 선택 (⌘O)" : store.blockedReason, dimmed: true) { chooseFolder() }
            if store.mode == .code {
                sidebarRow("02219", "플러그인", help: "플러그인 설정") { settings = .plugins }
            } else {
                sidebarRow("5cf59", "모델 연결", help: "모델 연결 설정 (⌘,)") { settings = .models }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Button {
                        collapseRecent.toggle()
                    } label: {
                        HStack(spacing: z(5)) {
                            Text(store.mode == .code ? "로컬 작업 공간" : "최근 항목").korean(9)
                            Glyph("2081a").rotationEffect(.degrees(collapseRecent ? -90 : 0))
                            Spacer()
                        }
                        .foregroundStyle(Palette.secondary)
                        .padding(.leading, z(7))
                        .frame(height: z(28))
                    }
                    .buttonStyle(HoverButton())
                    if !collapseRecent {
                        let list = store.sorted.filter { $0.mode == store.mode }
                        if list.isEmpty {
                            Text(store.mode == .code ? "아직 작업한 기록이 없습니다." : "아직 대화가 없습니다.")
                                .korean(9.5).foregroundStyle(Palette.muted)
                                .padding(.leading, z(7))
                                .padding(.top, z(4))
                        }
                        ForEach(sessionGroups(list), id: \.title) { group in
                            Text(group.title)
                                .korean(8.5).foregroundStyle(Palette.muted)
                                .padding(.leading, z(7))
                                .padding(.top, z(8))
                                .padding(.bottom, z(2))
                            ForEach(group.sessions) { session in
                                sessionRow(session)
                            }
                        }
                    }
                }
                .padding(.horizontal, z(6))
                .padding(.top, z(9))
            }
            Rule()
            HStack {
                Button { settings = .account } label: {
                    HStack(spacing: z(5)) {
                        Text(String(NSFullUserName().prefix(1)).uppercased())
                            .font(.system(size: z(8), weight: .semibold))
                            .frame(width: z(16), height: z(16))
                            .background(Palette.selected, in: Circle())
                        Text(NSFullUserName().isEmpty ? NSUserName() : NSFullUserName()).korean(9).lineLimit(1)
                        Glyph("2081a")
                    }
                    .padding(.horizontal, z(6))
                    .frame(height: z(26))
                    .foregroundStyle(Palette.secondary)
                }
                .buttonStyle(HoverButton())
                .help("이 Mac 계정 정보")
                Spacer(minLength: z(4))
                icon("cdd7c", title: "로컬 장치", width: 25) { settings = .workspace }
            }
            .padding(.horizontal, z(6))
            .frame(height: z(34))
        }
        .background(Palette.sidebar)
        .overlay(alignment: .trailing) { Rectangle().fill(Palette.line).frame(width: z(0.5)) }
    }

    private func sidebarRow(_ asset: String, _ title: String, help: String, dimmed: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: z(7.5)) {
                Glyph(asset)
                Text(title).korean()
                Spacer()
            }
            .padding(.horizontal, z(7.5))
            .frame(height: z(27))
        }
        .buttonStyle(HoverButton())
        .opacity(dimmed && !store.canNavigate ? 0.45 : 1)
        .padding(.horizontal, z(6))
        .help(help)
    }

    private func sessionRow(_ session: Conversation) -> some View {
        let hovered = hoveredSession == session.id
        return Button {
            store.navigate(session.id)
        } label: {
            HStack {
                Text(session.title).korean().lineLimit(1)
                Spacer()
            }
            .padding(.leading, z(7))
            .padding(.trailing, hovered ? z(30) : z(7))
            .frame(height: z(27))
        }
        .buttonStyle(HoverButton(selected: store.activeID == session.id))
        .opacity(store.canNavigate || store.activeID == session.id ? 1 : 0.6)
        .overlay(alignment: .trailing) {
            if hovered {
                icon("7613d", title: "대화 메뉴", width: 24) {
                    popUpMenu([
                        MenuEntry(title: "이름 바꾸기…") { beginRename(session.id) },
                        MenuEntry(title: "삭제…") { deleteTarget = session.id },
                    ])
                }
                .padding(.trailing, z(3))
            }
        }
        // After the overlay, so moving onto the menu button still counts as hovering the row.
        .onHover { inside in
            if inside { hoveredSession = session.id }
            else if hoveredSession == session.id { hoveredSession = nil }
        }
        .contextMenu {
            Button("이름 바꾸기…") { beginRename(session.id) }
            Divider()
            Button("삭제…", role: .destructive) { deleteTarget = session.id }
        }
        .help(session.title)
    }

    /// Groups already-sorted conversations by how recently they changed.
    private func sessionGroups(_ list: [Conversation]) -> [SessionGroup] {
        let calendar = Calendar.current
        var today: [Conversation] = [], yesterday: [Conversation] = [], week: [Conversation] = [], older: [Conversation] = []
        let now = Date()
        for session in list {
            if calendar.isDateInToday(session.updated) { today.append(session) }
            else if calendar.isDateInYesterday(session.updated) { yesterday.append(session) }
            else if let days = calendar.dateComponents([.day], from: session.updated, to: now).day, days < 7 { week.append(session) }
            else { older.append(session) }
        }
        return [
            SessionGroup(title: "오늘", sessions: today),
            SessionGroup(title: "어제", sessions: yesterday),
            SessionGroup(title: "지난 7일", sessions: week),
            SessionGroup(title: "이전", sessions: older),
        ].filter { !$0.sessions.isEmpty }
    }

    private struct SessionGroup: Identifiable {
        let title: String
        let sessions: [Conversation]
        var id: String { title }
    }

    private var navControls: some View {
        HStack(spacing: 0) {
            icon("5198c", title: "사이드바", width: 24.5, shortcut: "⌘B") {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.23)) { sidebar.toggle() }
            }
            icon(store.backStack.isEmpty ? "69635" : "ada18", title: "이전", width: 21.5, shortcut: "⌘[") { store.goBack() }
                .opacity(store.backStack.isEmpty ? 0.4 : 1)
            icon("77eb2", title: "다음", width: 21.5, shortcut: "⌘]") { store.goForward() }
                .opacity(store.forwardStack.isEmpty ? 0.4 : 1)
        }
        .padding(.leading, navigationInset)
    }

    /// Search, new chat and project buttons for when the sidebar (which has them) is hidden.
    private func quickActions(newChat: Bool) -> some View {
        HStack(spacing: 0) {
            if newChat {
                icon("7eeab", title: "새 대화", width: 24, shortcut: "⌘N") { store.newConversation() }
                    .opacity(store.canNavigate ? 1 : 0.45)
            }
            icon("6058e", title: "검색", width: 24, shortcut: "⌘K") { showSearch() }
            icon("41079", title: "프로젝트 또는 폴더", width: 24, shortcut: "⌘O") { chooseFolder() }
                .opacity(store.canNavigate ? 1 : 0.45)
        }
    }

    private var conversationBar: some View {
        HStack(spacing: z(7)) {
            if !sidebar {
                navControls
                quickActions(newChat: true).padding(.trailing, z(7))
            }
            Button { beginRename(store.activeID) } label: {
                HStack(spacing: z(3)) {
                    Text(store.active?.title ?? "새 세션").korean().lineLimit(1)
                    Glyph("ddbc9")
                }
                .padding(.horizontal, z(5))
                .frame(height: z(25))
            }
            .buttonStyle(HoverButton())
            .help("대화 이름 바꾸기 (⌘R)")
            Button { device.toggle() } label: {
                Glyph("81ca9")
                    .overlay(alignment: .topTrailing) {
                        if store.connected { Glyph("ebc39").offset(x: z(2), y: -z(2)) }
                    }
                    .frame(width: z(24), height: z(24))
            }
            .buttonStyle(HoverButton())
            .help("엔진 상태: \(store.connected ? "연결됨" : "연결 끊김")")
            .popover(isPresented: $device) {
                VStack(alignment: .leading, spacing: z(9)) {
                    Text("로컬 장치").korean(12)
                    Text(Host.current().localizedName ?? "이 Mac").korean(11)
                    Text(store.connected ? store.version : "연결 끊김").korean(10).foregroundStyle(Palette.secondary)
                    Button("다시 연결") { Task { await store.reconnect() } }.disabled(!store.canNavigate)
                }
                .padding(z(14))
                .frame(minWidth: z(210), alignment: .leading)
            }
            Spacer()
            labeledButton("a4e56", "내보내기", selected: false, help: "대화 복사 또는 저장") {
                popUpMenu([
                    MenuEntry(title: "대화 복사") { copy(store.transcript()) },
                    MenuEntry(title: "Markdown으로 저장…") { exportTranscript() },
                ])
            }
            labeledButton("b4523", "환경", selected: environment && !tools, help: "작업 폴더, Git 상태, 결과물 보기") {
                environment.toggle()
                tools = false
                store.refreshDirectory()
            }
            labeledButton("4c311", "도구", selected: tools, help: "도구 패널 열기 (사이드 채팅, 파일, 명령 출력 등)") { tools.toggle() }
        }
        .padding(.horizontal, z(8.5))
        .frame(height: z(34))
        .background(TitleBarArea())
        .overlay(alignment: .bottom) { Rule() }
    }

    private func labeledButton(_ asset: String, _ title: String, selected: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: z(4)) {
                Glyph(asset)
                Text(title).korean(10)
            }
            .padding(.horizontal, z(6))
            .frame(height: z(24))
        }
        .buttonStyle(HoverButton(selected: selected))
        .accessibilityLabel(title)
        .help(help)
    }

    private var conversation: some View {
        VStack(spacing: 0) {
            TranscriptView(store: store)
            if let dialog = store.dialogs.first {
                DialogCard(store: store, dialog: dialog)
                    .id(dialog.id)
                    .frame(maxWidth: z(604.5))
                    .padding(.horizontal, z(18))
                    .padding(.bottom, z(6))
            }
            ComposerView(store: store, home: false, chooseFolder: chooseFolder, openMenu: $modelMenu)
                .frame(maxWidth: z(604.5))
                .padding(.horizontal, z(14))
                .padding(.bottom, z(3))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var environmentBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: z(10)) {
                Text("환경").korean()
                HStack {
                    Glyph("acaaa")
                    Text("기본값").korean()
                    Spacer()
                    Text(store.connected ? "연결됨" : "연결 끊김").korean(9).foregroundStyle(Palette.secondary)
                    icon("2ba44", title: "모델 연결 설정", width: 18, shortcut: "⌘,") { settings = .models }
                }
                HStack {
                    Glyph("4692c")
                    Text(store.directory.lastPathComponent).korean().lineLimit(1)
                    Spacer()
                    icon("1bc8b", title: "프로젝트 또는 폴더", width: 18, shortcut: "⌘O") { chooseFolder() }
                }
                if !store.branch.isEmpty {
                    HStack { Glyph("fa49b"); Text(store.branch).korean() }
                }
                Rule().padding(.vertical, z(2))
                DisclosureGroup(isExpanded: $contextExpanded) {
                    VStack(alignment: .leading, spacing: z(6)) {
                        if let usage = store.contextUsage {
                            Text("\(usage.tokens.formatted()) / \(usage.window.formatted()) 토큰 (\(Int(usage.percent.rounded()))%)")
                                .korean(10)
                            ProgressView(value: min(max(usage.percent, 0), 100), total: 100)
                        } else {
                            Text("메시지를 보내면 컨텍스트 사용량이 표시됩니다.").korean(9.5).foregroundStyle(Palette.muted)
                        }
                        ForEach(store.attachments, id: \.self) { file in
                            Text(file.lastPathComponent).korean(10).lineLimit(1)
                        }
                        Text(store.directory.path).korean(9.5).foregroundStyle(Palette.secondary).textSelection(.enabled)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, z(6))
                } label: { Text("컨텍스트").korean(10) }
                Rule().padding(.vertical, z(2))
                DisclosureGroup {
                    Text(store.version).korean(10).textSelection(.enabled).padding(.vertical, z(6))
                } label: { Text("커넥터").korean(10) }
                Rule().padding(.vertical, z(2))
                Text("결과물").korean(10)
                if store.changes.isEmpty {
                    Text("Git 변경 사항이 없습니다.").korean(9.5).foregroundStyle(Palette.muted)
                }
                ForEach(store.changes.prefix(15)) { change in
                    Button {
                        panel = .changes
                        tools = true
                        store.showDiff(change)
                    } label: {
                        HStack { Glyph("571c7"); Text(change.path).korean(10).lineLimit(1) }
                    }
                    .buttonStyle(HoverButton())
                }
                if store.changes.count > 15 {
                    Text("외 \(store.changes.count - 15)개는 도구 패널의 변경 사항에서 볼 수 있습니다.")
                        .korean(9).foregroundStyle(Palette.muted)
                }
            }
            .padding(z(13))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .overlay(alignment: .leading) { Rectangle().fill(Palette.line).frame(width: z(0.5)) }
        .task { await store.refreshContextUsage() }
    }

    private var panelBody: some View {
        VStack(spacing: 0) {
            HStack {
                icon("5ed29", title: "도구 목록", width: 26) { panel = nil }
                if let panel { Text(panel.rawValue).korean() }
                Spacer()
                icon("4c311", title: "도구 패널 닫기", width: 25) { tools = false }
            }
            .padding(.horizontal, z(7))
            .frame(height: z(30))
            Rule()
            if let panel {
                ToolPane(store: store, panel: panel, dismiss: { self.panel = nil }, modelMenu: $modelMenu)
            } else {
                VStack(spacing: z(1)) {
                    ForEach(DesktopPanel.allCases, id: \.self) { entry in
                        Button {
                            panel = entry
                            if entry == .files || entry == .changes { store.refreshDirectory() }
                        } label: {
                            HStack(spacing: z(6)) {
                                Glyph(entry.icon)
                                Text(entry.rawValue).korean()
                                Spacer()
                            }
                            .padding(.horizontal, z(8))
                            .frame(height: z(30))
                        }
                        .buttonStyle(HoverButton())
                    }
                }
                .frame(maxWidth: z(212))
                .padding(.horizontal, z(8))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .overlay(alignment: .leading) { Rectangle().fill(Palette.line).frame(width: z(0.5)) }
    }

    // MARK: - Search (⌘K)

    private var searchHits: [SearchHit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let sessions = store.sorted.filter {
            trimmed.isEmpty || $0.title.localizedCaseInsensitiveContains(trimmed) || $0.directory.path.localizedCaseInsensitiveContains(trimmed)
        }
        var hits = sessions.map(SearchHit.conversation)
        if !trimmed.isEmpty {
            // Messages are only loaded for the open conversation.
            hits += store.items
                .filter { ($0.kind == .user || $0.kind == .assistant) && $0.text.localizedCaseInsensitiveContains(trimmed) }
                .map(SearchHit.message)
        }
        return hits
    }

    private var searchLayer: some View {
        let hits = searchHits
        return ZStack(alignment: .top) {
            Color.black.opacity(0.40).ignoresSafeArea().onTapGesture { search = false }
            VStack(spacing: z(5)) {
                HStack {
                    Glyph("6058e")
                    TextField("대화 제목, 경로, 메시지 내용 검색", text: $query)
                        .textFieldStyle(.plain)
                        .korean(12)
                        .onChange(of: query) { _, _ in searchIndex = 0 }
                        .onKeyPress(.downArrow) {
                            searchIndex = min(searchIndex + 1, max(0, hits.count - 1))
                            return .handled
                        }
                        .onKeyPress(.upArrow) {
                            searchIndex = max(searchIndex - 1, 0)
                            return .handled
                        }
                        .onSubmit {
                            if hits.indices.contains(searchIndex) { open(hits[searchIndex]) }
                        }
                    icon("46775", title: "닫기", width: 24) { search = false }
                }
                .padding(.horizontal, z(10))
                .frame(height: z(38))
                Rule()
                ScrollViewReader { reader in
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(Array(hits.enumerated()), id: \.element.id) { index, hit in
                                Button { open(hit) } label: {
                                    hitLabel(hit)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(z(8))
                                }
                                .buttonStyle(HoverButton(selected: index == searchIndex))
                                .id(index)
                            }
                            if hits.isEmpty {
                                Text(query.isEmpty ? "대화 제목이나 메시지 내용을 입력하세요." : "“\(query)”와 일치하는 결과가 없습니다.")
                                    .korean(10).foregroundStyle(Palette.secondary)
                                    .frame(maxWidth: .infinity)
                                    .padding(z(16))
                            }
                        }
                    }
                    .frame(maxHeight: z(230))
                    .onChange(of: searchIndex) { _, index in reader.scrollTo(index) }
                }
                Text("↑↓ 이동 · Return 열기 · Esc 닫기")
                    .korean(9).foregroundStyle(Palette.muted)
                    .padding(.bottom, z(2))
            }
            .padding(z(8))
            .frame(maxWidth: z(420))
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: z(12)))
            .overlay { RoundedRectangle(cornerRadius: z(12)).strokeBorder(Palette.border, lineWidth: 0.5).allowsHitTesting(false) }
            .padding(.top, z(68))
        }
        .onExitCommand { search = false }
    }

    @ViewBuilder private func hitLabel(_ hit: SearchHit) -> some View {
        switch hit {
        case .conversation(let session):
            VStack(alignment: .leading, spacing: z(3)) {
                Text(session.title).korean(11)
                Text(session.directory.path).korean(9).foregroundStyle(Palette.secondary).lineLimit(1)
            }
        case .message(let item):
            VStack(alignment: .leading, spacing: z(3)) {
                Text(String(item.text.prefix(160))).korean(10).lineLimit(2)
                Text(item.kind == .user ? "내 메시지 · 이 대화" : "\(store.engineName) 답변 · 이 대화")
                    .korean(9).foregroundStyle(Palette.secondary)
            }
        }
    }

    private func open(_ hit: SearchHit) {
        switch hit {
        case .conversation(let session):
            store.navigate(session.id)
        case .message(let item):
            store.focusItemID = item.id
        }
        search = false
    }

    // MARK: - Toast

    private func switchMode(_ mode: WorkspaceMode) {
        guard mode != store.mode else { return }
        guard store.canNavigate else { store.explainBlock(); return }
        store.newConversation(mode)
        environment = mode == .code
    }

    private func chooseFolder() { store.pickFolder() }

    private func beginRename(_ id: UUID?) {
        guard let id, let conversation = store.conversations.first(where: { $0.id == id }) else { return }
        renameTarget = id
        newTitle = conversation.title
        renaming = true
    }

    private func showSearch() {
        query = ""
        searchIndex = 0
        search = true
    }

    private func exportTranscript() {
        let save = NSSavePanel()
        save.nameFieldStringValue = store.active?.title ?? "OmO"
        save.allowedContentTypes = [.init(filenameExtension: "md") ?? .plainText]
        save.begin { result in
            guard result == .OK, let url = save.url else { return }
            do { try store.transcript().write(to: url, atomically: true, encoding: .utf8) }
            catch { store.warning = error.localizedDescription }
        }
    }
}

/// Empty toolbar space: double-click does what the system title bar would.
private struct TitleBarArea: View {
    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                guard let window = NSApp.keyWindow else { return }
                switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
                case "Minimize": window.performMiniaturize(nil)
                case "None": break
                default: window.performZoom(nil)
                }
            }
    }
}

/// Error or status banner. Stays while hovered; otherwise closes after five seconds.
private struct ToastView: View {
    let message: String
    let showLog: () -> Void
    let reconnect: (() -> Void)?
    let dismiss: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: z(8)) {
            Glyph("7e7bc")
            VStack(alignment: .leading, spacing: z(6)) {
                Text(message).korean(10).lineLimit(3).textSelection(.enabled)
                HStack(spacing: z(6)) {
                    actionChip("로그 보기", action: showLog)
                    if let reconnect { actionChip("다시 연결", action: reconnect) }
                }
            }
            Spacer(minLength: z(3))
            icon("29a9a", title: "알림 닫기", width: 16, action: dismiss)
        }
        .padding(z(9))
        .frame(width: z(284))
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: z(10)))
        .overlay { RoundedRectangle(cornerRadius: z(10)).strokeBorder(Palette.border, lineWidth: 0.5).allowsHitTesting(false) }
        .onHover { hovering = $0 }
        .task(id: message) {
            var remaining = 5.0
            while remaining > 0 {
                try? await Task.sleep(for: .milliseconds(100))
                if Task.isCancelled { return }
                if !hovering { remaining -= 0.1 }
            }
            dismiss()
        }
    }

    private func actionChip(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).korean(9)
                .padding(.horizontal, z(6))
                .padding(.vertical, z(3))
                .background(Palette.selected, in: RoundedRectangle(cornerRadius: z(6)))
        }
        .buttonStyle(.plain)
    }
}

func icon(_ asset: String, title: String, width: CGFloat = 24, selected: Bool = false, shortcut: String? = nil, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Glyph(asset).frame(width: z(width), height: z(24))
    }
    .buttonStyle(HoverButton(selected: selected))
    .accessibilityLabel(title)
    .help(shortcut.map { "\(title) (\($0))" } ?? title)
}

func copy(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}
