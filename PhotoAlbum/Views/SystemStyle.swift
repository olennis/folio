import SwiftUI

/// 시스템이 제공하는 전환과 재질을, 지원하는 OS에서만 쓰도록 감싼 것.
extension View {
    /// 눌렀을 때 이 뷰에서부터 커지며 열리는 줌 전환의 출발점.
    func zoomSource(id: some Hashable, in namespace: Namespace.ID, cornerRadius: CGFloat) -> some View {
        matchedTransitionSource(id: id, in: namespace) {
            $0.clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
    }

    /// 줌 전환으로 열리는 화면. 아래로 끌어 닫는 동작도 시스템이 처리한다.
    func zoomDestination(id: some Hashable, in namespace: Namespace.ID) -> some View {
        navigationTransition(.zoom(sourceID: id, in: namespace))
    }

    /// 사진 위에 올리는 라벨 배경. iOS 26에서는 Liquid Glass, 그 전에는 블러 재질.
    @ViewBuilder
    func labelGlass(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(iOS 26.0, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(.ultraThinMaterial, in: shape)
        }
    }

    /// 사진 위에 놓는 작은 라벨(앨범 이름 칩 등). 평소에는 `labelGlass`, "투명도 줄이기"면 불투명 검정,
    /// "대비 증가"면 테두리를 더한다. 밝은 사진 위에서도 흰 글자가 읽히게 한다.
    func photoLabel(cornerRadius: CGFloat) -> some View {
        modifier(PhotoLabelBackground(cornerRadius: cornerRadius))
    }
}

private struct PhotoLabelBackground: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        Group {
            if reduceTransparency {
                content.background(Color.black, in: shape)
            } else {
                content.labelGlass(cornerRadius: cornerRadius).environment(\.colorScheme, .dark)
            }
        }
        .overlay {
            if contrast == .increased { shape.strokeBorder(.white.opacity(0.8), lineWidth: 1) }
        }
    }
}
