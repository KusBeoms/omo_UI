import AppKit
import SwiftUI

enum DesktopPanel: String, CaseIterable {
    case changes = "변경 사항"
    case browser = "브라우저"
    case files = "파일"
    case terminal = "터미널"
    case chat = "사이드 채팅"
    case tasks = "백그라운드 작업"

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
    case appearance = "화면 모드"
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

struct DesktopView: View {
    @Bindable var store: Workspace
    let zoom: CGFloat
    @AppStorage("sidebarVisible") private var sidebar = false
    @AppStorage("showEngineNotices") private var showNotices = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var settings: SettingsPage?
    @State private var modelMenu: ModelMenuSource?
    @State private var modelMenuEntered = false
    @State private var search = false
    @State private var query = ""
    @State private var renaming = false
    @State private var newTitle = ""
    @State private var environment = false
    @State private var tools = false
    @State private var panel: DesktopPanel?
    @State private var device = false
    @State private var collapseRecent = false
    @State private var trafficLightTrailingEdge: CGFloat = 0

    private var navigationInset: CGFloat {
        trafficLightTrailingEdge > 0 ? trafficLightTrailingEdge / zoom + 5 : 0
    }

    var body: some View {
        GeometryReader { layout in
            let sidebarWidth = sidebar ? max(min(226.5, layout.size.width * 0.30), navigationInset + 138) : 0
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
                                panelBody.frame(width: min(415, max(220, layout.size.width * 0.405)))
                            } else if environment {
                                environmentBody.frame(width: min(252, layout.size.width * 0.32))
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .overlay(alignment: .bottomTrailing) {
                if showNotices, let warning = store.warning {
                    toast(warning)
                        // Auto-dismiss; restarts whenever a new warning replaces this one.
                        .task(id: warning) {
                            try? await Task.sleep(for: .seconds(5))
                            if !Task.isCancelled { store.warning = nil }
                        }
                        .padding(12)
                        .padding(.bottom, store.active == nil ? 0 : 68)
                        .transition(.offset(y: 7).combined(with: .opacity))
                }
            }
            .overlay {
                if let settings {
                    SettingsView(store: store, initialPage: settings, notices: $showNotices) { self.settings = nil }
                        .transition(.offset(y: 6).combined(with: .opacity))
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
        .background(AppWindow(trafficLightTrailingEdge: $trafficLightTrailingEdge))
        .foregroundStyle(Palette.primary)
        .preferredColorScheme(.dark)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.23), value: settings)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.27), value: store.warning != nil)
        .task { await store.start() }
        .onReceive(NotificationCenter.default.publisher(for: .showOmOSettings)) { _ in settings = .models }
        .onReceive(NotificationCenter.default.publisher(for: .showOmOSearch)) { _ in showSearch() }
        .onReceive(NotificationCenter.default.publisher(for: .renameOmOConversation)) { _ in beginRename() }
        .alert("대화 이름 바꾸기", isPresented: $renaming) {
            TextField("대화 이름", text: $newTitle)
            Button("저장") { if let id = store.activeID { store.rename(id, to: newTitle) } }
            Button("취소", role: .cancel) {}
        }
    }

    private func modelMenuLayer(_ anchor: Anchor<CGRect>) -> some View {
        let home = store.active == nil
        let visible = modelMenuEntered || reduceMotion
        return GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                Color.clear.contentShape(Rectangle()).onTapGesture { modelMenu = nil }
                ModelPicker(
                    models: store.models, current: store.currentModel, effort: store.effort, busy: store.busy,
                    button: proxy[anchor], bounds: proxy.size,
                    selectModel: { model in modelMenu = nil; Task { await store.selectModel(model) } },
                    selectEffort: { level in modelMenu = nil; Task { await store.selectEffort(level) } },
                    openSettings: { modelMenu = nil; settings = .models }
                )
                .opacity(visible ? 1 : home ? 0.2 : 0.28)
                .animation(reduceMotion ? nil : home ? .easeOut(duration: 0.18) : .easeInOut(duration: 0.20), value: modelMenuEntered)
                .offset(y: visible ? 0 : 4)
                .animation(reduceMotion ? nil : home ? .easeOut(duration: 0.19) : .easeInOut(duration: 0.21), value: modelMenuEntered)
                Button("모델 메뉴 닫기") { modelMenu = nil }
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
            VStack(spacing: 32.5) {
                HStack(spacing: 7.5) {
                    Glyph("08f95")
                    Text(store.mode == .code ? "어떤 코드를 작업할까요?" : "무엇을 작업할까요?")
                        .korean(24)
                        .lineLimit(1)
                }
                .frame(height: 28.5)
                ComposerView(store: store, home: true, chooseFolder: chooseFolder, openMenu: $modelMenu)
            }
            .frame(maxWidth: 516)
            .padding(.horizontal, 22)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .offset(x: sidebar ? -min(28, max(0, (width - 516) / 2 - 14)) : 0)
            if !sidebar { navControls.padding(.leading, 8.5).padding(.top, 5) }
        }
    }

    private var sidebarView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                navControls
                Spacer(minLength: 2)
                HStack(spacing: 0) {
                    icon("e56fa", title: "Chat", width: 27, selected: store.mode == .chat) { switchMode(.chat) }
                    icon("33e59", title: "Code", width: 27, selected: store.mode == .code) { switchMode(.code) }
                }
                .background(Palette.raised, in: RoundedRectangle(cornerRadius: 7))
            }
            .frame(height: 34)
            .padding(.horizontal, 7)
            sidebarRow("7eeab", "새로 만들기") { store.newConversation() }
                .disabled(!store.canNavigate)
            sidebarRow("6058e", "검색") { showSearch() }
            sidebarRow("41079", "프로젝트") { chooseFolder() }
                .disabled(!store.canNavigate)
            if store.mode == .code {
                sidebarRow("02219", "플러그인") { settings = .plugins }
            } else {
                sidebarRow("5cf59", "더 보기") { settings = .models }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Button {
                        collapseRecent.toggle()
                    } label: {
                        HStack(spacing: 5) {
                            Text(store.mode == .code ? "로컬 작업 공간" : "최근 항목").korean(9)
                            Glyph("2081a").rotationEffect(.degrees(collapseRecent ? -90 : 0))
                            Spacer()
                        }
                        .foregroundStyle(Palette.secondary)
                        .padding(.leading, 7)
                        .frame(height: 28)
                    }
                    .buttonStyle(HoverButton())
                    if !collapseRecent {
                        ForEach(store.sorted.filter { $0.mode == store.mode }) { session in
                            Button {
                                store.navigate(session.id)
                            } label: {
                                HStack {
                                    Text(session.title).korean().lineLimit(1)
                                    Spacer()
                                    if store.activeID == session.id { Glyph("7613d") }
                                }
                                .padding(.horizontal, 7)
                                .frame(height: 27)
                            }
                            .buttonStyle(HoverButton(selected: store.activeID == session.id))
                            .disabled(!store.canNavigate && store.activeID != session.id)
                        }
                    }
                }
                .padding(.horizontal, 6)
                .padding(.top, 9)
            }
            Rule()
            HStack {
                Button { settings = .account } label: {
                    HStack(spacing: 5) {
                        Text(String(NSFullUserName().prefix(1)).uppercased())
                            .font(.system(size: 8, weight: .semibold))
                            .frame(width: 16, height: 16)
                            .background(Palette.selected, in: Circle())
                        Text(NSFullUserName().isEmpty ? NSUserName() : NSFullUserName()).korean(9).lineLimit(1)
                        Glyph("2081a")
                    }
                    .padding(.horizontal, 6)
                    .frame(height: 26)
                    .foregroundStyle(Palette.secondary)
                }
                .buttonStyle(HoverButton())
                Spacer(minLength: 4)
                icon("cdd7c", title: "로컬 장치", width: 25) { settings = .workspace }
            }
            .padding(.horizontal, 6)
            .frame(height: 34)
        }
        .background(Palette.sidebar)
        .overlay(alignment: .trailing) { Rectangle().fill(Palette.line).frame(width: 0.5) }
    }

    private func sidebarRow(_ asset: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7.5) {
                Glyph(asset)
                Text(title).korean()
                Spacer()
            }
            .padding(.horizontal, 7.5)
            .frame(height: 27)
        }
        .buttonStyle(HoverButton())
        .padding(.horizontal, 6)
    }

    private var navControls: some View {
        HStack(spacing: 0) {
            icon("5198c", title: "사이드바", width: 24.5, shortcut: "⌘B") {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.23)) { sidebar.toggle() }
            }
            icon(store.backStack.isEmpty ? "69635" : "ada18", title: "이전", width: 21.5, shortcut: "⌘[") { store.goBack() }
                .disabled(store.backStack.isEmpty || !store.canNavigate)
            icon("77eb2", title: "다음", width: 21.5, shortcut: "⌘]") { store.goForward() }
                .disabled(store.forwardStack.isEmpty || !store.canNavigate)
        }
        .padding(.leading, navigationInset)
    }

    private var conversationBar: some View {
        HStack(spacing: 7) {
            if !sidebar { navControls.padding(.trailing, 7) }
            Button { beginRename() } label: {
                HStack(spacing: 3) {
                    Text(store.active?.title ?? "새 세션").korean().lineLimit(1)
                    Glyph("ddbc9")
                }
                .padding(.horizontal, 5)
                .frame(height: 25)
            }
            .buttonStyle(HoverButton())
            .help("대화 이름 바꾸기 (⌘R)")
            Button { device.toggle() } label: {
                Glyph("81ca9")
                    .overlay(alignment: .topTrailing) {
                        if store.connected { Glyph("ebc39").offset(x: 2, y: -2) }
                    }
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(HoverButton())
            .help("로컬 엔진")
            .popover(isPresented: $device) {
                VStack(alignment: .leading, spacing: 9) {
                    Text("로컬 장치").korean(12)
                    Text(Host.current().localizedName ?? "이 Mac").korean(11)
                    Text(store.connected ? store.version : "연결 끊김").korean(10).foregroundStyle(Palette.secondary)
                    Button("새로고침") { Task { await store.reconnect() } }.disabled(!store.canNavigate)
                }
                .padding(14)
                .frame(minWidth: 210, alignment: .leading)
            }
            Spacer()
            Menu {
                Button("대화 복사") { copy(store.transcript()) }
                Button("Markdown으로 저장…") { exportTranscript() }
            } label: {
                HStack(spacing: 3) {
                    Glyph("a4e56")
                    Text("공유").korean(10)
                }
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            icon("b4523", title: "환경", width: 25, selected: environment && !tools) {
                environment.toggle()
                tools = false
                store.refreshDirectory()
            }
            icon("4c311", title: "도구 패널", width: 25, selected: tools) { tools.toggle() }
        }
        .padding(.horizontal, 8.5)
        .frame(height: 34)
        .overlay(alignment: .bottom) { Rule() }
    }

    private var conversation: some View {
        VStack(spacing: 0) {
            TranscriptView(store: store)
            if let dialog = store.dialogs.first {
                DialogCard(store: store, dialog: dialog)
                    .id(dialog.id)
                    .frame(maxWidth: 604.5)
                    .padding(.horizontal, 18)
                    .padding(.bottom, 6)
            }
            ComposerView(store: store, home: false, chooseFolder: chooseFolder, openMenu: $modelMenu)
                .frame(maxWidth: 604.5)
                .padding(.horizontal, 14)
                .padding(.bottom, 3)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var environmentBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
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
                Rule().padding(.vertical, 2)
                DisclosureGroup {
                    Text(store.directory.path).korean(10).textSelection(.enabled).padding(.vertical, 6)
                } label: { Text("컨텍스트").korean(10) }
                Rule().padding(.vertical, 2)
                DisclosureGroup {
                    Text(store.version).korean(10).textSelection(.enabled).padding(.vertical, 6)
                } label: { Text("커넥터").korean(10) }
                Rule().padding(.vertical, 2)
                Text("결과물").korean(10)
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
            }
            .padding(13)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .overlay(alignment: .leading) { Rectangle().fill(Palette.line).frame(width: 0.5) }
    }

    private var panelBody: some View {
        VStack(spacing: 0) {
            HStack {
                icon("5ed29", title: "도구 목록", width: 26) { panel = nil }
                if let panel { Text(panel.rawValue).korean() }
                Spacer()
                icon("4c311", title: "도구 패널 닫기", width: 25) { tools = false }
            }
            .padding(.horizontal, 7)
            .frame(height: 30)
            Rule()
            if let panel {
                ToolPane(store: store, panel: panel, dismiss: { self.panel = nil }, modelMenu: $modelMenu)
            } else {
                VStack(spacing: 1) {
                    ForEach(DesktopPanel.allCases, id: \.self) { entry in
                        Button {
                            panel = entry
                            if entry == .files || entry == .changes { store.refreshDirectory() }
                        } label: {
                            HStack(spacing: 6) {
                                Glyph(entry.icon)
                                Text(entry.rawValue).korean()
                                Spacer()
                            }
                            .padding(.horizontal, 8)
                            .frame(height: 30)
                        }
                        .buttonStyle(HoverButton())
                    }
                }
                .frame(maxWidth: 212)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .overlay(alignment: .leading) { Rectangle().fill(Palette.line).frame(width: 0.5) }
    }

    private var searchLayer: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.40).ignoresSafeArea().onTapGesture { search = false }
            VStack(spacing: 5) {
                HStack {
                    Glyph("6058e")
                    TextField("대화 및 작업 폴더 검색", text: $query).textFieldStyle(.plain).korean(12)
                    icon("46775", title: "닫기", width: 24) { search = false }
                }
                .padding(.horizontal, 10)
                .frame(height: 38)
                Rule()
                ScrollView {
                    ForEach(store.sorted.filter {
                        query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)
                            || $0.directory.path.localizedCaseInsensitiveContains(query)
                    }) { session in
                        Button {
                            store.navigate(session.id)
                            search = false
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(session.title).korean(11)
                                Text(session.directory.path).korean(9).foregroundStyle(Palette.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                        }
                        .buttonStyle(HoverButton())
                        .disabled(!store.canNavigate)
                    }
                }
                .frame(maxHeight: 230)
            }
            .padding(8)
            .frame(maxWidth: 420)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.border, lineWidth: 0.5).allowsHitTesting(false) }
            .padding(.top, 68)
        }
        .onExitCommand { search = false }
    }

    private func toast(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Glyph("7e7bc")
            VStack(alignment: .leading, spacing: 6) {
                Text(message).korean(10).lineLimit(3).textSelection(.enabled)
                Button("로그 보기") { settings = .models; showLog = true }
                    .korean(9)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Palette.selected, in: RoundedRectangle(cornerRadius: 6))
                    .buttonStyle(.plain)
            }
            Spacer(minLength: 3)
            icon("29a9a", title: "알림 닫기", width: 16) { store.warning = nil }
        }
        .padding(9)
        .frame(width: 284)
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.border, lineWidth: 0.5).allowsHitTesting(false) }
    }

    @AppStorage("showOmOLog") private var showLog = false

    private func switchMode(_ mode: WorkspaceMode) {
        guard mode != store.mode, store.canNavigate else { return }
        store.newConversation(mode)
        environment = mode == .code
    }

    private func chooseFolder() { store.pickFolder() }

    private func beginRename() {
        guard let active = store.active else { return }
        newTitle = active.title
        renaming = true
    }

    private func showSearch() {
        query = ""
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

func icon(_ asset: String, title: String, width: CGFloat = 24, selected: Bool = false, shortcut: String? = nil, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Glyph(asset).frame(width: width, height: 24)
    }
    .buttonStyle(HoverButton(selected: selected))
    .accessibilityLabel(title)
    .help(shortcut.map { "\(title) (\($0))" } ?? title)
}

func copy(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}
