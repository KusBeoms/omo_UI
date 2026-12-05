import AgentKit
import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ComposerView: View {
    @Bindable var store: Workspace
    let home: Bool
    let chooseFolder: () -> Void
    @Binding var openMenu: ComposerMenu?
    var source = ComposerMenu.Source.main
    @State private var contentHeight: CGFloat = 17

    private var pickModel: Bool { openMenu == ComposerMenu(kind: .model, source: source) }
    private var pickEngine: Bool { openMenu == ComposerMenu(kind: .engine, source: source) }

    var body: some View {
        VStack(spacing: 0) {
            if home {
                VStack(spacing: 0) {
                    attachmentRow
                    editor.frame(height: min(max(contentHeight, z(29)), z(43)))
                    Spacer(minLength: 0)
                    HStack {
                        attach("18c96")
                        Spacer()
                        submitButton("562c9")
                    }
                }
                .padding(.top, z(8.5))
                .padding(.leading, z(12))
                .padding(.trailing, z(10.5))
                .padding(.bottom, z(7.5))
                .frame(height: store.attachments.isEmpty ? z(81) : z(105))
                .background { composerBackground }
            } else {
                VStack(spacing: z(2)) {
                    attachmentRow
                    HStack(spacing: z(5)) {
                        if store.mode == .code { attach("669f4") }
                        editor
                            .frame(height: min(max(contentHeight, z(17)), z(120)))
                            .padding(.vertical, z(6))
                        submitButton("62696")
                    }
                }
                .padding(.horizontal, z(10))
                .frame(minHeight: z(35))
                .background { composerBackground }
            }
            rail
        }
    }

    private var composerBackground: some View {
        RoundedRectangle(cornerRadius: z(11.5))
            .fill(Palette.raised)
            .overlay { RoundedRectangle(cornerRadius: z(11.5)).strokeBorder(Palette.border, lineWidth: 0.6) }
    }

    private var placeholder: String {
        if !store.connected { return "엔진이 연결되면 입력할 수 있어요" }
        return home ? "오늘 어떤 도움을 드릴까요?" : "메시지를 입력하세요"
    }

    private var editor: some View {
        ZStack(alignment: .topLeading) {
            if store.draft.isEmpty {
                Text(placeholder)
                    .korean(11)
                    .foregroundStyle(Palette.muted)
                    .allowsHitTesting(false)
                    .padding(.top, z(0.5))
            }
            PromptEditor(text: $store.draft, onHeight: { contentHeight = $0 }) { if canSend { send() } }
                .accessibilityLabel(placeholder)
                .accessibilityHint(editorHint)
        }
    }

    /// Tells screen reader users why Return does or does not send right now.
    private var editorHint: String {
        if !store.connected { return "엔진이 연결되면 입력한 메시지를 보낼 수 있습니다." }
        if store.busy { return "응답이 끝난 뒤 보낼 수 있습니다." }
        if canSend { return "Return을 누르면 전송합니다. Shift+Return은 줄바꿈입니다." }
        return "메시지를 입력하세요."
    }

    private var attachmentRow: some View {
        Group {
            if !store.attachments.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: z(5)) {
                        ForEach(store.attachments, id: \.self) { file in
                            Button {
                                store.attachments.removeAll { $0 == file }
                            } label: {
                                HStack(spacing: z(4)) {
                                    if let image = Self.thumbnail(file) {
                                        Image(nsImage: image)
                                            .resizable()
                                            .scaledToFill()
                                            .frame(width: z(18), height: z(18))
                                            .clipShape(RoundedRectangle(cornerRadius: z(3)))
                                    } else {
                                        Glyph("571c7")
                                    }
                                    Text(file.lastPathComponent).korean(9).lineLimit(1)
                                    Image(systemName: "xmark").font(.system(size: z(7)))
                                }
                                .padding(.horizontal, z(6))
                                .padding(.vertical, z(3))
                                .background(Palette.selected, in: RoundedRectangle(cornerRadius: z(5)))
                            }
                            .buttonStyle(.plain)
                            .help("첨부 제거: \(file.lastPathComponent)")
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .padding(.vertical, z(3))
            }
        }
    }

    private static func thumbnail(_ url: URL) -> NSImage? {
        guard UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true else { return nil }
        return NSImage(contentsOf: url)
    }

    private var rail: some View {
        HStack(spacing: z(3)) {
            if home {
                Button(action: chooseFolder) {
                    HStack(spacing: z(5)) {
                        Text(store.hasChosenDirectory ? store.directory.lastPathComponent : "프로젝트 또는 폴더")
                            .korean(10.5).lineLimit(1)
                        Glyph("826b5")
                    }
                    .padding(.horizontal, z(6))
                    .frame(height: z(23))
                }
                .buttonStyle(HoverButton())
                .opacity(store.canNavigate ? 1 : 0.45)
                .help(store.canNavigate ? "프로젝트 또는 폴더 선택" : store.blockedReason)
                Spacer(minLength: z(4))
            } else {
                if store.mode == .chat {
                    attach("669f4")
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([store.directory])
                    } label: {
                        Glyph("fb9a8").frame(width: z(24), height: z(21))
                    }
                    .buttonStyle(HoverButton())
                    .help(store.directory.path)
                }
                Spacer(minLength: z(2))
                if store.mode == .chat { hintText }
                Spacer(minLength: z(2))
            }
            engineButton
            Button {
                openMenu = pickModel ? nil : ComposerMenu(kind: .model, source: source)
            } label: {
                HStack(spacing: z(4)) {
                    Text(store.currentModel?.name ?? (store.opening ? "연결 중" : "모델 연결"))
                        .font(.system(size: z(11))).lineLimit(1)
                    if let label = ModelPicker.levels.first(where: { $0.0 == store.effort })?.1, store.effort != "off" {
                        Text(label).korean(10).foregroundStyle(Palette.secondary)
                    }
                }
                .padding(.horizontal, z(8.5))
                .frame(height: z(22))
                .background(Color(hex: 0x282828).opacity(pickModel ? 1 : 0), in: RoundedRectangle(cornerRadius: z(7)))
            }
            .buttonStyle(HoverButton())
            .help("모델과 생각 깊이 선택")
            .anchorPreference(key: ModelButtonAnchor.self, value: .bounds) { pickModel ? $0 : nil }
            if store.permissionPresets.isEmpty {
                Text("확인 없이 실행")
                    .font(.system(size: z(11))).lineLimit(1)
                    .foregroundStyle(Palette.secondary)
                    .padding(.horizontal, z(8.5))
                    .fixedSize()
                    .help("\(store.engineName)는 도구를 실행하기 전에 묻지 않습니다")
            } else {
                permissionMenu
            }
        }
        .padding(.horizontal, z(6))
        .frame(height: home ? z(29.5) : z(27))
    }

    private var engineButton: some View {
        Button {
            openMenu = pickEngine ? nil : ComposerMenu(kind: .engine, source: source)
        } label: {
            HStack(spacing: z(4)) {
                Text(store.engineName).font(.system(size: z(11))).lineLimit(1)
                Glyph("826b5")
            }
            .padding(.horizontal, z(8.5))
            .frame(height: z(22))
            .background(Color(hex: 0x282828).opacity(pickEngine ? 1 : 0), in: RoundedRectangle(cornerRadius: z(7)))
        }
        .buttonStyle(HoverButton())
        .fixedSize()
        .disabled(!store.canNavigate)
        .opacity(store.canNavigate ? 1 : 0.45)
        .help(store.canNavigate ? "하네스 선택" : store.blockedReason)
        .accessibilityLabel("하네스 \(store.engineName)")
        .anchorPreference(key: ModelButtonAnchor.self, value: .bounds) { pickEngine ? $0 : nil }
    }

    /// One line under the composer: what Return does, or why sending is not possible right now.
    @ViewBuilder private var hintText: some View {
        if store.busy && !store.draft.isEmpty {
            Text("응답이 끝나면 Return으로 보낼 수 있어요")
                .korean(9.5).foregroundStyle(Palette.secondary).lineLimit(1)
        } else if store.busy {
            Text("응답 중 · 멈추려면 ⌘.")
                .korean(9.5).foregroundStyle(Palette.secondary).lineLimit(1)
        } else {
            Text("Return 전송 · Shift+Return 줄바꿈")
                .korean(9.5).foregroundStyle(Palette.muted).lineLimit(1)
        }
    }

    private var permissionMenu: some View {
        Button {
            popUpMenu(store.permissionPresets.map { preset in
                MenuEntry(title: "\(preset.name) · \(preset.detail)", checked: store.permission == preset.id) {
                    Task { await store.selectPermission(preset.id) }
                }
            })
        } label: {
            Text(store.permissionPresets.first { $0.id == store.permission }?.name ?? "권한")
                .font(.system(size: z(11))).lineLimit(1)
                .padding(.horizontal, z(8.5))
                .frame(height: z(22))
        }
        .buttonStyle(HoverButton())
        .fixedSize()
        .disabled(!store.connected || store.busy)
        .help(store.busy ? "응답이 끝난 뒤 권한을 바꿀 수 있습니다" : "도구 실행 권한")
    }

    private func attach(_ asset: String) -> some View {
        icon(asset, title: "파일 첨부", width: 21) { store.pickAttachments() }
            .padding(.leading, home ? -z(6) : 0)
            .disabled(store.busy)
    }

    private var canSend: Bool {
        store.canSend
    }

    private func submitButton(_ asset: String) -> some View {
        Button {
            if store.busy { Task { await store.stop() } }
            else { send() }
        } label: {
            Group {
                if store.stopping { ProgressView().controlSize(.mini).scaleEffect(0.7) }
                else if store.busy { RoundedRectangle(cornerRadius: z(2)).fill(Palette.primary).frame(width: z(9.5), height: z(9.5)) }
                else { Glyph(asset) }
            }
            .frame(width: z(19.5), height: z(19.5))
            .background {
                if home || canSend {
                    RoundedRectangle(cornerRadius: z(5.5))
                        .fill(Palette.accent.opacity(canSend || store.busy ? 1 : 0.36))
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(store.stopping || (!store.busy && !canSend))
        .accessibilityLabel(store.busy ? "응답 중지" : "전송")
        .help(submitHelp)
    }

    private var submitHelp: String {
        if store.busy { return "응답 중지 (⌘.)" }
        if canSend { return "보내기 (Return)" }
        return "메시지를 입력하면 보낼 수 있어요"
    }

    private func send() { Task { await store.send() } }
}

struct TranscriptView: View {
    let store: Workspace
    @State private var followsLatest = true

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: z(16)) {
                    ForEach(store.items) { item in
                        row(item).id(item.id)
                    }
                    if store.busy, !store.stopping, store.items.last?.kind == .user { LoadingDots() }
                    if store.stopping {
                        Text("응답을 중지하는 중…").korean(10).foregroundStyle(Palette.secondary)
                    }
                    Color.clear.frame(height: z(1)).id("latest")
                        .onAppear { followsLatest = true }
                }
                .frame(maxWidth: z(576), alignment: .leading)
                .padding(.horizontal, z(23))
                .padding(.top, z(19))
                .padding(.bottom, z(7))
                .frame(maxWidth: .infinity)
            }
            .onChange(of: store.activeID) { _, _ in followsLatest = true }
            .onChange(of: store.items.count) { _, _ in
                if followsLatest { proxy.scrollTo("latest", anchor: .bottom) }
            }
            .onChange(of: store.items.last?.text.count) { _, _ in
                if followsLatest && store.busy { proxy.scrollTo("latest", anchor: .bottom) }
            }
            .onChange(of: store.focusItemID) { _, id in
                guard let id else { return }
                followsLatest = false
                withAnimation { proxy.scrollTo(id, anchor: .center) }
                store.focusItemID = nil
            }
            .simultaneousGesture(DragGesture().onChanged { _ in followsLatest = false })
            .overlay(alignment: .bottomTrailing) {
                if !followsLatest {
                    Button {
                        followsLatest = true
                        proxy.scrollTo("latest", anchor: .bottom)
                    } label: {
                        Image(systemName: "arrow.down").padding(z(8)).background(Palette.raised, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .padding(z(10))
                    .help("최신 메시지로 이동")
                }
            }
        }
    }

    @ViewBuilder private func row(_ item: TranscriptItem) -> some View {
        switch item.kind {
        case .user:
            VStack(alignment: .trailing, spacing: z(3)) {
                Text(item.text)
                    .korean(11)
                    .textSelection(.enabled)
                    .padding(.horizontal, z(10))
                    .padding(.vertical, z(11))
                    .background(Palette.sidebar, in: RoundedRectangle(cornerRadius: z(12)))
                HStack(spacing: z(1)) {
                    Button {
                        store.draft = item.text
                    } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: z(10)))
                            .frame(width: z(17), height: z(17))
                    }
                    .buttonStyle(HoverButton())
                    .disabled(store.busy || !store.draft.isEmpty)
                    .accessibilityLabel("수정해서 다시 보내기")
                    .help(store.draft.isEmpty ? "입력창으로 불러와 고쳐 보내기" : "입력창을 비운 뒤 사용할 수 있습니다")
                }
                .foregroundStyle(Palette.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.bottom, z(7))
        case .assistant:
            VStack(alignment: .leading, spacing: z(7)) {
                MarkdownMessage(text: item.text)
                if !store.busy || item.id != store.items.last?.id {
                    HStack(spacing: z(1)) {
                        CopyButton(text: item.text, title: "답변 복사", width: 17)
                        icon("7db27", title: "답변 공유", width: 17) { share(item.text) }
                    }
                    .foregroundStyle(Palette.secondary)
                }
            }
        case .tool(let tool):
            ToolLog(activity: tool)
        case .notice:
            Text(item.text).korean(10).foregroundStyle(Palette.secondary)
        }
    }

    private func share(_ text: String) {
        guard let view = NSApp.keyWindow?.contentView else { return }
        let pointer = view.convert(view.window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil)
        NSSharingServicePicker(items: [text]).show(relativeTo: NSRect(origin: pointer, size: NSSize(width: 1, height: 1)), of: view, preferredEdge: .minY)
    }
}

/// Copies text and briefly shows a checkmark so the user can see it worked.
struct CopyButton: View {
    let text: String
    let title: String
    var width: CGFloat = 21
    @State private var copied = false

    var body: some View {
        Button {
            copy(text)
            copied = true
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                copied = false
            }
        } label: {
            Group {
                if copied {
                    Image(systemName: "checkmark")
                        .font(.system(size: z(10), weight: .semibold))
                        .foregroundStyle(Palette.primary)
                } else {
                    Glyph("8c56b")
                }
            }
            .frame(width: z(width), height: z(24))
        }
        .buttonStyle(HoverButton())
        .accessibilityLabel(copied ? "복사됨" : title)
        .help(copied ? "복사됨" : title)
    }
}

struct MarkdownMessage: View {
    let text: String

    enum Block {
        case paragraph(String)
        case heading(Int, String)
        case bullet(String)
        case numbered(Int, String)
        case quote(String)
        case table([[String]])
        case code(String, String)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: z(8)) {
            ForEach(Array(Self.blocks(text).enumerated()), id: \.offset) { _, block in
                view(for: block)
            }
        }
    }

    @ViewBuilder private func view(for block: Block) -> some View {
        switch block {
        case .paragraph(let body):
            inline(body).korean(11).lineSpacing(z(4)).textSelection(.enabled)
        case .heading(let level, let body):
            inline(body).korean(level == 1 ? 15 : level == 2 ? 13 : 12).padding(.top, z(4)).textSelection(.enabled)
        case .bullet(let body):
            HStack(alignment: .firstTextBaseline, spacing: z(6)) {
                Text("•").korean(11).foregroundStyle(Palette.secondary)
                inline(body).korean(11).lineSpacing(z(4)).textSelection(.enabled)
            }
            .padding(.leading, z(4))
        case .numbered(let number, let body):
            HStack(alignment: .firstTextBaseline, spacing: z(6)) {
                Text("\(number).").korean(11).foregroundStyle(Palette.secondary).monospacedDigit()
                inline(body).korean(11).lineSpacing(z(4)).textSelection(.enabled)
            }
            .padding(.leading, z(4))
        case .quote(let body):
            inline(body).korean(11).foregroundStyle(Palette.secondary).lineSpacing(z(4))
                .padding(.leading, z(9))
                .overlay(alignment: .leading) { Rectangle().fill(Palette.border).frame(width: z(2)) }
        case .table(let rows):
            table(rows)
        case .code(let language, let code):
            codeBlock(language: language, code: code)
        }
    }

    /// Inline emphasis, links and code spans. Line breaks are kept as written.
    private func inline(_ body: String) -> Text {
        Text((try? AttributedString(markdown: body, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(body))
    }

    private func table(_ rows: [[String]]) -> some View {
        ScrollView(.horizontal) {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                            inline(cell)
                                .korean(10.5)
                                .fontWeight(rowIndex == 0 ? .semibold : .regular)
                                .textSelection(.enabled)
                        }
                    }
                }
            }
            .padding(z(8))
        }
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: z(7)))
        .overlay { RoundedRectangle(cornerRadius: z(7)).strokeBorder(Palette.line, lineWidth: 0.5).allowsHitTesting(false) }
    }

    private func codeBlock(language: String, code: String) -> some View {
        VStack(alignment: .leading, spacing: z(2)) {
            HStack {
                Text(language.isEmpty ? "코드" : language).korean(9).foregroundStyle(Palette.secondary)
                Spacer()
                CopyButton(text: code, title: "코드 복사", width: 21)
            }
            ScrollView(.horizontal) {
                Text(code).font(.system(size: z(10.5), design: .monospaced)).textSelection(.enabled)
            }
        }
        .padding(z(8))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: z(7)))
        .overlay { RoundedRectangle(cornerRadius: z(7)).strokeBorder(Palette.line, lineWidth: 0.5).allowsHitTesting(false) }
    }

    /// Splits the message into blocks. Fenced code is taken out first; the rest is read line by line.
    static func blocks(_ text: String) -> [Block] {
        var result: [Block] = []
        var paragraph: [String] = []

        func flush() {
            if !paragraph.isEmpty {
                result.append(.paragraph(paragraph.joined(separator: "\n")))
                paragraph = []
            }
        }

        for (index, part) in text.components(separatedBy: "```").enumerated() {
            guard index.isMultiple(of: 2) else {
                let lines = part.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
                let language = lines.count == 2 ? String(lines[0]).trimmingCharacters(in: .whitespaces) : ""
                let code = (lines.count == 2 ? String(lines[1]) : part).trimmingCharacters(in: .newlines)
                flush()
                result.append(.code(language, code))
                continue
            }

            let lines = part.components(separatedBy: "\n")
            var i = 0
            while i < lines.count {
                let line = lines[i]
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                i += 1
                if trimmed.isEmpty { flush(); continue }

                if trimmed.hasPrefix("|") {
                    flush()
                    var rows: [[String]] = []
                    var rowLine = trimmed
                    while true {
                        let cells = cells(of: rowLine)
                        if !isSeparator(cells) { rows.append(cells) }
                        guard i < lines.count else { break }
                        let next = lines[i].trimmingCharacters(in: .whitespaces)
                        guard next.hasPrefix("|") else { break }
                        rowLine = next
                        i += 1
                    }
                    result.append(.table(rows))
                } else if let parsed = heading(trimmed) {
                    flush()
                    result.append(.heading(parsed.0, parsed.1))
                } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("• ") {
                    flush()
                    result.append(.bullet(String(trimmed.dropFirst(2))))
                } else if let parsed = numbered(trimmed) {
                    flush()
                    result.append(.numbered(parsed.0, parsed.1))
                } else if trimmed.hasPrefix(">") {
                    flush()
                    result.append(.quote(String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)))
                } else {
                    paragraph.append(line)
                }
            }
            flush()
        }
        return result
    }

    private static func heading(_ line: String) -> (Int, String)? {
        let hashes = line.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(hashes), line.dropFirst(hashes).first == " " else { return nil }
        return (hashes, line.dropFirst(hashes).trimmingCharacters(in: .whitespaces))
    }

    private static func numbered(_ line: String) -> (Int, String)? {
        let digits = line.prefix(while: \.isNumber)
        guard !digits.isEmpty, let number = Int(digits) else { return nil }
        let rest = line.dropFirst(digits.count)
        guard rest.hasPrefix(". ") || rest.hasPrefix(") ") else { return nil }
        return (number, String(rest.dropFirst(2)))
    }

    private static func cells(of line: String) -> [String] {
        line.trimmingCharacters(in: .whitespaces)
            .split(separator: "|", omittingEmptySubsequences: false)
            .dropFirst()
            .dropLast()
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func isSeparator(_ cells: [String]) -> Bool {
        !cells.isEmpty && cells.allSatisfy { !$0.isEmpty && $0.allSatisfy { "-:".contains($0) } }
    }
}

struct ToolLog: View {
    let activity: ToolActivity
    @State private var expanded = false

    /// Plain-language name for common engine tools. Unknown tools keep their own name.
    static func title(for name: String) -> String {
        switch name {
        case "bash", "terminal", "shell": "명령 실행"
        case "read", "read_file": "파일 읽기"
        case "write", "write_file": "파일 쓰기"
        case "edit", "edit_file", "apply_patch": "파일 수정"
        case "grep", "glob", "search": "검색"
        case "web_fetch", "fetch", "web_search": "웹 조회"
        default: name
        }
    }

    private var statusLine: String {
        let name = Self.title(for: activity.name)
        if !activity.done { return "\(name) 중…" }
        return activity.failed ? "\(name) 실패" : "\(name) 완료"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: z(6)) {
            Button { expanded.toggle() } label: {
                HStack(spacing: z(6)) {
                    if activity.done {
                        Image(systemName: activity.failed ? "exclamationmark.triangle" : "checkmark.circle")
                            .font(.system(size: z(10)))
                    } else {
                        ProgressView().controlSize(.mini).scaleEffect(0.6).frame(width: z(12), height: z(12))
                    }
                    Text(statusLine).korean(11)
                    Glyph(expanded ? "a902b" : "d687d")
                    Spacer()
                }
                .foregroundStyle(activity.failed ? .orange : Palette.secondary)
                .frame(height: z(23))
            }
            .buttonStyle(HoverButton())
            .help("원래 도구 이름: \(activity.name)")
            if expanded {
                VStack(alignment: .leading, spacing: z(7)) {
                    if !activity.input.isEmpty {
                        Text(activity.input)
                            .font(.system(size: z(10.5), design: .monospaced))
                            .foregroundStyle(Palette.primary)
                            .textSelection(.enabled)
                    }
                    if !activity.output.isEmpty {
                        ScrollView([.vertical, .horizontal]) {
                            Text(activity.output)
                                .font(.system(size: z(10), design: .monospaced))
                                .foregroundStyle(Palette.secondary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(height: min(z(195), z(18) + z(CGFloat(activity.output.split(separator: "\n").count * 12))))
                    }
                }
                .padding(z(9))
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.panel, in: RoundedRectangle(cornerRadius: z(8)))
                .overlay { RoundedRectangle(cornerRadius: z(8)).strokeBorder(Palette.line, lineWidth: 0.5).allowsHitTesting(false) }
            }
        }
    }
}

struct DialogCard: View {
    let store: Workspace
    let dialog: EngineDialog
    @State private var answer = ""
    var body: some View {
        VStack(alignment: .leading, spacing: z(7)) {
            Text(dialog.title).korean(12)
            if !dialog.message.isEmpty { Text(dialog.message).korean(10).textSelection(.enabled) }
            HStack {
                if dialog.kind == .confirm {
                    Button("허용") { Task { await store.answer(dialog, with: .confirm(true)) } }
                    Button("거부") { Task { await store.answer(dialog, with: .confirm(false)) } }
                } else if dialog.kind == .select {
                    ForEach(dialog.options, id: \.self) { option in
                        Button(option) { Task { await store.answer(dialog, with: .value(option)) } }
                    }
                    Button("취소") { Task { await store.answer(dialog, with: .cancel) } }
                } else {
                    if dialog.secret { SecureField(dialog.placeholder, text: $answer) }
                    else if dialog.kind == .editor { TextEditor(text: $answer).frame(minHeight: z(55)) }
                    else { TextField(dialog.placeholder, text: $answer) }
                    Button("확인") { Task { await store.answer(dialog, with: .value(answer)) } }.disabled(answer.isEmpty)
                    Button("취소") { Task { await store.answer(dialog, with: .cancel) } }
                }
            }
            .controlSize(.small)
            .korean(10)
        }
        .padding(z(9))
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { answer = dialog.prefill }
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: z(9)))
        .overlay { RoundedRectangle(cornerRadius: z(9)).strokeBorder(Palette.border, lineWidth: 0.6).allowsHitTesting(false) }
    }
}
