import SwiftData
import SwiftUI

/// 앨범의 사진을 격자로 한눈에 본다. 누르면 크게 보고, 길게 누르면 캐러셀과 같은 메뉴가 뜬다.
struct AlbumGridView<Actions: View>: View {
    let links: [AlbumPhoto]
    /// 마지막으로 본 사진. 뷰어에서 넘기면 격자도 그 칸이 보이게 따라간다(닫을 때 그 칸으로 돌아간다).
    let currentID: UUID?
    let zoom: Namespace.ID
    let open: (AlbumPhoto) -> Void
    @ViewBuilder let actions: (AlbumPhoto) -> Actions

    // 정리 탭과 표지 고르기의 격자와 같은 모양.
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 3), count: 3)

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: columns, spacing: 3) {
                    ForEach(Array(links.enumerated()), id: \.element.id) { index, link in
                        cell(link, index: index)
                    }
                }
            }
            .onAppear {
                if let currentID { proxy.scrollTo(currentID, anchor: .center) }
            }
            .onChange(of: currentID) { _, id in
                if let id { proxy.scrollTo(id) }
            }
        }
    }

    private func cell(_ link: AlbumPhoto, index: Int) -> some View {
        Button {
            open(link)
        } label: {
            AssetImage(id: link.photo?.assetIdentifier ?? "", pixels: 320)
                .aspectRatio(1, contentMode: .fit)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.96))
        .zoomSource(id: Optional(link.id), in: zoom, cornerRadius: 0)
        .contextMenu { actions(link) }
        .accessibilityLabel(Text(verbatim: SpokenPhoto.label("사진 \(index + 1)", photo: link.photo)))
        .accessibilityHint(Text("크게 봐요"))
        .accessibilityIdentifier("grid-photo-\(index + 1)")
    }
}

/// 앨범 메뉴의 사진 순서 고르기.
struct SortPicker: View {
    @Environment(\.modelContext) private var context
    let album: Album

    var body: some View {
        let sort = Binding<AlbumSort>(
            get: { album.sort },
            set: { AlbumStore(context: context).setSort(album, to: $0) }
        )
        Picker(selection: sort) {
            ForEach(AlbumSort.allCases) { Label($0.label, systemImage: $0.symbol).tag($0) }
        } label: {
            Label("정렬", systemImage: "arrow.up.arrow.down")
        }
        .pickerStyle(.menu)
    }
}

/// 날짜순 앨범에서 사진을 옮기려 할 때 수동 순서로 바꿀지 묻는다.
struct ManualSortPrompt: ViewModifier {
    @Binding var isPresented: Bool
    let onConfirm: () -> Void

    init(isPresented: Binding<Bool>, onConfirm: @escaping () -> Void) {
        _isPresented = isPresented
        self.onConfirm = onConfirm
    }

    func body(content: Content) -> some View {
        content.alert("수동 순서로 바꿀까요?", isPresented: $isPresented) {
            Button("취소", role: .cancel) {}
            Button("바꾸기", action: onConfirm)
        } message: {
            Text("지금은 촬영 날짜순이에요. 수동 순서로 바꾸면 사진을 앞뒤로 옮길 수 있고, 전에 정한 순서가 있으면 그대로 돌아와요.")
        }
    }
}
