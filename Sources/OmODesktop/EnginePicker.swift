import AgentKit
import SwiftUI

struct EnginePicker: View {
    let engines: [any AgentAdapter]
    let current: String
    let opensNewConversation: Bool
    // bounds 좌표계의 하네스 버튼 위치
    let button: CGRect
    let bounds: CGSize
    let select: (String) -> Void

    var body: some View {
        let width = z(240)
        let height = z(CGFloat(engines.count) * 36 + (opensNewConversation ? 36 : 9))
        VStack(alignment: .leading, spacing: 0) {
            ForEach(engines.map(Row.init)) { engine in
                Button { select(engine.id) } label: {
                    HStack(spacing: z(4)) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(engine.name).font(.system(size: z(11))).frame(height: z(15.5))
                            Text(engine.detail).korean(9.5).foregroundStyle(Palette.secondary).frame(height: z(13.5))
                        }
                        Spacer(minLength: 0)
                        if engine.id == current { Glyph("7fd44") }
                    }
                    .padding(.horizontal, z(6))
                    .frame(height: z(35))
                }
                .buttonStyle(MenuRow())
                .accessibilityAddTraits(engine.id == current ? .isSelected : [])
                .padding(.bottom, z(1))
            }
            if opensNewConversation {
                Rule().padding(.horizontal, z(6)).padding(.top, z(3))
                Text("다른 하네스를 고르면 새 대화가 열립니다.")
                    .korean(9.5).foregroundStyle(Palette.secondary)
                    .padding(.horizontal, z(6))
                    .frame(height: z(24))
            }
        }
        .padding(.horizontal, z(5.75))
        .padding(.top, z(4))
        .frame(width: width, height: height, alignment: .top)
        .modifier(MenuSurface())
        .offset(x: max(z(4), min(button.maxX - width, bounds.width - width - z(4))),
                y: max(z(4), button.minY - z(3) - height))
        .frame(width: bounds.width, height: bounds.height, alignment: .topLeading)
    }

    private struct Row: Identifiable {
        let id: String
        let name: String
        let detail: String

        @MainActor init(_ engine: any AgentAdapter) {
            id = engine.id
            name = engine.name
            detail = engine.permissionPresets.isEmpty ? "도구를 확인 없이 실행" : "도구 실행 권한 선택 가능"
        }
    }
}
