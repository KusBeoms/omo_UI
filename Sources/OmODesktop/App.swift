import AppKit
import SwiftUI

@main
struct OmODesktopApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var workspace = Workspace()
    @AppStorage("sidebarVisible") private var sidebar = false
    @AppStorage("uiZoomPercent") private var zoomPercent = 100

    private let zoomRange = 80...140
    private let zoomStep = 10

    private var zoom: CGFloat { CGFloat(zoomPercent) / 100 }

    var body: some Scene {
        Window("OmO", id: "main") {
            GeometryReader { viewport in
                DesktopView(store: workspace, zoom: zoom)
                    .frame(width: viewport.size.width / zoom, height: viewport.size.height / zoom)
                    .scaleEffect(zoom, anchor: .topLeading)
                    .frame(width: viewport.size.width, height: viewport.size.height, alignment: .topLeading)
                    .clipped()
            }
                .frame(minWidth: 620, minHeight: 450)
                .ignoresSafeArea()
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in workspace.close() }
        }
        .defaultSize(width: 1024, height: 642)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("새 대화") { workspace.newConversation() }.keyboardShortcut("n")
                Button("프로젝트 폴더 열기…") { workspace.pickFolder() }.keyboardShortcut("o")
            }
            CommandGroup(after: .appSettings) {
                Button("설정…") { NotificationCenter.default.post(name: .showOmOSettings, object: nil) }.keyboardShortcut(",")
            }
            CommandGroup(after: .toolbar) {
                Button("사이드바 토글") { withAnimation(.easeInOut(duration: 0.23)) { sidebar.toggle() } }
                    .keyboardShortcut("b")
                Divider()
                Button("원본 크기 복원") { zoomPercent = 100 }
                    .keyboardShortcut("0", modifiers: .command)
                Divider()
                Button("UI 확대") { zoomPercent = min(zoomPercent + zoomStep, zoomRange.upperBound) }
                    .keyboardShortcut("=")
                    .disabled(zoomPercent >= zoomRange.upperBound)
                Button("UI 축소") { zoomPercent = max(zoomPercent - zoomStep, zoomRange.lowerBound) }
                    .keyboardShortcut("-")
                    .disabled(zoomPercent <= zoomRange.lowerBound)
            }
            CommandMenu("대화") {
                Button("검색…") { NotificationCenter.default.post(name: .showOmOSearch, object: nil) }.keyboardShortcut("k")
                Button("대화 이름 바꾸기…") { NotificationCenter.default.post(name: .renameOmOConversation, object: nil) }.keyboardShortcut("r")
                Button("이전") { workspace.goBack() }.keyboardShortcut("[")
                Button("다음") { workspace.goForward() }.keyboardShortcut("]")
                Button("응답 중지") { Task { await workspace.stop() } }.keyboardShortcut(".", modifiers: .command)
            }
        }
    }
}

extension Notification.Name {
    static let showOmOSettings = Notification.Name("showOmOSettings")
    static let showOmOSearch = Notification.Name("showOmOSearch")
    static let renameOmOConversation = Notification.Name("renameOmOConversation")
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
}
