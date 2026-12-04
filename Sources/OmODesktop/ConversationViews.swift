import AppKit
import SwiftUI

struct ComposerView: View {
    @Bindable var store: Workspace
    let home: Bool
    let chooseFolder: () -> Void
    @Binding var openMenu: ModelMenuSource?
    var source = ModelMenuSource.main

    private var pickModel: Bool { openMenu == source }

    private let permissions = [("auto", "자동"), ("ask", "확인 후 실행"), ("read-only", "읽기 전용"), ("workspace", "작업 폴더"), ("accept-edits", "편집 허용"), ("full-access", "전체 접근")]

    var body: some View {
        VStack(spacing: 0) {
            if home {
                VStack(spacing: 0) {
                    attachmentRow
                    editor.frame(minHeight: 29, maxHeight: 43)
                    Spacer(minLength: 0)
                    HStack {
                        attach("18c96")
                        Spacer()
                        submitButton("562c9")
                    }
                }
                .padding(.top, 8.5)
                .padding(.leading, 12)
                .padding(.trailing, 10.5)
                .padding(.bottom, 7.5)
                .frame(height: store.attachments.isEmpty ? 81 : 105)
                .background { composerBackground }
            } else {
                VStack(spacing: 2) {
                    attachmentRow
                    HStack(spacing: 5) {
                        if store.mode == .code { attach("669f4") }
                        editor
                            .frame(height: store.draft.contains("\n") ? 53 : 17)
                            .padding(.vertical, 6)
                        submitButton("62696")
                    }
                }
                .padding(.horizontal, 10)
                .frame(minHeight: 35)
                .background { composerBackground }
            }
            rail
        }
    }

    private var composerBackground: some View {
        RoundedRectangle(cornerRadius: 11.5)
            .fill(Palette.raised)
            .overlay { RoundedRectangle(cornerRadius: 11.5).strokeBorder(Palette.border, lineWidth: 0.6) }
    }

    private var editor: some View {
        ZStack(alignment: .topLeading) {
            if store.draft.isEmpty {
                Text(home ? "오늘 어떤 도움을 드릴까요?" : "답글")
                    .korean(11)
                    .foregroundStyle(Palette.muted)
                    .allowsHitTesting(false)
                    .padding(.top, 0.5)
            }
            PromptEditor(text: $store.draft) { if canSend { send() } }
                .accessibilityLabel(home ? "오늘 어떤 도움을 드릴까요?" : "답글")
                .accessibilityHint(editorHint)
        }
    }

    private var attachmentRow: some View {
        Group {
            if !store.attachments.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 5) {
                        ForEach(store.attachments, id: \.self) { file in
                            Button {
                                store.attachments.removeAll { $0 == file }
                            } label: {
                                HStack(spacing: 4) {
                                    Glyph("571c7")
                                    Text(file.lastPathComponent).korean(9).lineLimit(1)
                                    Image(systemName: "xmark").font(.system(size: 7))
                                }
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(Palette.selected, in: RoundedRectangle(cornerRadius: 5))
                            }
                            .buttonStyle(.plain)
                            .help("첨부 제거")
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .padding(.vertical, 3)
            }
        }
    }

    private var rail: some View {
        HStack(spacing: 3) {
            if home {
                Button(action: chooseFolder) {
                    HStack(spacing: 5) {
                        Text(store.hasChosenDirectory ? store.directory.lastPathComponent : "프로젝트 또는 폴더")
                            .korean(10.5).lineLimit(1)
                        Glyph("826b5")
                    }
                    .padding(.horizontal, 6)
                    .frame(height: 23)
                }
                .buttonStyle(HoverButton())
                .disabled(!store.canNavigate)
                Spacer(minLength: 4)
            } else {
                if store.mode == .chat {
                    attach("669f4")
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([store.directory])
                    } label: {
                        Glyph("fb9a8").frame(width: 24, height: 21)
                    }
                    .buttonStyle(HoverButton())
                    .help(store.directory.path)
                }
                Spacer(minLength: 2)
                if store.mode == .chat {
                    Text("OmO의 답변과 실행 결과를 확인하세요.")
                        .korean(9.5)
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 2)
            }
            Button {
                openMenu = pickModel ? nil : source
            } label: {
                HStack(spacing: 4) {
                    Text(store.currentModel?.name ?? (store.opening ? "연결 중" : "모델 연결"))
                        .font(.system(size: 11)).lineLimit(1)
                    if let label = ModelPicker.levels.first(where: { $0.0 == store.effort })?.1, store.effort != "off" {
                        Text(label).korean(10).foregroundStyle(Palette.secondary)
                    }
                }
                .padding(.horizontal, 8.5)
                .frame(height: 22)
                .background(Color(hex: 0x282828).opacity(pickModel ? 1 : 0), in: RoundedRectangle(cornerRadius: 7))
            }
            .buttonStyle(HoverButton())
            .anchorPreference(key: ModelButtonAnchor.self, value: .bounds) { pickModel ? $0 : nil }
            Menu {
                ForEach(permissions, id: \.0) { preset in
                    Button {
                        Task { await store.selectPermission(preset.0) }
                    } label: {
                        if store.permission == preset.0 { Label(preset.1, systemImage: "checkmark") }
                        else { Text(preset.1) }
                    }
                }
            } label: {
                Text(permissions.first(where: { $0.0 == store.permission })?.1 ?? "자동")
                    .korean(10).fontWeight(.regular).lineLimit(1)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(!store.connected || store.busy)
            .help("도구 실행 권한")
        }
        .padding(.horizontal, 6)
        .frame(height: home ? 29.5 : 27)
    }

    private func attach(_ asset: String) -> some View {
        icon(asset, title: "파일 첨부", width: 21) { store.pickAttachments() }
            .padding(.leading, home ? -6 : 0)
            .disabled(store.busy)
    }

    private var canSend: Bool {
        store.canSend
    }

    /// Tells screen reader users why Return does or does not send right now.
    private var editorHint: String {
        if !store.connected { return "엔진이 연결되면 입력한 메시지를 보낼 수 있습니다." }
        if store.busy { return "응답이 끝난 뒤 보낼 수 있습니다." }
        if canSend { return "Return을 누르면 전송합니다. Shift+Return은 줄바꿈입니다." }
        return "메시지를 입력하세요."
    }

    private func submitButton(_ asset: String) -> some View {
        Button {
            if store.busy { Task { await store.stop() } }
            else { send() }
        } label: {
            Group {
                if store.stopping { ProgressView().controlSize(.mini).scaleEffect(0.7) }
                else if store.busy { RoundedRectangle(cornerRadius: 2).fill(Palette.primary).frame(width: 9.5, height: 9.5) }
                else { Glyph(asset) }
            }
            .frame(width: 19.5, height: 19.5)
            .background {
                if home || canSend {
                    RoundedRectangle(cornerRadius: 5.5)
                        .fill(Palette.accent.opacity(canSend || store.busy ? 1 : 0.36))
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(store.stopping || (!store.busy && !canSend))
        .accessibilityLabel(store.busy ? "응답 중지" : "전송")
        .help(store.busy ? "응답 중지" : "전송")
    }

    private func send() { Task { await store.send() } }
}

struct TranscriptView: View {
    let store: Workspace
    @State private var followsLatest = true

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(store.items) { item in
                        row(item).id(item.id)
                    }
                    if store.busy, !store.stopping, store.items.last?.kind == .user { LoadingDots() }
                    if store.stopping {
                        Text("응답을 중지하는 중…").korean(10).foregroundStyle(Palette.secondary)
                    }
                    Color.clear.frame(height: 1).id("latest")
                        .onAppear { followsLatest = true }
                }
                .frame(maxWidth: 576, alignment: .leading)
                .padding(.horizontal, 23)
                .padding(.top, 19)
                .padding(.bottom, 7)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: store.activeID) { _, _ in followsLatest = true }
            .onChange(of: store.items.count) { _, _ in
                if followsLatest { proxy.scrollTo("latest", anchor: .bottom) }
            }
            .onChange(of: store.items.last?.text.count) { _, _ in
                if followsLatest && store.busy { proxy.scrollTo("latest", anchor: .bottom) }
            }
            .simultaneousGesture(DragGesture().onChanged { _ in followsLatest = false })
            .overlay(alignment: .bottomTrailing) {
                if !followsLatest {
                    Button {
                        followsLatest = true
                        proxy.scrollTo("latest", anchor: .bottom)
                    } label: {
                        Image(systemName: "arrow.down").padding(8).background(Palette.raised, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .padding(10)
                    .help("최신 메시지")
                }
            }
        }
    }

    @ViewBuilder private func row(_ item: TranscriptItem) -> some View {
        switch item.kind {
        case .user:
            Text(item.text)
                .korean(11)
                .textSelection(.enabled)
                .padding(.horizontal, 10)
                .padding(.vertical, 11)
                .background(Palette.sidebar, in: RoundedRectangle(cornerRadius: 12))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.bottom, 7)
        case .assistant:
            VStack(alignment: .leading, spacing: 7) {
                MarkdownMessage(text: item.text)
                if !store.busy || item.id != store.items.last?.id {
                    HStack(spacing: 1) {
                        icon("8c56b", title: "답변 복사", width: 17) { copy(item.text) }
                        icon("7db27", title: "답변 공유", width: 17) { share(item.text) }
                        FavoriteButton(on: store.favorites.contains(item.id)) { store.toggleFavorite(item.id) }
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

/// The favorite flag lives in `Workspace`, so it survives the row scrolling out of a LazyVStack.
private struct FavoriteButton: View {
    let on: Bool
    let toggle: () -> Void
    var body: some View {
        icon("482c9", title: on ? "좋아요 취소" : "좋아요", width: 17, selected: on, action: toggle)
    }
}

struct MarkdownMessage: View {
    let text: String
    private var blocks: [String] { text.components(separatedBy: "```") }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                if index.isMultiple(of: 2) {
                    let body = block.trimmingCharacters(in: .newlines)
                    if !body.isEmpty {
                        Text((try? AttributedString(markdown: body, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(body))
                            .korean(11)
                            .lineSpacing(4)
                            .textSelection(.enabled)
                    }
                } else {
                    let lines = block.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
                    let code = lines.count == 2 ? String(lines[1]).trimmingCharacters(in: .newlines) : block
                    VStack(alignment: .leading, spacing: 2) {
                        if lines.count == 2 {
                            HStack {
                                Text(lines[0].isEmpty ? "코드" : String(lines[0])).korean(9).foregroundStyle(Palette.secondary)
                                Spacer()
                                icon("8c56b", title: "코드 복사", width: 21) { copy(code) }
                            }
                        }
                        ScrollView(.horizontal) {
                            Text(code).font(.system(size: 10.5, design: .monospaced)).textSelection(.enabled)
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Palette.panel, in: RoundedRectangle(cornerRadius: 7))
                    .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(Palette.line, lineWidth: 0.5).allowsHitTesting(false) }
                }
            }
        }
    }
}

struct ToolLog: View {
    let activity: ToolActivity
    @State private var expanded = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { expanded.toggle() } label: {
                HStack(spacing: 6) {
                    Text(activity.done ? (activity.failed ? "\(activity.name) 실패" : "\(activity.name) 사용함") : "\(activity.name) 실행 중")
                        .korean(11)
                    Glyph(expanded ? "a902b" : "d687d")
                    Spacer()
                }
                .foregroundStyle(activity.failed ? .orange : Palette.secondary)
                .frame(height: 23)
            }
            .buttonStyle(HoverButton())
            if expanded {
                VStack(alignment: .leading, spacing: 7) {
                    if !activity.input.isEmpty {
                        Text(activity.input)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(Palette.primary)
                            .textSelection(.enabled)
                    }
                    if !activity.output.isEmpty {
                        ScrollView([.vertical, .horizontal]) {
                            Text(activity.output)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(Palette.secondary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(height: min(195, 18 + CGFloat(activity.output.split(separator: "\n").count * 12)))
                    }
                }
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.panel, in: RoundedRectangle(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.line, lineWidth: 0.5).allowsHitTesting(false) }
            }
        }
    }
}

struct DialogCard: View {
    let store: Workspace
    let dialog: EngineDialog
    @State private var answer = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(dialog.title).korean(12)
            if !dialog.message.isEmpty { Text(dialog.message).korean(10).textSelection(.enabled) }
            HStack {
                if dialog.method == "confirm" {
                    Button("허용") { Task { await store.answer(dialog, confirmed: true) } }
                    Button("거부") { Task { await store.answer(dialog, confirmed: false) } }
                } else if dialog.method == "select" {
                    ForEach(dialog.options, id: \.self) { option in
                        Button(option) { Task { await store.answer(dialog, with: option) } }
                    }
                    Button("취소") { Task { await store.answer(dialog) } }
                } else {
                    if dialog.secret { SecureField(dialog.placeholder, text: $answer) }
                    else if dialog.method == "editor" { TextEditor(text: $answer).frame(minHeight: 55) }
                    else { TextField(dialog.placeholder, text: $answer) }
                    Button("확인") { Task { await store.answer(dialog, with: answer) } }.disabled(answer.isEmpty)
                    Button("취소") { Task { await store.answer(dialog) } }
                }
            }
            .controlSize(.small)
            .korean(10)
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { answer = dialog.prefill }
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: 9))
        .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Palette.border, lineWidth: 0.6).allowsHitTesting(false) }
    }
}
