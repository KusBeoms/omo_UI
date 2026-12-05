import AgentKit
import AppKit
import SwiftUI
import WebKit

struct ToolPane: View {
    @Bindable var store: Workspace
    let panel: DesktopPanel
    let dismiss: () -> Void
    @Binding var modelMenu: ComposerMenu?
    @State private var terminalText = ""
    @State private var address = ""
    @State private var browserURL: URL?
    @State private var browserError = ""

    var body: some View {
        Group {
            switch panel {
            case .changes: changes
            case .browser: browser
            case .files: files
            case .terminal: terminal
            case .chat: chat
            case .tasks: tasks
            }
        }
        .padding(z(10))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var changes: some View {
        VStack(alignment: .leading, spacing: z(8)) {
            HStack {
                Text(store.branch.isEmpty ? "작업 폴더" : store.branch).korean()
                Spacer()
                Button("새로고침") { store.refreshDirectory() }.controlSize(.small)
            }
            if store.changes.isEmpty {
                Text("표시할 Git 변경 사항이 없습니다.").korean(10).foregroundStyle(Palette.secondary)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: z(2)) {
                    ForEach(store.changes) { change in
                        Button {
                            store.showDiff(change)
                        } label: {
                            HStack {
                                Text(change.status).font(.system(size: z(10), design: .monospaced)).foregroundStyle(Palette.secondary)
                                Text(change.path).korean().lineLimit(1)
                                Spacer()
                            }
                            .padding(z(5))
                        }
                        .buttonStyle(HoverButton(selected: change.id == store.selectedChange?.id))
                    }
                }
            }
            .frame(maxHeight: z(160))
            if store.selectedChange != nil {
                Rule()
                ScrollView([.vertical, .horizontal]) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(store.diff.split(separator: "\n", omittingEmptySubsequences: false).enumerated()), id: \.offset) { _, line in
                            Text(line.isEmpty ? " " : String(line))
                                .foregroundStyle(line.hasPrefix("+") ? .green : line.hasPrefix("-") ? .red : Palette.primary)
                        }
                    }
                    .font(.system(size: z(10), design: .monospaced))
                    .textSelection(.enabled)
                }
            }
        }
    }

    private var files: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: z(5)) {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([store.directory])
                } label: {
                    HStack { Glyph("a3e4e"); Text(store.directory.lastPathComponent).korean() }
                }
                .buttonStyle(HoverButton())
                Text(store.directory.path).korean(9).foregroundStyle(Palette.secondary).textSelection(.enabled)
                if store.projectFileTotal > store.projectFiles.count {
                    Text("파일 \(store.projectFiles.count)개 표시 · 전체 \(store.projectFileTotal)개")
                        .korean(9).foregroundStyle(Palette.secondary)
                }
                Rule()
                ForEach(store.projectFiles.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }, id: \.self) { url in
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    } label: {
                        HStack { Glyph("571c7"); Text(url.lastPathComponent).korean(); Spacer() }
                    }
                    .buttonStyle(HoverButton())
                    .contextMenu {
                        Button("열기") { NSWorkspace.shared.open(url) }
                        Button("Finder에서 보기") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                        Button("경로 복사") { copy(url.path) }
                    }
                }
            }
        }
    }

    private var terminal: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("명령 출력").korean()
                Spacer()
                Button("git status") { Task { await gitStatus() } }.controlSize(.small)
                icon("d8ce4", title: "터미널 닫기", width: 20, action: dismiss)
            }
            .padding(.horizontal, z(9))
            .frame(height: z(30))
            Rule()
            ScrollView {
                VStack(alignment: .leading, spacing: z(12)) {
                    Text(terminalText.isEmpty ? store.directory.path : terminalText)
                        .font(.system(size: z(10), design: .monospaced))
                        .foregroundStyle(Palette.secondary)
                        .textSelection(.enabled)
                    // Keep the view light on long sessions: last 30 commands, last 100 output lines each.
                    ForEach(store.activities.filter { $0.name == "bash" || $0.name == "terminal" }.suffix(30), id: \.id) { activity in
                        Text("$ " + activity.input + "\n" + Self.tail(activity.output, lines: 100))
                            .font(.system(size: z(10), design: .monospaced))
                            .textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(z(11))
            }
        }
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: z(8)))
        .overlay { RoundedRectangle(cornerRadius: z(8)).strokeBorder(Palette.line, lineWidth: 0.6).allowsHitTesting(false) }
    }

    private var tasks: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: z(5)) {
                if store.activities.isEmpty {
                    Text("기록된 도구 실행이 없습니다.").korean(10).foregroundStyle(Palette.secondary)
                }
                ForEach(store.activities.reversed(), id: \.id) { ToolLog(activity: $0) }
            }
        }
    }

    private var chat: some View {
        VStack(alignment: .leading, spacing: z(10)) {
            TranscriptView(store: store)
            ComposerView(store: store, home: false, chooseFolder: { store.pickFolder() }, openMenu: $modelMenu, source: .side)
        }
    }

    private var browser: some View {
        VStack(alignment: .leading, spacing: z(7)) {
            HStack {
                TextField("https://", text: $address).onSubmit(loadAddress)
                Button("열기", action: loadAddress)
            }
            .controlSize(.small)
            if let browserURL {
                HStack(spacing: z(6)) {
                    Text(browserURL.host ?? browserURL.absoluteString).korean(9).foregroundStyle(Palette.secondary).lineLimit(1)
                    Spacer(minLength: z(4))
                    Button("링크 복사") { copy(browserURL.absoluteString) }
                    Button("외부에서 열기") { NSWorkspace.shared.open(browserURL) }
                }
                .controlSize(.small)
                WebPreview(url: browserURL).id(browserURL)
            }
            if !browserError.isEmpty { Text(browserError).korean(10).foregroundStyle(Palette.secondary) }
        }
    }

    private static func tail(_ text: String, lines: Int) -> String {
        let parts = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard parts.count > lines else { return text }
        return "… (\(parts.count - lines)줄 생략)\n" + parts.suffix(lines).joined(separator: "\n")
    }

    private func gitStatus() async {
        let git = URL(fileURLWithPath: "/usr/bin/git")
        let output: String
        do { output = try await runLocal(git, ["status", "-sb"], directory: store.directory) }
        catch { output = error.localizedDescription }
        terminalText = "$ git status -sb\n" + output
    }

    private func loadAddress() {
        let text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: text.contains("://") ? text : "https://" + text),
              let scheme = url.scheme, ["http", "https"].contains(scheme), url.host != nil else {
            browserError = "웹 주소를 확인하세요."
            return
        }
        browserError = ""
        browserURL = url
    }
}

private struct WebPreview: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: config)
        view.load(URLRequest(url: url))
        return view
    }
    func updateNSView(_ view: WKWebView, context: Context) {}
}

struct SettingsView: View {
    @Bindable var store: Workspace
    let dismiss: () -> Void
    @State private var page: SettingsPage
    @State private var enginePath = ""
    @State private var filter = ""
    @State private var confirmingDiscard = false
    @AppStorage("showOmOLog") private var showLog = false
    @AppStorage("sidebarVisible") private var sidebar = false
    @AppStorage("uiZoomPercent") private var zoomPercent = 100

    init(store: Workspace, initialPage: SettingsPage, dismiss: @escaping () -> Void) {
        self.store = store
        self.dismiss = dismiss
        self._page = State(initialValue: initialPage)
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.42).ignoresSafeArea().onTapGesture(perform: requestDismiss)
            VStack(spacing: 0) {
                HStack {
                    Text("설정").korean(11)
                    Spacer()
                    icon("46775", title: "설정 닫기", width: 22, action: requestDismiss)
                }
                .padding(.horizontal, z(12))
                .frame(height: z(34))
                Rule()
                HStack(spacing: 0) {
                    navigation
                    Rectangle().fill(Palette.line).frame(width: z(0.5))
                    ScrollView {
                        detail
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(z(13))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: z(805))
            .background(Palette.panel)
            .clipShape(RoundedRectangle(cornerRadius: z(12)))
            .overlay { RoundedRectangle(cornerRadius: z(12)).strokeBorder(Palette.line, lineWidth: 0.5).allowsHitTesting(false) }
            .padding(.vertical, z(11))
            .padding(.horizontal, z(22))
        }
        .onAppear { enginePath = store.binaryOverride }
        .onChange(of: store.engineID) { enginePath = store.binaryOverride }
        .onExitCommand(perform: requestDismiss)
        .alert("저장하지 않은 엔진 경로가 있습니다", isPresented: $confirmingDiscard) {
            Button("버리고 닫기", role: .destructive) { dismiss() }
            Button("계속 편집", role: .cancel) {}
        } message: {
            Text("‘저장 및 연결’을 누르지 않은 실행 파일 경로는 저장되지 않습니다.")
        }
    }

    /// Closing with an unsaved engine path asks first, instead of dropping the edit.
    private func requestDismiss() {
        if enginePath.trimmingCharacters(in: .whitespacesAndNewlines) != store.binaryOverride {
            confirmingDiscard = true
        } else {
            dismiss()
        }
    }

    private var navigation: some View {
        VStack(alignment: .leading, spacing: z(4)) {
            HStack(spacing: z(5)) {
                Glyph("0d48a")
                TextField("검색", text: $filter).textFieldStyle(.plain).korean(10)
            }
            .padding(.horizontal, z(8))
            .frame(height: z(23))
            .background(Palette.sidebar, in: RoundedRectangle(cornerRadius: z(6)))
            ScrollView {
                VStack(alignment: .leading, spacing: z(1)) {
                    ForEach(SettingsPage.allCases.filter { filter.isEmpty || $0.rawValue.localizedCaseInsensitiveContains(filter) }, id: \.self) { item in
                        if filter.isEmpty && [.models, .plugins, .desktop].contains(item) {
                            Rule().padding(.vertical, z(7)).padding(.horizontal, z(5))
                        }
                        Button {
                            page = item
                        } label: {
                            HStack(spacing: z(8)) {
                                Glyph(item.icon)
                                Text(item.rawValue).korean(10.5)
                                Spacer()
                            }
                            .padding(.horizontal, z(8))
                            .frame(height: z(26))
                        }
                        .buttonStyle(HoverButton(selected: item == page))
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(z(12))
        .frame(width: z(165))
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Palette.background)
    }

    @ViewBuilder private var detail: some View {
        switch page {
        case .models:
            VStack(alignment: .leading, spacing: z(14)) {
                HStack(spacing: z(8)) {
                    Text("모델 연결").korean(11).bold()
                    Text("로컬").korean(9).foregroundStyle(Palette.secondary)
                }
                Text("모델과 인증은 설치된 \(store.engineExecutableName) 설정을 사용합니다. \(store.engineExecutableName)에서 모델 제공자 인증을 마친 뒤 아래 ‘저장 및 연결’을 누르세요.")
                    .korean(10.5).foregroundStyle(Palette.secondary)
                engineSelector
                Rule().padding(.top, z(12))
                settingRow("기본 모델", value: store.currentModel.map { "\($0.provider) · \($0.name)" } ?? "사용 가능한 모델 없음",
                           state: modelStatus)
                settingRow("엔진", value: store.version.isEmpty ? "\(store.engineName) · 로컬 실행" : store.version,
                           state: store.opening ? "연결 중" : store.connected ? "준비됨" : "연결 끊김")
                settingRow("작업 폴더", value: store.directory.path)
                Rule()
                Text("\(store.engineExecutableName) 실행 파일").korean(11)
                HStack {
                    TextField("자동 검색", text: $enginePath)
                        .textFieldStyle(.plain)
                        .padding(.horizontal, z(8))
                        .frame(height: z(24))
                        .background(Palette.sidebar, in: RoundedRectangle(cornerRadius: z(6)))
                        .overlay { RoundedRectangle(cornerRadius: z(6)).strokeBorder(Palette.border, lineWidth: 0.5).allowsHitTesting(false) }
                    fieldButton("찾기…", action: pickExecutable)
                    fieldButton("저장 및 연결") { Task { await store.saveExecutable(enginePath) } }
                        .disabled(!store.canNavigate)
                        .opacity(store.canNavigate ? 1 : 0.45)
                }
                .korean(10)
                if let path = store.resolvedPath(store.binaryOverride) {
                    Text("확인됨 · " + path).korean(9).foregroundStyle(Palette.secondary).textSelection(.enabled).help(path)
                } else {
                    Text("실행 파일을 찾을 수 없습니다. 경로를 입력하거나 찾기…로 선택한 뒤 연결을 누르세요.")
                        .korean(9.5).foregroundStyle(.orange)
                }
                if let warning = store.warning { Text(warning).foregroundStyle(.orange).korean(10).textSelection(.enabled) }
                if let issue = store.issue { Text(issue).foregroundStyle(.orange).korean(10).textSelection(.enabled) }
                DisclosureGroup("엔진 로그", isExpanded: $showLog) {
                    Text(store.diagnostics.isEmpty ? "기록된 진단 로그가 없습니다." : store.diagnostics.joined(separator: "\n"))
                        .font(.system(size: z(10), design: .monospaced))
                        .foregroundStyle(Palette.secondary)
                        .textSelection(.enabled)
                        .padding(.vertical, z(6))
                }
                .korean(10)
            }
        case .workspace:
            VStack(alignment: .leading, spacing: z(11)) {
                settingRow("작업 폴더", value: store.directory.path)
                if !store.branch.isEmpty { settingRow("Git 브랜치", value: store.branch) }
                Button("폴더 선택…") { store.pickFolder() }.disabled(!store.canNavigate)
                Button("Finder에서 보기") { NSWorkspace.shared.activateFileViewerSelecting([store.directory]) }
            }
        case .account:
            VStack(alignment: .leading, spacing: z(11)) {
                settingRow("이 Mac 사용자", value: NSFullUserName().isEmpty ? NSUserName() : NSFullUserName())
                Text("이 앱은 별도 계정으로 로그인하지 않습니다. 모델 제공자 인증은 \(store.engineExecutableName) 설정에서 관리합니다.")
                    .korean(10).foregroundStyle(Palette.secondary)
            }
        case .appearance:
            VStack(alignment: .leading, spacing: z(13)) {
                Toggle("사이드바 표시", isOn: $sidebar).korean()
                VStack(alignment: .leading, spacing: z(6)) {
                    Text("화면 배율").korean(11)
                    Text("⌘= / ⌘- 로도 바꿀 수 있고, 80%부터 140%까지 설정됩니다.").korean(10).foregroundStyle(Palette.secondary)
                    HStack(spacing: z(8)) {
                        Button("−") { zoomPercent = max(zoomPercent - 10, 80) }.disabled(zoomPercent <= 80)
                        Text("\(zoomPercent)%").korean(10).frame(width: z(46))
                        Button("+") { zoomPercent = min(zoomPercent + 10, 140) }.disabled(zoomPercent >= 140)
                        Button("원래 크기") { zoomPercent = 100 }.disabled(zoomPercent == 100)
                    }
                    .korean(10)
                }
            }
        case .notifications:
            settingRow("오류 알림", value: "엔진 오류와 전송 실패는 항상 표시합니다. 배너는 5초 뒤 사라지며, 마우스를 올려 두면 계속 보입니다.")
        case .privacy:
            settingRow("대화 저장", value: "대화와 실행 기록은 이 Mac의 OmO Desktop 지원 폴더에 저장됩니다.")
        case .features:
            settingRow("단축키", value: "⌘N 새 대화 · ⌘K 검색 · ⌘O 프로젝트 폴더 · ⌘B 사이드바 · ⌘R 대화 이름 바꾸기 · ⌘, 설정 · ⌘= / ⌘- 화면 확대·축소 · ⌘0 원본 크기")
        case .plugins:
            VStack(alignment: .leading, spacing: z(10)) {
                settingRow("\(store.engineName) 플러그인", value: "로컬 \(store.engineExecutableName) 설정에서 관리합니다.")
                Button("설정 폴더 열기") {
                    NSWorkspace.shared.activateFileViewerSelecting([store.engineConfigDirectory])
                }
            }
        case .code:
            settingRow("도구 실행 권한", value: store.permissionPresets.isEmpty ? "\(store.engineName)는 권한 설정이 없어 도구를 확인 없이 실행합니다." : "대화 입력창 아래에서 작업별 권한을 선택할 수 있습니다.")
        case .desktop:
            settingRow("OmO Desktop", value: store.version)
        }
    }

    private var engineSelector: some View {
        HStack(spacing: z(10)) {
            Text("새 대화 하네스").korean(11)
            HStack(spacing: z(2)) {
                ForEach(store.adapters.map { (id: $0.id, name: $0.name) }, id: \.id) { engine in
                    Button { store.selectEngine(engine.id) } label: {
                        Text(engine.name).korean(10.5).fixedSize().padding(.horizontal, z(11)).frame(height: z(20))
                    }
                    .buttonStyle(HoverButton(selected: engine.id == store.preferredEngineID, radius: 5))
                    .accessibilityAddTraits(engine.id == store.preferredEngineID ? .isSelected : [])
                }
            }
            .padding(z(2))
            .background(Palette.sidebar, in: RoundedRectangle(cornerRadius: z(7)))
            .disabled(!store.canNavigate)
            .opacity(store.canNavigate ? 1 : 0.45)
        }
    }

    private func fieldButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).korean(10).padding(.horizontal, z(10)).frame(height: z(24))
        }
        .buttonStyle(HoverButton(radius: 6))
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: z(6)))
    }

    private var modelStatus: String {
        guard store.currentModel != nil else { return "연결 필요" }
        switch store.providerAnswered {
        case true?: return "연결됨"
        case false?: return "응답 실패"
        case nil: return "설정됨"
        }
    }

    private func settingRow(_ title: String, value: String, state: String? = nil) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: z(4)) {
                Text(title).korean(11)
                Text(value).korean(10).foregroundStyle(Palette.secondary).textSelection(.enabled)
            }
            Spacer(minLength: z(5))
            if let state { Text(state).korean(9.5).foregroundStyle(Palette.secondary) }
        }
        .padding(.vertical, z(4))
    }

    private func pickExecutable() {
        let panel = NSOpenPanel()
        panel.prompt = "선택"
        panel.begin { response in
            if response == .OK, let url = panel.url { enginePath = url.path }
        }
    }
}
