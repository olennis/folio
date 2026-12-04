import SwiftUI

/// 격자에서 한 해가 시작하는 자리. 최신 사진이 위에 오므로 위에서부터 해가 줄어든다.
struct YearMark: Equatable, Identifiable {
    let year: Int
    /// 그 해의 첫 사진이 격자에서 몇 번째인지.
    let index: Int
    var id: Int { index }

    /// 해가 바뀌는 자리마다 하나. 날짜를 모르는 사진은 건너뛴다.
    static func marks(for items: [String], years: [String: Int]) -> [YearMark] {
        var result: [YearMark] = []
        for (index, id) in items.enumerated() {
            guard let year = years[id], year != result.last?.year else { continue }
            result.append(YearMark(year: year, index: index))
        }
        return result
    }

    /// `index`번째 사진이 속한 해.
    static func year(at index: Int, in marks: [YearMark]) -> Int? {
        marks.last { $0.index <= index }?.year ?? marks.first?.year
    }
}

/// 스크롤 위치와 연도 막대를 보일지. 격자가 움직일 때마다 바뀌므로 정리 화면 전체가 아니라 막대만 다시 그린다.
@MainActor
final class YearScrollState: ObservableObject {
    /// 화면 맨 위 줄의 첫 사진 위치.
    @Published private(set) var index = 0
    @Published private(set) var isVisible = false
    @Published var isDragging = false {
        didSet { if isDragging != oldValue { show() } }
    }

    private var lastIndex: Int?
    private var lastMove = Date.distantPast
    private var hideTask: Task<Void, Never>?
    /// 스크롤을 멈추고 이만큼 지나면 막대를 숨긴다.
    private static let linger: TimeInterval = 1.5

    /// 격자가 움직였다. 처음 자리를 잡을 때는 막대를 띄우지 않는다.
    func scrolled(to index: Int) {
        defer { lastIndex = index }
        guard !isDragging, let lastIndex, lastIndex != index else { return }
        self.index = index
        show()
    }

    /// 막대를 끌어 옮겼다. 끝에서는 스크롤이 손가락만큼 내려가지 못하므로 손가락 자리를 따른다.
    func dragged(to index: Int) {
        if self.index != index { self.index = index }
        show()
    }

    private func show() {
        lastMove = .now
        if !isVisible { isVisible = true }
        guard hideTask == nil else { return }
        hideTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(300))
                guard let self else { return }
                if !self.isDragging, Date.now.timeIntervalSince(self.lastMove) > Self.linger {
                    self.isVisible = false
                    self.hideTask = nil
                    return
                }
            }
        }
    }
}

/// 정리 격자 오른쪽의 연도 막대. 스크롤하는 동안 나타나 해마다 표시를 달고, 지금 보는 해를 띄운다.
/// 막대를 끌면 그 해로 바로 넘어간다.
struct YearScrubber: View {
    @ObservedObject var state: YearScrollState
    let marks: [YearMark]
    let count: Int
    let onJump: (Int) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 끄는 동안 해가 바뀔 때만 톡 친다.
    @State private var dragYear: Int?
    @State private var yearTicks = 0

    private static let inset: CGFloat = 12
    private static let labelGap: CGFloat = 20

    var body: some View {
        GeometryReader { geo in
            let track = max(geo.size.height, 1)
            ZStack(alignment: .topTrailing) {
                if state.isVisible {
                    ForEach(labels(track: track)) { mark in
                        Text(verbatim: String(mark.year))
                            .font(.caption2.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.ultraThinMaterial, in: Capsule())
                            .offset(y: y(of: mark.index, track: track) - 8)
                    }
                    if let year = YearMark.year(at: state.index, in: marks) {
                        Text(verbatim: String(year))
                            .font(.subheadline.weight(.bold))
                            .monospacedDigit()
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(.regularMaterial, in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.6), lineWidth: 1))
                            .shadow(color: .black.opacity(0.15), radius: 4, y: 1)
                            .offset(x: -36, y: y(of: state.index, track: track) - 14)
                            .accessibilityIdentifier("year-scrubber-current")
                    }
                }
                // 숨어 있을 때는 오른쪽 열의 선택 동그라미를 가리지 않는다.
                Color.clear
                    .frame(width: 52)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(drag(track: track))
                    .allowsHitTesting(state.isVisible)
            }
            .padding(.trailing, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        }
        .padding(.vertical, Self.inset)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: state.isVisible)
        .sensoryFeedback(.selection, trigger: yearTicks)
        .accessibilityElement()
        .accessibilityLabel("연도")
        .accessibilityValue(YearMark.year(at: state.index, in: marks).map { "\($0)년" } ?? "")
        .accessibilityAdjustableAction { direction in
            // 위가 최신이므로 "올리기"는 더 최근 해로.
            let current = marks.lastIndex { $0.index <= state.index } ?? 0
            let next = direction == .increment ? current - 1 : current + 1
            guard marks.indices.contains(next) else { return }
            onJump(marks[next].index)
        }
        .accessibilityIdentifier("year-scrubber")
    }

    private func y(of index: Int, track: CGFloat) -> CGFloat {
        guard count > 1 else { return 0 }
        return CGFloat(index) / CGFloat(count - 1) * track
    }

    /// 겹치지 않게 솎은 연도 표시.
    private func labels(track: CGFloat) -> [YearMark] {
        var shown: [YearMark] = []
        var lastY = -CGFloat.infinity
        for mark in marks {
            let y = y(of: mark.index, track: track)
            if y - lastY >= Self.labelGap {
                shown.append(mark)
                lastY = y
            }
        }
        return shown
    }

    private func drag(track: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                state.isDragging = true
                let fraction = min(max(value.location.y / track, 0), 1)
                let index = min(Int((fraction * CGFloat(count - 1)).rounded()), count - 1)
                state.dragged(to: index)
                let year = YearMark.year(at: index, in: marks)
                if year != dragYear {
                    if dragYear != nil { yearTicks += 1 }
                    dragYear = year
                }
                onJump(index)
            }
            .onEnded { _ in
                state.isDragging = false
                dragYear = nil
            }
    }
}
