import SwiftUI

/// 정리 탭에서 사진을 크게 본다. 좌우로 넘기고, 확대하고, 보면서 고를 수 있다.
///
/// 보관함 전체(수천 장)를 넘길 수 있게 가로 스크롤을 게으르게 그린다.
struct OrganizePhotoViewer: View {
    @Environment(\.dismiss) private var dismiss
    let items: [String]
    /// 사진이 든 앨범 이름. 앨범에 없는 사진은 빠져 있다.
    let albumNames: [String: [String]]
    @Binding var selected: Set<String>
    @State var currentID: String?
    /// 지금 사진을 지운다. 정리 탭이 잠긴 앨범 사진 빼기, 기록 정리, 목록 갱신까지 맡는다.
    var onDelete: (([String]) async -> PhotoDeletionOutcome)?
    /// 보는 사진이 바뀔 때. 부른 화면이 닫힐 때 줌으로 돌아갈 칸을 정하는 데 쓴다.
    var onCurrentChange: ((String) -> Void)?

    @State private var chromeHidden = false
    @State private var deleting = false
    @State private var notice: String?
    /// 보던 사진의 자리. 보던 사진이 앱 밖에서 지워져 목록에서 빠지면 같은 자리(다음 사진)로 간다.
    @State private var lastIndex = 0

    var body: some View {
        let id = currentID ?? items.first
        let index = id.flatMap { items.firstIndex(of: $0) } ?? 0
        let isOn = id.map(selected.contains) ?? false

        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 0) {
                        ForEach(items, id: \.self) { item in
                            ZoomablePhoto(id: item) {
                                withAnimation(.easeInOut(duration: 0.2)) { chromeHidden.toggle() }
                            }
                            .containerRelativeFrame([.horizontal, .vertical])
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: $currentID)
                .scrollIndicators(.hidden)
                // 누른 사진에서 시작한다. 멀리 있는 사진은 게으른 목록이 아직 그리지 않아 직접 옮긴다.
                .onAppear { if let id { proxy.scrollTo(id) } }
                .ignoresSafeArea()
                .background(Color.black.ignoresSafeArea())
                .safeAreaInset(edge: .bottom) {
                    if let notice {
                        DeletionNotice(text: notice)
                            .environment(\.colorScheme, .light)
                            .padding(.horizontal, 16)
                            .padding(.bottom, 8)
                            .transition(.opacity)
                    } else if !chromeHidden, let id, let names = albumNames[id] {
                        Text(names.isEmpty ? "앨범에 든 사진" : names.joined(separator: " · "))
                            .font(.footnote)
                            .foregroundStyle(.white)
                            .lineLimit(2)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .photoLabel(cornerRadius: 14)
                            .padding(.bottom, 8)
                            .accessibilityIdentifier("organize-viewer-albums")
                            .transition(.opacity)
                    }
                }
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("닫기", systemImage: "xmark") { dismiss() }
                    }
                    ToolbarItem(placement: .principal) {
                        Text(date(of: id))
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                    }
                    ToolbarItemGroup(placement: .bottomBar) {
                        Text(verbatim: "\(index + 1) / \(items.count)")
                            .font(.subheadline)
                            .monospacedDigit()
                            .fixedSize()
                            .accessibilityIdentifier("organize-viewer-position")
                        Spacer()
                        if onDelete != nil {
                            Button(role: .destructive) {
                                guard let id else { return }
                                Task { await delete(id, at: index) }
                            } label: {
                                Image(systemName: "trash")
                                    .foregroundStyle(.red)
                                    .frame(minWidth: 44, minHeight: 44)
                            }
                            .disabled(deleting)
                            .accessibilityLabel("1장 삭제")
                            .accessibilityHint("사진 보관함에서 지우고 최근 삭제된 항목으로 옮겨요")
                            .accessibilityIdentifier("organize-viewer-delete")
                        }
                        Button {
                            guard let id else { return }
                            if isOn { selected.remove(id) } else { selected.insert(id) }
                        } label: {
                            Label(isOn ? "선택됨" : "선택", systemImage: isOn ? "checkmark.circle.fill" : "circle")
                                .labelStyle(.titleAndIcon)
                        }
                        .accessibilityIdentifier("organize-viewer-select")
                    }
                }
                .toolbar(chromeHidden ? .hidden : .visible, for: .navigationBar, .bottomBar)
                .toolbarColorScheme(.dark, for: .navigationBar, .bottomBar)
            }
        }
        .statusBarHidden(chromeHidden)
        .onChange(of: currentID, initial: true) { _, id in if let id { onCurrentChange?(id) } }
        .onChange(of: currentID.flatMap { items.firstIndex(of: $0) }) { _, found in if let found { lastIndex = found } }
        .onChange(of: items) { _, items in
            guard let currentID, !items.contains(currentID) else { return }
            guard !items.isEmpty else { return dismiss() }
            self.currentID = items[min(lastIndex, items.count - 1)]
        }
        .animation(.easeInOut(duration: 0.2), value: notice)
        .task(id: notice) {
            guard let notice else { return }
            AccessibilityNotification.Announcement(notice).post()
            try? await Task.sleep(for: .seconds(5))
            if self.notice == notice { self.notice = nil }
        }
        .environment(\.colorScheme, .dark)
        .sensoryFeedback(.selection, trigger: selected.count)
    }

    /// 지웠으면 옆 사진으로 넘어가고, 남은 사진이 없으면 닫는다. 취소면 그대로 둔다.
    private func delete(_ id: String, at index: Int) async {
        guard let onDelete, !deleting else { return }
        // 지우기 전에 옆 사진을 정해 둔다. 다음 사진이 없으면 앞 사진.
        let next = index + 1 < items.count ? items[index + 1] : (index > 0 ? items[index - 1] : nil)
        deleting = true
        let outcome = await onDelete([id])
        deleting = false
        if case .deleted = outcome {
            guard let next else { return dismiss() }
            currentID = next
        }
        notice = outcome.message ?? notice
    }

    private func date(of id: String?) -> String {
        guard let id, let date = PhotoLibrary.asset(id)?.creationDate else { return "날짜 정보 없음" }
        return date.formatted(date: .long, time: .omitted)
    }
}
