import SwiftUI

/// Which composer opened the model menu; the side chat has its own composer.
enum ModelMenuSource { case main, side }

/// Position of the composer's model button, so the menu can be drawn above the whole window content.
struct ModelButtonAnchor: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}

/// Figma 39:5382 (메뉴), 39:5717 (노력), 39:5892 (더 많은 모델). Figma values are 2x.
struct ModelPicker: View {
    static let levels = [("off", "끄기"), ("minimal", "최소"), ("low", "낮음"), ("medium", "중간"), ("high", "높음"), ("xhigh", "아주 높음"), ("max", "최대")]
    private static let families = [("fable", "가장 어려운 과제를 위해"), ("opus", "복잡한 작업과 일상 업무를 위해"),
                                   ("sonnet", "간단한 작업에 가장 효율적"), ("haiku", "가장 빠른 답변")]
    private static let width: CGFloat = 327.5

    enum Submenu { case effort, more }

    let models: [OmoModel]
    let current: OmoModel?
    let effort: String
    let busy: Bool
    /// The model button in the coordinate space of `bounds`.
    let button: CGRect
    let bounds: CGSize
    let selectModel: (OmoModel) -> Void
    let selectEffort: (String) -> Void
    let openSettings: () -> Void
    @State var submenu: Submenu?
    @State private var filter = ""
    @FocusState private var searchFocused: Bool

    /// The newest model of each family in the design's order, topped up with the others.
    private var featured: [OmoModel] {
        var result = Self.families.compactMap { family, _ in
            models.filter { $0.name.localizedCaseInsensitiveContains(family) }
                .max { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        for model in models where result.count < 4 && !result.contains(where: { $0.id == model.id }) {
            result.append(model)
        }
        if let current, !result.contains(where: { $0.id == current.id }) {
            if result.count >= 4 { result.removeLast() }
            result.append(current)
        }
        return result
    }

    private func subtitle(_ model: OmoModel) -> String {
        guard let description = Self.families.first(where: { model.name.localizedCaseInsensitiveContains($0.0) })?.1 else { return model.provider }
        return "\(model.provider) · \(description)"
    }

    var body: some View {
        let shown = featured
        // Four rows give the design's 253.5pt; fewer models make a shorter menu.
        let height = 109.5 + CGFloat(shown.count) * 36
        let x = max(4, min(button.maxX, bounds.width - 4) - Self.width)
        let y = max(4, button.minY - 3 - height)
        ZStack(alignment: .topLeading) {
            main(shown)
                .frame(width: Self.width, height: height, alignment: .top)
                .modifier(MenuSurface())
                .offset(x: x, y: y)
            if let submenu {
                let others = models.filter { model in !shown.contains { $0.id == model.id } }
                let size = submenu == .effort ? effortSize : moreSize(others.count)
                let right = x + Self.width + 1.5
                let side = right + size.width <= bounds.width - 4 ? right : max(4, x - size.width - 1.5)
                // Rows sit 36pt apart, so the submenu follows its parent row.
                let top = y + (submenu == .effort ? 10.5 : 41.5) + CGFloat(shown.count) * 36
                Group {
                    if submenu == .effort { effortMenu }
                    else { moreMenu(others) }
                }
                .frame(width: size.width, height: size.height, alignment: .top)
                .modifier(MenuSurface())
                .offset(x: side, y: max(4, min(top, bounds.height - size.height - 4)))
            }
        }
        .frame(width: bounds.width, height: bounds.height, alignment: .topLeading)
    }

    private func main(_ shown: [OmoModel]) -> some View {
        VStack(spacing: 0) {
            ForEach(shown) { model in
                Button { selectModel(model) } label: {
                    HStack(spacing: 4) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(model.name).font(.system(size: 11)).lineLimit(1).frame(height: 15.5)
                            Text(subtitle(model))
                                .korean(9.5).foregroundStyle(Palette.secondary).lineLimit(1).frame(height: 13.5)
                        }
                        Spacer(minLength: 0)
                        if model.id == current?.id { Glyph("7fd44") }
                    }
                    .padding(.leading, 6)
                    .padding(.trailing, 6.5)
                    .frame(height: 35)
                }
                .buttonStyle(MenuRow())
                .disabled(busy)
                .accessibilityAddTraits(model.id == current?.id ? .isSelected : [])
                .padding(.horizontal, 5.75)
                .padding(.bottom, 1)
            }
            divider.padding(.top, 4.75)
            parentRow("생각 깊이", detail: Self.levels.first { $0.0 == effort }?.1 ?? "", target: .effort, height: 28.5)
            divider
            parentRow("더 많은 모델", detail: "", target: .more, height: 28)
            divider
            Button(action: openSettings) {
                Text("연결된 제공자의 모델을 선택하세요.")
                    .korean(9.5).foregroundStyle(Palette.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 13)
                    .padding(.horizontal, 6)
            }
            .buttonStyle(MenuRow())
            .padding(.horizontal, 5.75)
            .padding(.top, 6.5)
        }
        .padding(.top, 1.75)
    }

    private var divider: some View {
        Rectangle().fill(Color(hex: 0x4b4b4b)).frame(height: 0.5).padding(.horizontal, 11.75)
    }

    private func parentRow(_ title: String, detail: String, target: Submenu, height: CGFloat) -> some View {
        Button {
            filter = ""
            submenu = submenu == target ? nil : target
        } label: {
            HStack(spacing: 6.5) {
                Text(title).korean(10.5)
                Spacer(minLength: 0)
                if !detail.isEmpty { Text(detail).korean(9.5).foregroundStyle(Palette.secondary) }
                Glyph("d47b7")
            }
            .padding(.leading, 8)
            .padding(.trailing, 8.5)
            .frame(height: 22)
        }
        .buttonStyle(MenuRow(selected: submenu == target))
        .padding(.horizontal, 3.75)
        .frame(height: height)
    }

    private var supportedLevels: [(String, String)] {
        guard let current else { return [] }
        return Self.levels.filter { current.levels.contains($0.0) || $0.0 == effort }
    }

    private var effortSize: CGSize {
        CGSize(width: 252, height: 43 + CGFloat(supportedLevels.count) * 22)
    }

    private var effortMenu: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("생각 깊이를 높이면 더 깊이 검토하지만 응답이 느려질 수 있습니다.")
                .korean(9).foregroundStyle(Palette.secondary)
                .frame(height: 13)
                .padding(.horizontal, 11.75)
                .padding(.top, 6.25)
                .padding(.bottom, 17)
            ForEach(supportedLevels, id: \.0) { level in
                Button { selectEffort(level.0) } label: {
                    HStack(spacing: 5) {
                        Text(level.1).korean(10.5)
                        if level.0 == "medium" { pill("추천", size: 7.5, text: 0xb5b5b5, fill: 0x3b3b3b) }
                        if level.0 == "max" { pill("⚠ 5× 이상 사용량", size: 8, text: 0xefa72b, fill: 0x463b29) }
                        Spacer(minLength: 0)
                        if level.0 == effort { Glyph("7fd44") }
                    }
                    .padding(.leading, 8.5)
                    .padding(.trailing, 8.5)
                    .frame(height: 22)
                }
                .buttonStyle(MenuRow())
                .disabled(busy)
                .accessibilityAddTraits(level.0 == effort ? .isSelected : [])
                .padding(.horizontal, 3.25)
            }
        }
    }

    private func pill(_ title: String, size: CGFloat, text: UInt32, fill: UInt32) -> some View {
        Text(title).korean(size).foregroundStyle(Color(hex: text))
            .padding(.horizontal, 5)
            .frame(height: 14)
            .background(Color(hex: fill), in: Capsule())
    }

    private var searchable: Bool { models.count > 13 }

    private func moreSize(_ count: Int) -> CGSize {
        CGSize(width: 280, height: min(208, 10 + CGFloat(max(1, count)) * 22) + (searchable ? 28 : 0))
    }

    private func moreMenu(_ others: [OmoModel]) -> some View {
        let matches = others.filter {
            filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter) || $0.provider.localizedCaseInsensitiveContains(filter)
        }
        return VStack(spacing: 0) {
            // Not in the design: real provider lists can be too long to scroll through.
            if searchable {
                TextField("모델 또는 제공자 검색", text: $filter)
                    .textFieldStyle(.plain).korean(10)
                    .focused($searchFocused)
                    .padding(.horizontal, 11.75)
                    .frame(height: 28)
                    .overlay(alignment: .bottom) { divider }
                    .onAppear { searchFocused = true }
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(matches) { model in
                        Button { selectModel(model) } label: {
                            HStack(spacing: 8) {
                                Text(model.name).font(.system(size: 11)).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 0)
                                Text(model.provider).korean(9).foregroundStyle(Palette.secondary).lineLimit(1)
                                    .layoutPriority(1)
                            }
                            .padding(.horizontal, 7)
                            .frame(height: 22)
                        }
                        .buttonStyle(MenuRow())
                        .disabled(busy)
                        .help("\(model.name) · \(model.provider)")
                    }
                    if matches.isEmpty {
                        Text("다른 모델이 없습니다.").korean(9.5).foregroundStyle(Palette.secondary).frame(height: 22)
                    }
                }
                .padding(.horizontal, 4.75)
                .padding(.top, 1.25)
                .padding(.bottom, 8.75)
            }
        }
    }
}

private struct MenuSurface: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(Palette.raised)
            .clipShape(RoundedRectangle(cornerRadius: 11.5))
            .overlay { RoundedRectangle(cornerRadius: 11.5).strokeBorder(Color(hex: 0x3e3e3e), lineWidth: 0.75).allowsHitTesting(false) }
            // Swallow clicks on empty areas so they do not dismiss the menu.
            .background { Color.black.opacity(0.001).onTapGesture {} }
            .shadow(color: .black.opacity(0.27), radius: 7, y: 6.5)
    }
}

private struct MenuRow: ButtonStyle {
    var selected = false
    func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration, selected: selected)
    }

    private struct Row: View {
        let configuration: ButtonStyleConfiguration
        let selected: Bool
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .contentShape(Rectangle())
                .background(Color(hex: 0x494949).opacity(selected || (enabled && (hovering || configuration.isPressed)) ? 1 : 0),
                            in: RoundedRectangle(cornerRadius: 6))
                .onHover { hovering = $0 }
        }
    }
}
