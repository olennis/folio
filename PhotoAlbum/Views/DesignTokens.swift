import SwiftUI

extension Color {
    /// 강조색 바탕 위의 글자·기호. 라이트는 흰색, 다크는 검정(밝은 주황 위 흰 글자는 명암비 2:1이라 읽기 어렵다).
    static let onAccent = Color("OnAccent")
}

/// 주된 동작 버튼. `.borderedProminent`와 모양·크기는 같고, 글자색만 강조색 위에서 읽히는 색으로 바꾼다.
struct ProminentButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Content(configuration: configuration)
    }

    private struct Content: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            // 켜짐/꺼짐에 따라 뷰를 갈라 그리면(if/else) 정체성이 바뀌어, 글자가 버튼 밖에 남거나
            // 접근성 라벨이 옛 글자로 남는다. 한 뷰에 글자색만 바꾼다.
            Button(role: configuration.role, action: configuration.trigger) {
                configuration.label
                    .foregroundStyle(isEnabled ? AnyShapeStyle(Color.onAccent) : AnyShapeStyle(HierarchicalShapeStyle.secondary))
            }
            .buttonStyle(.borderedProminent)
        }
    }
}

extension PrimitiveButtonStyle where Self == ProminentButtonStyle {
    static var prominent: ProminentButtonStyle { ProminentButtonStyle() }
}
