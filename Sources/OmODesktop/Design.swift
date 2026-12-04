import AppKit
import CoreText
import SwiftUI

/// UI zoom. Sizes are multiplied by it and drawn natively; scaling the finished view blurs text.
@Observable final class UIScale {
    static let shared = UIScale()
    var value = CGFloat(UserDefaults.standard.object(forKey: "uiZoomPercent") as? Int ?? 100) / 100
}

/// A design-size length at the current zoom. Views that call it redraw when the zoom changes.
func z(_ length: CGFloat) -> CGFloat { length * UIScale.shared.value }

enum Palette {
    static let background = Color(hex: 0x191919)
    static let sidebar = Color(hex: 0x252525)
    static let raised = Color(hex: 0x2e2e2e)
    static let panel = Color(hex: 0x202020)
    static let line = Color(hex: 0x363636)
    static let border = Color(hex: 0x424242)
    static let selected = Color(hex: 0x444444)
    static let primary = Color(hex: 0xededed)
    static let secondary = Color(hex: 0xa0a0a0)
    static let muted = Color(hex: 0x808080)
    static let accent = Color(hex: 0x6351cb)
    static let blue = Color(hex: 0x4196ff)
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

enum DesignAsset {
    static let root: URL = {
        if let packaged = Bundle.main.resourceURL?.appending(path: "Assets"),
           FileManager.default.fileExists(atPath: packaged.path) { return packaged }
        return Bundle.module.resourceURL!.appending(path: "Assets")
    }()
    static var images: [String: NSImage] = [:]
    static let fontName: String = {
        let url = root.appending(path: "NotoSansKR.ttf")
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        return NSFont(name: "NotoSansKR-Regular", size: 11)?.fontName ?? "AppleSDGothicNeo-Regular"
    }()

    @MainActor static func image(_ name: String) -> NSImage {
        if let image = images[name] { return image }
        let image = NSImage(contentsOf: root.appending(path: name + ".svg")) ?? NSImage()
        images[name] = image
        return image
    }
}

extension View {
    func korean(_ size: CGFloat = 11) -> some View {
        font(.custom(DesignAsset.fontName, fixedSize: z(size)))
    }
}

struct Glyph: View {
    let id: String
    init(_ id: String) { self.id = id }
    var body: some View {
        let image = DesignAsset.image(id)
        Image(nsImage: image)
            .resizable()
            .frame(width: z(image.size.width / 2), height: z(image.size.height / 2))
            .accessibilityHidden(true)
    }
}

struct HoverButton: ButtonStyle {
    var selected = false
    var radius: CGFloat = 7
    func makeBody(configuration: Configuration) -> some View {
        HoverBody(label: configuration.label, pressed: configuration.isPressed, selected: selected, radius: radius)
    }

    private struct HoverBody<Label: View>: View {
        let label: Label
        let pressed: Bool
        let selected: Bool
        let radius: CGFloat
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            label
                .contentShape(Rectangle())
                .background {
                    RoundedRectangle(cornerRadius: z(radius))
                        .fill(selected ? Palette.selected : .white.opacity(enabled && (hovering || pressed) ? (pressed ? 0.12 : 0.07) : 0))
                }
                .onHover { hovering = $0 }
        }
    }
}

struct MenuEntry {
    let title: String
    var checked = false
    let action: () -> Void
}

@MainActor func popUpMenu(_ entries: [MenuEntry]) {
    let menu = NSMenu()
    for entry in entries {
        let item = NSMenuItem(title: entry.title, action: #selector(MenuTarget.run), keyEquivalent: "")
        let target = MenuTarget(entry.action)
        item.target = target
        item.representedObject = target
        item.state = entry.checked ? .on : .off
        menu.addItem(item)
    }
    menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
}

private final class MenuTarget: NSObject {
    let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func run() { action() }
}

struct Rule: View {
    var body: some View { Rectangle().fill(Palette.line).frame(height: z(0.5)) }
}

struct PromptEditor: NSViewRepresentable {
    @Binding var text: String
    /// Reports the wrapped content height so the composer can grow with long lines.
    var onHeight: (CGFloat) -> Void = { _ in }
    var submit: () -> Void
    var fontSize = z(11)

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        let field = InputView()
        field.delegate = context.coordinator
        field.drawsBackground = false
        field.isRichText = false
        field.allowsUndo = true
        field.font = NSFont(name: DesignAsset.fontName, size: fontSize) ?? .systemFont(ofSize: fontSize)
        field.textColor = NSColor(srgbRed: 0.93, green: 0.93, blue: 0.93, alpha: 1)
        field.insertionPointColor = field.textColor ?? .white
        field.isAutomaticQuoteSubstitutionEnabled = false
        field.isAutomaticDashSubstitutionEnabled = false
        field.isAutomaticTextReplacementEnabled = false
        field.textContainerInset = .zero
        field.textContainer?.lineFragmentPadding = 0
        field.textContainer?.widthTracksTextView = true
        field.isVerticallyResizable = true
        field.isHorizontallyResizable = false
        field.autoresizingMask = [.width]
        field.setAccessibilityLabel("메시지 입력")
        field.onLayout = { [weak field, weak coordinator = context.coordinator] in
            if let field { coordinator?.report(field) }
        }
        scroll.documentView = field
        return scroll
    }

    func updateNSView(_ view: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let field = view.documentView as? InputView else { return }
        if field.string != text, !field.hasMarkedText() {
            field.string = text
            context.coordinator.report(field)
        }
        field.submit = submit
        if field.font?.pointSize != fontSize {
            field.font = NSFont(name: DesignAsset.fontName, size: fontSize) ?? .systemFont(ofSize: fontSize)
            context.coordinator.report(field)
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: PromptEditor
        init(_ parent: PromptEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextView else { return }
            parent.text = field.string
            report(field)
        }

        func report(_ field: NSTextView) {
            guard let layout = field.layoutManager, let container = field.textContainer else { return }
            layout.ensureLayout(for: container)
            let height = layout.usedRect(for: container).height + field.textContainerInset.height * 2
            let callback = parent.onHeight
            DispatchQueue.main.async { callback(height) }
        }
    }

    final class InputView: NSTextView {
        var submit: (() -> Void)?
        var onLayout: (() -> Void)?

        override func keyDown(with event: NSEvent) {
            if [36, 76].contains(event.keyCode), !event.modifierFlags.contains(.shift), !hasMarkedText() {
                submit?()
            } else { super.keyDown(with: event) }
        }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            if [36, 76].contains(event.keyCode), event.modifierFlags.contains(.command),
               window?.firstResponder === self, !hasMarkedText() {
                submit?()
                return true
            }
            return super.performKeyEquivalent(with: event)
        }

        // Width changes re-wrap the text, so the height must be re-measured.
        override func layout() {
            super.layout()
            onLayout?()
        }
    }
}

struct LoadingDots: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()
    private let firstOpacity = [(0.0, 0.95), (0.14222, 0.26), (0.26667, 0.95), (0.4, 0.26),
                                (0.53333, 0.95), (0.66667, 0.26), (0.8, 0.95), (0.93333, 0.26), (1, 0.95)]
    private let secondOpacity = [(0.0, 0.28), (0.14222, 0.95), (0.26667, 0.28), (0.4, 0.95),
                                 (0.53333, 0.28), (0.66667, 0.95), (0.8, 0.28), (0.93333, 0.95), (1, 0.95)]
    private let firstOffset = [(0.0, 0.0), (0.11111, -2), (0.27556, 0), (0.39111, -2),
                               (0.53333, 0), (0.64889, -2), (0.79556, 0), (0.90222, -2), (1, 0)]
    private let secondOffset = [(0.0, 0.0), (0.14222, 0), (0.24889, -2), (0.39556, 0),
                                (0.50667, -2), (0.66222, 0), (0.77778, -2), (0.92889, 0), (1, 0)]

    var body: some View {
        // The text label is always shown, so the status is clear with or without motion.
        HStack(spacing: z(6)) {
            TimelineView(.animation(paused: reduceMotion)) { clock in
                let time = max(0, clock.date.timeIntervalSince(start)).truncatingRemainder(dividingBy: 2.25) / 2.25
                HStack(spacing: z(3)) {
                    dot("99a45", time: time, opacity: firstOpacity, offset: firstOffset)
                    dot("d67d2", time: time, opacity: secondOpacity, offset: secondOffset)
                }
            }
            .frame(height: z(12))
            Text("응답 생성 중").korean(10).foregroundStyle(Palette.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("응답 생성 중")
    }

    private func dot(_ id: String, time: Double, opacity: [(Double, Double)], offset: [(Double, Double)]) -> some View {
        Glyph(id)
            .opacity(reduceMotion ? 1 : sample(opacity, at: time))
            .offset(y: reduceMotion ? 0 : sample(offset, at: time))
    }

    private func sample(_ frames: [(Double, Double)], at time: Double) -> Double {
        guard let end = frames.indices.dropFirst().first(where: { frames[$0].0 >= time }) else {
            return frames.last?.1 ?? 0
        }
        let (startTime, startValue) = frames[end - 1]
        let (endTime, endValue) = frames[end]
        let fraction = UnitCurve.easeInOut.value(at: (time - startTime) / (endTime - startTime))
        return startValue + (endValue - startValue) * fraction
    }
}

struct AppWindow: NSViewRepresentable {
    @Binding var trafficLightTrailingEdge: CGFloat
    let zoom: CGFloat

    func makeNSView(context: Context) -> WindowConfiguration {
        let view = WindowConfiguration()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: WindowConfiguration, context: Context) {
        view.onTrafficLightLayout = { trafficLightTrailingEdge = $0 }
        view.barHeight = 34 * zoom
    }

    final class WindowConfiguration: NSView {
        var onTrafficLightLayout: ((CGFloat) -> Void)?
        var barHeight: CGFloat = 34 {
            didSet { if barHeight != oldValue { updateTrafficLights() } }
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            NotificationCenter.default.removeObserver(self)
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isMovableByWindowBackground = true

            let notifications = NotificationCenter.default
            for name in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification,
                         NSWindow.didResizeNotification, NSWindow.didBecomeKeyNotification] {
                notifications.addObserver(self, selector: #selector(windowFullScreenDidChange), name: name, object: window)
            }
            updateTrafficLights()
        }

        @objc private func windowFullScreenDidChange(_ notification: Notification) {
            updateTrafficLights()
        }

        private func updateTrafficLights() {
            guard let window else { return }
            if !window.styleMask.contains(.fullScreen) {
                for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                    window.standardWindowButton(button)?.isHidden = false
                }
            }

            // Read the native layout after the title bar has been placed.
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window, self.window === window else { return }
                let trailingEdge: CGFloat
                if !window.styleMask.contains(.fullScreen), let zoom = window.standardWindowButton(.zoomButton) {
                    self.placeTrafficLights(in: window)
                    trailingEdge = zoom.convert(zoom.bounds, to: nil).maxX
                } else {
                    trailingEdge = 0
                }
                self.onTrafficLightLayout?(trailingEdge)
            }
        }

        private func placeTrafficLights(in window: NSWindow) {
            let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
                .compactMap { window.standardWindowButton($0) }
            // The title bar container must grow too, or the moved buttons stop receiving clicks.
            guard let container = buttons.first?.superview?.superview else { return }
            var frame = container.frame
            frame.size.height = barHeight
            frame.origin.y = window.frame.height - barHeight
            container.frame = frame
            for (index, button) in buttons.enumerated() {
                button.setFrameOrigin(NSPoint(x: 13 + CGFloat(index) * 20, y: (barHeight - button.frame.height) / 2))
            }
        }
    }
}
