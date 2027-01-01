import Combine
import SwiftData
import SwiftUI

/// 보관함: 애플뮤직 보관함처럼 앨범을 큰 표지로 늘어놓는다.
/// 인물 앨범, 사진 앱의 앨범·폴더, 공유 앨범, Pholio에서 만든 앨범, 자동 앨범 순서다.
struct LibraryView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(sort: [SortDescriptor(\Album.sortIndex), SortDescriptor(\Album.createdAt, order: .reverse)])
    private var allAlbums: [Album]
    @Namespace private var zoom

    @ObservedObject private var photos = PhotosAlbumLibrary.shared
    @ObservedObject private var access = PhotoAccess.shared
    @AppStorage("photosAlbumOrder") private var order = PhotosAlbumOrder.photosApp
    @Environment(\.dynamicTypeSize) private var typeSize
    /// 인물 앨범과 이어진 사람(앨범 ID → 사람). 인물 줄의 얼굴로 쓴다.
    @State private var faces: [UUID: PersonSummary] = [:]
    /// 인물 줄 높이. 큰 글자에서 이름이 잘리지 않게 글자 크기를 따라간다.
    @ScaledMetric(relativeTo: .caption) private var peopleRowHeight: CGFloat = 88
    /// 맨 위 인물 줄. 잠긴 앨범은 뺀다.
    private var personAlbums: [Album] { allAlbums.filter { $0.kind == .person && !$0.isLocked } }

    @State private var path = NavigationPath()

    @State private var showCreate = false
    @ObservedObject private var pro = ProStore.shared
    @State private var paywall: ProPaywall.Reason?
    @State private var renaming: Album?
    @State private var deleting: Album?
    @State private var choosingCover: Album?
    @State private var draftTitle = ""
    @State private var notice: String?

    private var store: AlbumStore { AlbumStore(context: context) }

    /// 인물 앨범 줄. 이어진 사람이 있으면 그 얼굴, 없으면 앨범 표지를 동그랗게.
    private var peopleRow: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 14) {
                ForEach(personAlbums, id: \.id) { album in
                    Button { path.append(album) } label: {
                        VStack(spacing: 5) {
                            Group {
                                if let person = faces[album.id] {
                                    FaceThumbnail(assetID: person.faceAssetID, box: person.faceBox, size: 60)
                                } else {
                                    AlbumCover(identifier: album.coverIdentifier, pixels: 200)
                                        .frame(width: 60, height: 60)
                                        .clipShape(Circle())
                                }
                            }
                            .zoomSource(id: album.id, in: zoom, cornerRadius: 30)
                            Text(album.title)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                        }
                        .frame(width: 70)
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityLabel(Text("\(album.title), 인물 앨범"))
                    .accessibilityIdentifier("library-person")
                }
            }
        }
        .contentMargins(.horizontal, 20, for: .scrollContent)
        .scrollIndicators(.hidden)
        .frame(height: peopleRowHeight)
    }

    private func loadFaces() {
        guard PeopleSettings.isEnabled, let container = PeopleIndexer.shared.container else {
            if !faces.isEmpty { faces = [:] }
            return
        }
        let people = PeopleQuery.people(in: container, includeHidden: true, minimumPhotos: 0)
        faces = Dictionary(people.compactMap { person in person.albumID.map { ($0, person) } }, uniquingKeysWith: { a, _ in a })
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    AccessBanner()
                    if !personAlbums.isEmpty { peopleRow }
                    if let catalog = photos.catalog { photosSections(catalog) }
                    if !allAlbums.isEmpty { pholioSection }
                    if let catalog = photos.catalog { smartSection(catalog) }
                }
                .padding(.vertical, 8)
            }
            .overlay { emptyState }
            .navigationTitle("보관함")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("새로운 앨범", systemImage: "plus", action: beginCreate)
                }
            }
            .navigationDestination(for: Album.self) { album in
                AlbumDetailView(album: album)
                    .zoomDestination(id: album.id, in: zoom)
            }
            .navigationDestination(for: PhotosAlbum.self) { album in
                PhotosAlbumDetailView(album: album)
                    .zoomDestination(id: album.id, in: zoom)
            }
            .navigationDestination(for: PhotosFolder.self) { PhotosFolderView(folder: $0, zoom: zoom) }
            .navigationDestination(for: SmartAlbumsRoute.self) { _ in SmartAlbumsView() }
            .sheet(item: $paywall) { ProPaywall(reason: $0) }
            .sheet(item: $choosingCover) { CoverPickerSheet(album: $0) }
            .alert("앨범 잠그기", isPresented: isPresenting($notice)) {
                Button("확인", role: .cancel) {}
            } message: {
                Text(notice ?? "")
            }
            .alert("새로운 앨범", isPresented: $showCreate) {
                TextField("앨범 이름", text: $draftTitle)
                Button("취소", role: .cancel) {}
                Button("만들기") {
                    withAnimation(animation(Motion.settle)) { _ = store.createAlbum(title: draftTitle) }
                }
            }
            .alert("이름 변경", isPresented: isPresenting($renaming)) {
                TextField("앨범 이름", text: $draftTitle)
                Button("취소", role: .cancel) {}
                Button("저장") { if let renaming { store.rename(renaming, to: draftTitle) } }
            }
            .confirmationDialog(
                "‘\(deleting?.title ?? "")’ 앨범을 삭제할까요?",
                isPresented: isPresenting($deleting),
                titleVisibility: .visible
            ) {
                Button("앨범 삭제", role: .destructive) {
                    if let deleting {
                        withAnimation(animation(Motion.settle)) { store.delete(deleting) }
                    }
                }
            } message: {
                Text(AlbumStore.deleteMessage(for: deleting, isPro: pro.isPro))
            }
            .task { loadFaces() }
            .task(id: access.status) { photos.refresh() }
            .onReceive(PeopleIndexer.shared.$revision.debounce(for: .seconds(2), scheduler: RunLoop.main)) { _ in loadFaces() }
            #if DEBUG
            .task {
                // 캡처용 실행 옵션. 보관함으로 돌아올 때 다시 열리지 않도록 한 번만 실행한다.
                let arguments = CommandLine.arguments
                if DebugLaunch.consumeOpenAlbum(), arguments.contains("-openAlbum") || arguments.contains("-openViewer") {
                    try? await Task.sleep(for: .seconds(1))
                    if let first = allAlbums.first { path.append(first) }
                }
            }
            #endif
        }
    }

    // MARK: 구역

    @ViewBuilder
    private var emptyState: some View {
        if allAlbums.isEmpty, PhotoLibrary.canRead {
            if let catalog = photos.catalog {
                if catalog.all.isEmpty, catalog.mine.isEmpty, catalog.hiddenCount == 0 {
                    ContentUnavailableView {
                        Label("앨범이 없어요", systemImage: "rectangle.stack")
                    } description: {
                        Text("사진 앱에서 앨범을 만들면 여기에 바로 보여요. Pholio에서만 쓰는 앨범을 만들 수도 있어요.")
                    } actions: {
                        Button("새로운 앨범") { beginCreate() }
                            .buttonStyle(.prominent)
                    }
                }
            } else {
                ProgressView()
            }
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
    }

    /// 사진 앱에서 만든 앨범과 폴더.
    @ViewBuilder
    private func photosSections(_ catalog: PhotosAlbumCatalog) -> some View {
        if !catalog.mine.isEmpty || catalog.hiddenCount > 0 {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    heading("내 앨범")
                    Spacer()
                    Menu {
                        Picker("앨범 순서", selection: $order) {
                            ForEach(PhotosAlbumOrder.allCases) { Text($0.label).tag($0) }
                        }
                    } label: {
                        Label(order.label, systemImage: "arrow.up.arrow.down").font(.subheadline)
                    }
                    .accessibilityIdentifier("photos-album-order")
                }
                .padding(.horizontal, 20)
                PhotosNodeGrid(nodes: order.sorted(catalog.mine), zoom: zoom)
                if catalog.hiddenCount > 0 {
                    Text("허용한 사진이 없는 앨범 \(catalog.hiddenCount)개는 숨겼어요. 사진 앱에는 그대로 있어요.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 20)
                }
            }
        }
        if !catalog.shared.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                heading("공유 앨범").padding(.horizontal, 20)
                PhotosNodeGrid(nodes: order.sorted(catalog.shared.map(PhotosNode.album)), zoom: zoom)
            }
        }
    }

    /// Pholio에서 만든 앨범(인물·비밀 앨범 포함).
    private var pholioSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                heading("Pholio 앨범")
                Text(verbatim: "\(allAlbums.count)")
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("\(allAlbums.count)개")
                    .accessibilityIdentifier("pholio-album-count")
            }
            .padding(.horizontal, 20)
            LazyVGrid(columns: AlbumGridLayout.columns(typeSize), spacing: 20) {
                ForEach(allAlbums, id: \.id) { album in
                    NavigationLink(value: album) {
                        AlbumTile(title: album.title, detail: album.isLocked ? "잠긴 앨범" : "\(album.photoCount.formatted())장") {
                            cover(album)
                        }
                    }
                    .buttonStyle(PressableStyle())
                    .zoomSource(id: album.id, in: zoom, cornerRadius: 10)
                    .contextMenu { cardMenu(album) }
                    .accessibilityLabel(Text(verbatim: album.isLocked
                        ? "\(album.title), 잠긴 앨범"
                        : "\(album.title), 사진 \(album.photoCount)장"))
                }
            }
            .padding(.horizontal, 20)
        }
    }

    @ViewBuilder
    private func cover(_ album: Album) -> some View {
        if album.isLocked {
            // 잠긴 앨범은 표지 사진도 보이지 않는다.
            LinearGradient(colors: [Color(.systemGray2), Color(.systemGray)], startPoint: .top, endPoint: .bottom)
                .overlay { Image(systemName: "lock.fill").font(.largeTitle).foregroundStyle(.white.opacity(0.8)) }
        } else {
            AlbumCover(identifier: album.coverIdentifier)
        }
    }

    /// 사진 앱이 알아서 채우는 앨범. 사용자가 만든 앨범을 가리지 않게 맨 아래에 접어 둔다.
    @ViewBuilder
    private func smartSection(_ catalog: PhotosAlbumCatalog) -> some View {
        if !catalog.smart.isEmpty {
            VStack(spacing: 0) {
                if let favorites = catalog.favorites {
                    NavigationLink(value: favorites) { smartRow(favorites.title, "heart", detail: "\(favorites.count.formatted())장") }
                    Divider().padding(.leading, 56)
                }
                NavigationLink(value: SmartAlbumsRoute()) {
                    smartRow("자동 앨범", "gearshape", detail: "\(catalog.smart.count)개")
                }
                .accessibilityIdentifier("smart-albums")
            }
            .buttonStyle(PressableStyle(scale: 0.98))
        }
    }

    private func smartRow(_ title: String, _ symbol: String, detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).foregroundStyle(Color.accentColor).frame(width: 24)
            Text(title).foregroundStyle(.primary)
            Spacer()
            Text(detail).foregroundStyle(.secondary)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 20)
        .frame(minHeight: 50)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func cardMenu(_ album: Album) -> some View {
        Button("이름 변경", systemImage: "pencil") {
            draftTitle = album.title
            renaming = album
        }
        Button("표지 바꾸기…", systemImage: "photo.badge.checkmark") { choosingCover = album }
            .disabled(album.photoCount == 0 || album.isLocked)
        KindPicker(album: album)
        SecretLockButton(album: album, needPro: { paywall = .secretAlbum }, notice: { notice = $0 })
        Button("앨범 삭제", systemImage: "trash", role: .destructive) { deleting = album }
    }

    private func animation(_ base: Animation) -> Animation {
        reduceMotion ? Motion.reduced : base
    }

    private func beginCreate() {
        // 무료로는 앨범을 몇 개까지만 만든다. 그 이상은 결제 화면을 연다.
        guard pro.canCreateAlbum(among: allAlbums) else {
            paywall = .albumLimit
            return
        }
        draftTitle = ""
        showCreate = true
    }

    private func isPresenting<T>(_ item: Binding<T?>) -> Binding<Bool> {
        Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
    }
}

/// 앨범의 종류를 고르는 메뉴 항목. 카드와 앨범 화면의 메뉴가 같이 쓴다.
struct KindPicker: View {
    @Environment(\.modelContext) private var context
    let album: Album

    var body: some View {
        let kind = Binding<AlbumKind>(
            get: { album.kind },
            set: { AlbumStore(context: context).setKind(album, to: $0) }
        )
        Picker(selection: kind) {
            ForEach(AlbumKind.allCases) { Label($0.label, systemImage: $0.symbol).tag($0) }
        } label: {
            Label("종류", systemImage: "tag")
        }
        .pickerStyle(.menu)
    }
}
