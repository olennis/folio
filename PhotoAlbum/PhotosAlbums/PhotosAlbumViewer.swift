import AVKit
import Photos
import SwiftUI

/// 사진 앱 앨범의 사진을 크게 본다. 좌우로 넘기고, 확대하고, 재생하면 저절로 넘어간다.
struct PhotosAlbumViewer: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let album: PhotosAlbum
    let items: [PhotosAlbumItem]
    /// 앨범 화면과 같은 값을 쓴다. 닫을 때 보던 사진 칸으로 돌아간다.
    @Binding var currentID: String?
    var autoplays = false

    @State private var chromeHidden = false
    @State private var playing = false
    /// 사진마다 자리를 찾느라 목록을 훑지 않게 한 번만 만든다.
    @State private var positions: [String: Int] = [:]

    var body: some View {
        let index = currentID.flatMap { positions[$0] } ?? 0
        let current = items.indices.contains(index) ? items[index] : nil

        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 0) {
                        ForEach(items) { item in
                            page(item).containerRelativeFrame([.horizontal, .vertical])
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: $currentID)
                .scrollIndicators(.hidden)
                // 멀리 있는 사진은 게으른 목록이 아직 그리지 않아 직접 옮긴다.
                .onAppear { if let currentID { proxy.scrollTo(currentID) } }
            }
            .ignoresSafeArea()
            .background(Color.black.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("닫기", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .principal) { title(current) }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button("이전 사진", systemImage: "backward.fill") { step(-1, from: index) }
                        .disabled(index == 0)
                    Spacer()
                    Button("재생", systemImage: "play.fill", action: play)
                        .disabled(items.count < 2 || current?.isVideo == true)
                    Text(verbatim: "\(index + 1) / \(items.count)")
                        .font(.subheadline)
                        .monospacedDigit()
                        .fixedSize()
                        .accessibilityIdentifier("photos-viewer-position")
                    Spacer()
                    Button("다음 사진", systemImage: "forward.fill") { step(1, from: index) }
                        .disabled(index >= items.count - 1)
                }
            }
            .toolbar(chromeHidden ? .hidden : .visible, for: .navigationBar, .bottomBar)
            .toolbarColorScheme(.dark, for: .navigationBar, .bottomBar)
        }
        .statusBarHidden(chromeHidden)
        .environment(\.colorScheme, .dark)
        .onAppear {
            positions = Dictionary(items.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
            if autoplays, items.count > 1 { play() }
        }
        .onChange(of: currentID, initial: true) { _, id in
            guard let id else { return }
            ViewingSession.shared.record(photosAlbum: album, assetIdentifier: id)
            // 동영상 화면은 눌러도 막대가 돌아오지 않는다(재생 막대가 누름을 받는다). 닫을 길이 없어지지 않게 미리 보인다.
            if let index = positions[id], items[index].isVideo, chromeHidden { chromeHidden = false }
        }
        .task(id: playing) { await runSlideshow() }
    }

    @ViewBuilder
    private func page(_ item: PhotosAlbumItem) -> some View {
        if item.isVideo {
            VideoPage(id: item.id, isCurrent: item.id == currentID)
        } else {
            ZoomablePhoto(id: item.id, onSingleTap: toggleChrome)
        }
    }

    private func title(_ item: PhotosAlbumItem?) -> some View {
        VStack(spacing: 1) {
            Text(item?.takenAt?.formatted(date: .long, time: .omitted) ?? "날짜 정보 없음")
                .font(.subheadline.weight(.semibold))
            Text(album.title).font(.caption2).foregroundStyle(.secondary)
        }
        .lineLimit(1)
    }

    private func toggleChrome() {
        withAnimation(.easeInOut(duration: 0.2)) {
            // 재생 중에 누르면 멈추고 막대를 돌려준다.
            chromeHidden = playing ? false : !chromeHidden
        }
        playing = false
    }

    private func step(_ delta: Int, from index: Int) {
        guard items.indices.contains(index + delta) else { return }
        withAnimation(reduceMotion ? nil : Motion.settle) { currentID = items[index + delta].id }
    }

    private func play() {
        withAnimation(.easeInOut(duration: 0.2)) { chromeHidden = true }
        playing = true
    }

    /// 3초마다 다음 사진으로 넘긴다. 동영상은 건너뛰고, 끝에 닿으면 처음으로 돌아간다.
    private func runSlideshow() async {
        guard playing else { return }
        UIApplication.shared.isIdleTimerDisabled = true
        defer { UIApplication.shared.isIdleTimerDisabled = false }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, playing else { return }
            let index = currentID.flatMap { positions[$0] } ?? 0
            guard let next = Self.nextPhoto(after: index, in: items) else {
                playing = false
                withAnimation(.easeInOut(duration: 0.2)) { chromeHidden = false }
                return
            }
            // 바로 옆 사진이 아니면 지나치는 사진이 모두 스쳐 보이므로 움직임 없이 옮긴다.
            let isNeighbor = next == index + 1
            withAnimation(reduceMotion || !isNeighbor ? nil : .easeInOut(duration: 0.6)) { currentID = items[next].id }
        }
    }

    /// 재생할 때 다음에 보여 줄 사진의 자리. 다른 사진이 없으면 nil.
    static func nextPhoto(after index: Int, in items: [PhotosAlbumItem]) -> Int? {
        guard items.count > 1 else { return nil }
        return (1..<items.count).lazy.map { (index + $0) % items.count }.first { !items[$0].isVideo }
    }
}

/// 동영상 한 편. 화면에 온 것만 불러오고, 넘기면 멈춘다.
private struct VideoPage: View {
    let id: String
    let isCurrent: Bool
    @State private var player: AVPlayer?

    var body: some View {
        ZStack {
            AssetImage(id: id, pixels: 1200, contentMode: .fit, background: .black)
            if let player { VideoPlayer(player: player) }
        }
        .task(id: isCurrent) {
            guard isCurrent else {
                player?.pause()
                player = nil
                return
            }
            guard let item = await Self.playerItem(id), !Task.isCancelled else { return }
            player = AVPlayer(playerItem: item)
        }
        .onDisappear { player?.pause() }
    }

    private static func playerItem(_ id: String) async -> AVPlayerItem? {
        guard let asset = PhotoLibrary.asset(id) else { return nil }
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true
        return await withCheckedContinuation { continuation in
            PhotoLibrary.images.requestPlayerItem(forVideo: asset, options: options) { item, _ in
                continuation.resume(returning: item)
            }
        }
    }
}

/// 미니 바에서 사진 앱 앨범의 보던 사진으로 돌아갈 때. 앨범 화면 없이 뷰어만 띄운다.
struct PhotosViewerHost: View {
    @Environment(\.dismiss) private var dismiss
    let album: PhotosAlbum
    @State var currentID: String?
    @AppStorage("photosItemOrder") private var order = PhotosItemOrder.oldest
    @State private var items: [PhotosAlbumItem]?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let items { PhotosAlbumViewer(album: album, items: items, currentID: $currentID) }
        }
        .task {
            let id = album.id
            let found = await Task.detached(priority: .userInitiated) { PhotosAlbumReader.items(of: id) }.value ?? []
            guard !found.isEmpty else { return dismiss() }
            // 그사이 앨범에서 빠진 사진이면 처음부터 보여 준다.
            let sorted = order.sorted(found)
            if !sorted.contains(where: { $0.id == currentID }) { currentID = sorted.first?.id }
            items = sorted
        }
    }
}
