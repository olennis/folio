import SwiftUI

/// 사진 앱 앨범 하나. 애플뮤직의 앨범 화면처럼 큰 표지, 이름, 재생 단추 아래로 사진이 이어진다.
struct PhotosAlbumDetailView: View {
    let album: PhotosAlbum

    @ObservedObject private var library = PhotosAlbumLibrary.shared
    @AppStorage("photosItemOrder") private var order = PhotosItemOrder.oldest
    @Namespace private var zoom
    /// 사진 앱 순서대로 읽은 것. 아직 읽는 중이면 nil.
    @State private var loaded: [PhotosAlbumItem]?
    @State private var items: [PhotosAlbumItem] = []
    @State private var deleted = false
    @State private var viewer: PhotosViewerRequest?
    /// 뷰어에서 마지막으로 본 사진. 닫을 때 그 칸으로 돌아간다.
    @State private var currentID: String?
    /// 이름이 화면 위로 올라가면 내비게이션 막대에 작은 이름을 보인다.
    @State private var showsBarTitle = false

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 3), count: 3)

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                header
                if deleted {
                    ContentUnavailableView("앨범을 찾을 수 없어요", systemImage: "rectangle.stack", description: Text("사진 앱에서 지워진 앨범이에요."))
                } else if let loaded {
                    if loaded.isEmpty {
                        ContentUnavailableView("사진이 없어요", systemImage: "photo.on.rectangle", description: Text("사진 앱에서 이 앨범에 사진을 넣으면 여기에도 보여요."))
                    } else {
                        grid
                        footer
                    }
                } else {
                    ProgressView().padding(40)
                }
            }
            .onChange(of: currentID) { _, id in if let id { proxy.scrollTo(id) } }
        }
        .background(alignment: .top) { backdrop }
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 330 } action: { _, passed in
            withAnimation(.easeInOut(duration: 0.2)) { showsBarTitle = passed }
        }
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle(album.title)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(album.title).font(.headline).lineLimit(1).opacity(showsBarTitle ? 1 : 0)
                    .accessibilityHidden(!showsBarTitle)
            }
            ToolbarItem(placement: .topBarTrailing) { orderMenu }
        }
        .task(id: library.revision) { await load() }
        .onChange(of: order) { _, order in items = order.sorted(loaded ?? []) }
        .fullScreenCover(item: $viewer) { request in
            PhotosAlbumViewer(album: album, items: request.items, currentID: $currentID, autoplays: request.autoplays)
                .zoomDestination(id: currentID, in: zoom)
        }
    }

    // MARK: 머리

    private var header: some View {
        VStack(spacing: 4) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay { AlbumCover(identifier: coverID, pixels: 1000) }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .frame(maxWidth: 260)
                .shadow(color: .black.opacity(0.28), radius: 22, y: 12)
                .padding(.bottom, 18)
                .accessibilityHidden(true)
            Text(album.title)
                .font(.title2.bold())
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("photos-album-title")
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("photos-album-summary")
            HStack(spacing: 14) {
                playButton("재생", "play.fill") { play(shuffled: false) }
                    .accessibilityHint("앨범의 사진을 차례로 보여 줘요")
                    .accessibilityIdentifier("photos-album-play")
                playButton("임의 재생", "shuffle") { play(shuffled: true) }
                    .accessibilityHint("앨범의 사진을 섞어서 보여 줘요")
                    .accessibilityIdentifier("photos-album-shuffle")
            }
            .disabled(playable.isEmpty)
            .padding(.top, 14)
            AccessBanner().padding(.horizontal, -20).padding(.top, 10)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 20)
    }

    private var coverID: String? {
        library.catalog?.all.first { $0.id == album.id }?.coverID ?? album.coverID
    }

    private var subtitle: String {
        guard let loaded else { return "\(album.count.formatted())장" }
        let kind: String? = switch album.kind {
        case .user: nil
        case .shared: "공유 앨범"
        case .smart: "자동 앨범"
        }
        return [kind, PhotosAlbumSummary.years(loaded), PhotosAlbumSummary.count(loaded)].compactMap { $0 }.joined(separator: " · ")
    }

    private func playButton(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.headline)
                .foregroundStyle(Color.accentColor)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
    }

    /// 표지를 크게 흐려 화면 위쪽을 그 앨범의 색으로 물들인다.
    private var backdrop: some View {
        ZStack {
            if let coverID {
                AssetImage(id: coverID, pixels: 120)
                    .blur(radius: 70, opaque: true)
                    .overlay { Color(.systemBackground).opacity(0.45) }
                    .mask { LinearGradient(colors: [.black, .black, .clear], startPoint: .top, endPoint: .bottom) }
            }
        }
        .frame(height: 620)
        .frame(maxWidth: .infinity)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var orderMenu: some View {
        Menu {
            Picker("사진 순서", selection: $order) {
                ForEach(PhotosItemOrder.allCases) { Text($0.label).tag($0) }
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
        }
        .accessibilityLabel("사진 순서")
        .accessibilityIdentifier("photos-item-order")
    }

    // MARK: 사진

    private var grid: some View {
        LazyVGrid(columns: columns, spacing: 3) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                Button { open(item) } label: {
                    AssetImage(id: item.id, pixels: 320)
                        .aspectRatio(1, contentMode: .fit)
                        .overlay(alignment: .bottomTrailing) { videoBadge(item) }
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle(scale: 0.96))
                .zoomSource(id: Optional(item.id), in: zoom, cornerRadius: 0)
                .accessibilityLabel(Text(verbatim: SpokenPhoto.label("\(item.isVideo ? "동영상" : "사진") \(index + 1)", date: item.takenAt)))
                .accessibilityIdentifier("photos-item-\(index + 1)")
            }
        }
    }

    @ViewBuilder
    private func videoBadge(_ item: PhotosAlbumItem) -> some View {
        if let duration = item.videoDuration {
            Text(PhotosAlbumSummary.duration(duration))
                .font(.caption2.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.6), radius: 2)
                .padding(5)
        }
    }

    private var footer: some View {
        Text(PhotosAlbumSummary.count(items))
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
    }

    // MARK: 동작

    /// 재생은 사진만 넘긴다. 동영상은 저마다 길이가 달라 눌러서 본다.
    private var playable: [PhotosAlbumItem] { items.filter { !$0.isVideo } }

    private func open(_ item: PhotosAlbumItem) {
        currentID = item.id
        viewer = PhotosViewerRequest(items: items, autoplays: false)
    }

    private func play(shuffled: Bool) {
        let queue = shuffled ? playable.shuffled() : playable
        guard let first = queue.first else { return }
        currentID = first.id
        viewer = PhotosViewerRequest(items: queue, autoplays: true)
    }

    private func load() async {
        // 잇따르는 변경 알림은 마지막 것만 읽는다.
        if loaded != nil { try? await Task.sleep(for: .milliseconds(500)) }
        guard !Task.isCancelled else { return }
        let id = album.id
        let found = await Task.detached(priority: .userInitiated) { PhotosAlbumReader.items(of: id) }.value
        guard !Task.isCancelled else { return }
        deleted = found == nil
        if found != loaded {
            loaded = found ?? []
            items = order.sorted(found ?? [])
        }
    }
}

/// 뷰어를 열 때 넘길 사진과, 열자마자 재생할지.
struct PhotosViewerRequest: Identifiable {
    let id = UUID()
    let items: [PhotosAlbumItem]
    let autoplays: Bool
}
