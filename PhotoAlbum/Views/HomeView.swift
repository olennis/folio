import Combine
import SwiftData
import SwiftUI

/// 홈: 내 사람들(인물 앨범과 이어진 사람), 예전 이맘때의 앨범, 자주 보는 인물, 최근 본 앨범을 먼저 꺼내 놓는다.
struct HomeView: View {
    @Query(sort: [SortDescriptor(\Album.sortIndex), SortDescriptor(\Album.createdAt, order: .reverse)])
    private var albums: [Album]
    @Environment(\.modelContext) private var context
    @Namespace private var zoom
    /// 몇 년 전 오늘의 앨범. 모든 사진을 훑어야 해서 백그라운드에서 구해 둔다.
    @State private var memories: [BackgroundQueries.MemoryResult] = []
    @ObservedObject private var pro = ProStore.shared
    @State private var paywall: ProPaywall.Reason?
    @State private var settings = false
    /// 내 사람들 줄의 칸 폭. 큰 글자에서 이름이 덜 잘리게 글자 크기를 따라간다.
    @ScaledMetric(relativeTo: .subheadline) private var personWidth: CGFloat = 84
    /// 인물 앨범과 이어진 사람. 사진이 많은 순.
    @State private var myPeople: [PersonSummary] = []
    /// 사람마다 앨범에 아직 안 넣은 새 사진 수는 "새 사진 채우기" 제안에서 센다.
    @ObservedObject private var auto = AutoClassifyModel.shared
    /// 홈에서 제안을 한 번 구했는지. 얼굴 분석 중 사람이 바뀔 때마다 보관함 전체를 다시 훑지 않게 한다.
    @State private var askedSuggestions = false
    @AppStorage(PeopleSettings.enabledKey) private var peopleEnabled = false
    @ObservedObject private var access = PhotoAccess.shared
    let openLibrary: () -> Void

    /// 앨범이 늘거나 줄거나 사진이 바뀌면 달라지는 값. 이때만 다시 구한다.
    private var albumsKey: [Int] {
        albums.map(\.revision) + [albums.count, albums.filter(\.isLocked).count]
    }

    var body: some View {
        let features = features
        let recent = HomeFeed.recent(in: albums)
        let people = peopleWithAlbums
        // 인물 찾기를 켰지만 아직 이어진 사람이 없으면, 진행과 "누구예요?"를 홈 맨 위에 둔다.
        // 처음 켤 때 안내에서 약속한 다음 행동이 정리 탭 안에 묻히지 않게 한다.
        let showsPeopleSetup = peopleEnabled && people.isEmpty && PhotoLibrary.canRead
        NavigationStack {
            Group {
                if access.status == .denied || access.status == .restricted {
                    ContentUnavailableView {
                        Label("사진에 접근할 수 없어요", systemImage: "photo.badge.exclamationmark")
                    } description: {
                        Text("설정에서 Pholio의 사진 접근을 허용하면 사람별 앨범을 만들고 사진을 보여 드려요.")
                    } actions: {
                        Button("설정 열기") { PhotoAccess.openSettings() }
                            .buttonStyle(.prominent)
                            .accessibilityIdentifier("home-open-settings")
                    }
                } else if !showsPeopleSetup && people.isEmpty && features.isEmpty && recent.isEmpty {
                    ContentUnavailableView {
                        Label("아직 꺼내 놓을 것이 없어요", systemImage: "sparkles")
                    } description: {
                        Text(peopleEnabled
                             ? "앨범을 열어 보면 최근 본 앨범이 여기에 모여요. 예전 이맘때 찍은 사진이 있으면 그 앨범도 꺼내 드려요."
                             : "인물 찾기를 켜면 같은 사람이 나온 사진을 모아 그 사람의 앨범을 만들어 드려요. 앨범을 열어 보면 최근 본 앨범도 여기에 모여요.")
                    } actions: {
                        Button("보관함 열기", action: openLibrary)
                            .buttonStyle(.prominent)
                    }
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 28) {
                            if access.status == .limited { AccessBanner() }
                            if showsPeopleSetup { AutoClassifySection() }
                            if !people.isEmpty { myPeopleRow(people) }
                            if let first = features.first {
                                // 무료일 때는 첫 추천만 흐리게 보여 주고 Pro로 안내한다.
                                if pro.isPro { featured(features) } else { lockedFeature(first) }
                            }
                            if !recent.isEmpty { recents(recent) }
                        }
                        .padding(.vertical, 8)
                    }
                }
            }
            .navigationTitle("홈")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        paywall = .upgrade
                    } label: {
                        Label(pro.isPro ? "Pholio Pro 사용 중" : "Pholio Pro",
                              systemImage: pro.isPro ? "checkmark.seal.fill" : "sparkles")
                    }
                    .accessibilityIdentifier("pro-button")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("설정", systemImage: "gearshape") { settings = true }
                        .accessibilityIdentifier("settings-button")
                }
            }
            .sheet(item: $paywall) { ProPaywall(reason: $0) }
            .sheet(isPresented: $settings) { SettingsView() }
            .task(id: albumsKey) {
                memories = await BackgroundQueries.memories(container: context.container, today: AppClock.today)
            }
            .task { await loadPeople() }
            // 얼굴 분석 중에는 묶음마다 바뀌므로, 잠잠해지면 한 번 다시 읽는다.
            .onReceive(PeopleIndexer.shared.$revision.debounce(for: .seconds(2), scheduler: RunLoop.main)) { _ in
                Task { await loadPeople() }
            }
            .navigationDestination(for: HomeRoute.self) { route in
                AlbumDetailView(album: route.album)
                    .zoomDestination(id: route.source, in: zoom)
            }
        }
    }

    /// 내 사람들: 이어 둔 인물 앨범이 있고 잠기지 않은 사람.
    private var peopleWithAlbums: [(person: PersonSummary, album: Album)] {
        myPeople.compactMap { person in
            guard let id = person.albumID, let album = albums.first(where: { $0.id == id }), !album.isLocked else { return nil }
            return (person, album)
        }
    }

    /// 인물 앨범마다 아직 안 넣은 새 사진 수.
    private var newPhotos: [UUID: Int] {
        var result: [UUID: Int] = [:]
        for item in auto.suggestions {
            if case .person = item.source, let album = item.targetAlbumID { result[album] = item.assetIDs.count }
        }
        return result
    }

    private func loadPeople() async {
        guard PeopleSettings.isEnabled, let container = PeopleIndexer.shared.container else {
            myPeople = []
            return
        }
        let all = await Task.detached(priority: .userInitiated) { PeopleQuery.people(in: container) }.value
        let linked = all.filter { $0.albumID != nil }
        if linked != myPeople { myPeople = linked }
        // 새 사진 수와, 연결 기능 전에 만든 인물 앨범의 연결은 제안을 구할 때 정해진다. 정리 탭을 열기 전이면 한 번 구한다.
        if !all.isEmpty, !askedSuggestions, auto.suggestions.isEmpty, !auto.isRefreshing {
            askedSuggestions = true
            auto.refresh(container: context.container)
        }
    }

    private func myPeopleRow(_ people: [(person: PersonSummary, album: Album)]) -> some View {
        let counts = newPhotos
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                header("내 사람들")
                Spacer()
                NavigationLink("모두 보기") { PeopleView() }
                    .font(.subheadline)
                    .padding(.trailing, 20)
                    .accessibilityIdentifier("home-people-all")
            }
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 16) {
                    ForEach(people, id: \.person.id) { item in
                        let source = "person-\(item.person.id.uuidString)"
                        let count = counts[item.album.id] ?? 0
                        NavigationLink(value: HomeRoute(album: item.album, source: source)) {
                            VStack(spacing: 6) {
                                FaceThumbnail(assetID: item.person.faceAssetID, box: item.person.faceBox, size: 76)
                                    .zoomSource(id: source, in: zoom, cornerRadius: 38)
                                    .overlay(alignment: .topTrailing) {
                                        if count > 0 {
                                            Text(count > 99 ? "99+" : "\(count)")
                                                .font(.caption2.weight(.bold))
                                                .monospacedDigit()
                                                .foregroundStyle(Color.onAccent)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Color.accentColor, in: Capsule())
                                                .offset(x: 4, y: -2)
                                        }
                                    }
                                Text(item.album.title)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                            }
                            .frame(width: personWidth)
                        }
                        .buttonStyle(PressableStyle())
                        .accessibilityLabel(Text(count > 0 ? "\(item.album.title), 새 사진 \(count)장" : item.album.title))
                        .accessibilityIdentifier("home-person")
                    }
                }
            }
            .contentMargins(.horizontal, 20, for: .scrollContent)
            .scrollIndicators(.hidden)
        }
    }

    /// 추천 앨범: 몇 년 전 오늘의 앨범이 먼저(인물 앨범이 앞, "2년 전 오늘의 하온"), 그다음 자주 보는 인물.
    private var features: [Feature] {
        var used: Set<UUID> = []
        var result: [Feature] = []
        let found = memories.compactMap { memory -> (memory: BackgroundQueries.MemoryResult, album: Album)? in
            guard let album = albums.first(where: { $0.id == memory.albumID }), !album.isLocked else { return nil }
            return (memory, album)
        }
        // 같은 날의 앨범 가운데 인물 앨범을 먼저 보여 준다(정렬은 안정적이라 나머지 순서는 그대로).
        for (memory, album) in found.filter({ $0.album.kind == .person }) + found.filter({ $0.album.kind != .person }) {
            used.insert(album.id)
            result.append(Feature(
                headline: album.kind == .person ? "\(memory.headline)의 \(album.title)" : memory.headline,
                symbol: "clock.arrow.circlepath",
                album: album,
                coverIdentifier: memory.coverIdentifier
            ))
        }
        for album in HomeFeed.frequentPeople(in: albums) where !used.contains(album.id) {
            used.insert(album.id)
            result.append(Feature(
                headline: "자주 보는 인물",
                symbol: "person.crop.circle",
                album: album,
                coverIdentifier: album.coverIdentifier
            ))
        }
        return result
    }

    private func header(_ title: String) -> some View {
        Text(title)
            .font(.title2.bold())
            .padding(.horizontal, 20)
            .accessibilityAddTraits(.isHeader)
    }

    private func featured(_ items: [Feature]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            header("추천 앨범")
            ScrollView(.horizontal) {
                LazyHStack(spacing: 12) {
                    ForEach(items) { item in
                        NavigationLink(value: HomeRoute(album: item.album, source: item.id)) {
                            FeatureCard(feature: item)
                                .containerRelativeFrame(.horizontal) { width, _ in max(width - 72, 200) }
                                .frame(height: 380)
                        }
                        .buttonStyle(PressableStyle(scale: 0.98))
                        .zoomSource(id: item.id, in: zoom, cornerRadius: 22)
                        .accessibilityLabel(Text("\(item.headline), \(item.album.title), \(item.album.summary)"))
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .contentMargins(.horizontal, 20, for: .scrollContent)
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        }
    }

    private func lockedFeature(_ item: Feature) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return VStack(alignment: .leading, spacing: 12) {
            header("추천 앨범")
            Button { paywall = .memories } label: {
                AlbumCover(identifier: item.coverIdentifier, pixels: 400)
                    .blur(radius: 18)
                    .overlay { Color.black.opacity(0.2) }
                    .overlay {
                        VStack(spacing: 10) {
                            Label(item.headline, systemImage: item.symbol)
                                .font(.headline)
                            Text("Pholio Pro로 열어 보기")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                                .labelGlass(cornerRadius: 16)
                        }
                        .foregroundStyle(.white)
                        .environment(\.colorScheme, .dark)
                    }
                    .frame(height: 220)
                    .clipShape(shape)
                    .contentShape(shape)
            }
            .buttonStyle(PressableStyle(scale: 0.98))
            .padding(.horizontal, 20)
            .accessibilityLabel(Text("\(item.headline), Pholio Pro로 열어 보기"))
            .accessibilityIdentifier("locked-feature")
        }
    }

    private func recents(_ items: [Album]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            header("최근 본 앨범")
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(items, id: \.id) { album in
                        let source = "recent-\(album.id.uuidString)"
                        NavigationLink(value: HomeRoute(album: album, source: source)) {
                            VStack(alignment: .leading, spacing: 6) {
                                AlbumCover(identifier: album.coverIdentifier, pixels: 500)
                                    .frame(width: 150, height: 150)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .zoomSource(id: source, in: zoom, cornerRadius: 12)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(album.title)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text(album.periodText() ?? "사진 \(album.photoCount.formatted())장")
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            .frame(width: 150, alignment: .leading)
                        }
                        .buttonStyle(PressableStyle())
                        .accessibilityIdentifier("recent-album")
                    }
                }
            }
            .contentMargins(.horizontal, 20, for: .scrollContent)
            .scrollIndicators(.hidden)
        }
    }
}

struct HomeRoute: Hashable {
    let album: Album
    /// 줌 전환이 시작될 카드.
    let source: String
}

/// 홈의 큰 추천 카드 하나.
struct Feature: Identifiable {
    let headline: String
    let symbol: String
    let album: Album
    let coverIdentifier: String?
    var id: String { "feature-\(album.id.uuidString)" }
}

struct FeatureCard: View {
    let feature: Feature

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        AlbumCover(identifier: feature.coverIdentifier, pixels: 1000)
            .overlay(alignment: .topLeading) {
                Label(feature.headline, systemImage: feature.symbol)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .labelGlass(cornerRadius: 16)
                    .environment(\.colorScheme, .dark)
                    .padding(14)
            }
            .overlay(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(feature.album.title)
                        .font(.title3.bold())
                        .lineLimit(1)
                    Text(feature.album.summary)
                        .font(.footnote.weight(.medium))
                        .opacity(0.9)
                        .lineLimit(1)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .labelGlass(cornerRadius: 18)
                .environment(\.colorScheme, .dark)
                .padding(12)
            }
            .clipShape(shape)
            .contentShape(shape)
            .shadow(color: .black.opacity(0.16), radius: 12, y: 6)
    }
}

/// 앨범 표지. 사진이 없으면 빈 틀을 그린다.
struct AlbumCover: View {
    let identifier: String?
    var pixels: CGFloat = 600

    var body: some View {
        if let identifier {
            AssetImage(id: identifier, pixels: pixels)
        } else {
            Color(.tertiarySystemFill)
                .overlay { Image(systemName: "photo").font(.title2).foregroundStyle(.secondary) }
        }
    }
}
