import SwiftData
import SwiftUI

enum AppTab: Hashable {
    case home, library, organize, search
}

/// 하단 탭 바와 그 위의 미니 바. 탭마다 자기 내비게이션 스택을 가진다.
struct RootView: View {
    @Query private var albums: [Album]
    @ObservedObject private var session = ViewingSession.shared
    @Environment(\.scenePhase) private var scenePhase
    /// 미니 바 썸네일에서 뷰어가 커지며 열리고, 아래로 끌어 닫으면 썸네일로 돌아간다.
    @Namespace private var zoom
    @State private var tab = AppTab.library
    @State private var resuming: ResumeTarget?
    @State private var onboarding = Onboarding.isNeeded
    @ObservedObject private var access = PhotoAccess.shared

    /// 미니 바가 돌아갈 자리. 앨범이 지워졌거나 사진이 빠졌으면 없다.
    private var target: ResumeTarget? {
        if let reference = session.photosAlbum {
            guard let id = session.assetIdentifier, let asset = PhotoLibrary.asset(id) else { return nil }
            return ResumeTarget(
                source: .photos(PhotosAlbum(id: reference.id, title: reference.title, kind: .user, count: 0)),
                assetIdentifier: id, name: nil, takenAt: asset.creationDate, albumTitle: reference.title
            )
        }
        guard let albumID = session.albumID, let assetIdentifier = session.assetIdentifier,
              // 비밀 앨범의 사진은 미니 바에 띄우지 않는다.
              let album = albums.first(where: { $0.id == albumID }), !album.isLocked,
              let link = album.orderedLinks.first(where: { $0.photo?.assetIdentifier == assetIdentifier }),
              let photo = link.photo
        else { return nil }
        return ResumeTarget(
            source: .pholio(album, linkID: link.id), assetIdentifier: assetIdentifier,
            name: photo.displayTitle, takenAt: photo.takenAt, albumTitle: album.title
        )
    }

    var body: some View {
        tabs
            // 처음 켤 때 안내 뒤에 사진 권한을 받으면, 권한 전에 비어 있던 표지·사진을 다시 그린다.
            .id(access.status)
            .fullScreenCover(item: $resuming) { target in
                Group {
                    switch target.source {
                    case .pholio(let album, let linkID): ViewerHost(album: album, startID: linkID)
                    case .photos(let album): PhotosViewerHost(album: album, currentID: target.assetIdentifier)
                    }
                }
                .zoomDestination(id: MiniBar.zoomID, in: zoom)
            }
            .fullScreenCover(isPresented: $onboarding) { OnboardingView() }
            // 앱을 떠나면 열어 둔 비밀 앨범을 모두 다시 잠근다.
            .onChange(of: scenePhase) { _, phase in
                // 다른 앱에서 사진을 지우고 돌아왔을 수 있다. 앨범에 든 사진만 조회한다.
                if phase == .active { MissingPhotoObserver.shared.foreground() }
                if phase == .background {
                    SecretLock.shared.lockAll()
                    // 남은 얼굴 분석은 충전 중일 때 이어서 한다.
                    PeopleIndexer.shared.scheduleBackgroundTask()
                }
            }
    }

    @ViewBuilder
    private var tabs: some View {
        let target = target
        if #available(iOS 26.1, *) {
            // 음악 앱의 미니 플레이어 자리. 탭 바 위에 시스템이 유리 재질로 띄운다.
            modernTabs(legacy: nil).tabViewBottomAccessory(isEnabled: target != nil) {
                if let target { MiniBar(target: target, zoom: zoom) { resuming = target } }
            }
        } else {
            modernTabs(legacy: target)
        }
    }

    /// `legacy`: 시스템 미니 바 자리가 없는 OS(26.1 미만)에서 탭 내용 아래에 직접 붙일 미니 바.
    private func modernTabs(legacy: ResumeTarget?) -> some View {
        TabView(selection: $tab) {
            Tab("보관함", systemImage: "rectangle.stack.fill", value: AppTab.library) {
                LibraryView().modifier(LegacyMiniBarInset(target: legacy, zoom: zoom) { resuming = $0 })
            }
            Tab("홈", systemImage: "house.fill", value: AppTab.home) {
                HomeView(openLibrary: openLibrary).modifier(LegacyMiniBarInset(target: legacy, zoom: zoom) { resuming = $0 })
            }
            Tab("정리", systemImage: "tray.full.fill", value: AppTab.organize) {
                OrganizeView().modifier(LegacyMiniBarInset(target: legacy, zoom: zoom) { resuming = $0 })
            }
            Tab("검색", systemImage: "magnifyingglass", value: AppTab.search, role: .search) {
                SearchView().modifier(LegacyMiniBarInset(target: legacy, zoom: zoom) { resuming = $0 })
            }
        }
    }

    private func openLibrary() { tab = .library }
}

/// 화면이 자기 아래 바를 띄우는 동안 iOS 26.1 미만의 미니 바를 숨겨 달라고 알린다.
/// 밀어 올린 화면(앨범·인물 상세)에서는 PreferenceKey가 탭 내용까지 올라오지 않아 공유 객체로 모은다.
@MainActor
final class MiniBarVisibility: ObservableObject {
    static let shared = MiniBarVisibility()
    @Published private(set) var hiders: Set<UUID> = []

    func set(_ id: UUID, hides: Bool) {
        if hides { hiders.insert(id) } else { hiders.remove(id) }
    }
}

private struct HidesLegacyMiniBar: ViewModifier {
    let active: Bool
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear { MiniBarVisibility.shared.set(id, hides: active) }
            .onChange(of: active) { _, active in MiniBarVisibility.shared.set(id, hides: active) }
            .onDisappear { MiniBarVisibility.shared.set(id, hides: false) }
    }
}

extension View {
    /// 이 화면이 보이는 동안(그리고 `active`인 동안) iOS 26.1 미만에서 직접 띄우는 미니 바를 숨긴다.
    func hidesLegacyMiniBar(_ active: Bool = true) -> some View {
        modifier(HidesLegacyMiniBar(active: active))
    }
}

/// 시스템 미니 바 자리가 없는 OS(26.1 미만)의 미니 바. 탭 내용의 아래 안전 영역에 붙여 탭 바 바로 위에 놓고,
/// 그만큼 목록이 올라오게 해 마지막 줄을 가리지 않는다. 탭 바 높이를 어림하지 않는다.
struct LegacyMiniBarInset: ViewModifier {
    let target: ResumeTarget?
    var zoom: Namespace.ID?
    let open: (ResumeTarget) -> Void
    @ObservedObject private var visibility = MiniBarVisibility.shared
    /// 큰 글자에서 제목이 잘리지 않게 글자 크기를 따라간다.
    @ScaledMetric(relativeTo: .subheadline) private var height: CGFloat = 48

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let target, visibility.hiders.isEmpty {
                    MiniBar(target: target, zoom: zoom) { open(target) }
                        .frame(height: height)
                        .labelGlass(cornerRadius: 24)
                        .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 8)
                }
            }
    }
}

/// 미니 바가 가리키는 사진.
struct ResumeTarget: Identifiable {
    enum Source {
        case pholio(Album, linkID: UUID)
        case photos(PhotosAlbum)
    }

    let source: Source
    let assetIdentifier: String
    /// 사용자가 붙인 사진 이름.
    let name: String?
    let takenAt: Date?
    let albumTitle: String
    var id: String { "\(albumTitle)#\(assetIdentifier)" }
}

/// 보던 사진으로 돌아가는 막대. 누르면 그 사진이 뷰어로 열린다.
struct MiniBar: View {
    static let zoomID = "mini-bar"
    let target: ResumeTarget
    /// 있으면 썸네일이 뷰어 줌 전환의 출발점이 된다.
    var zoom: Namespace.ID?
    let action: () -> Void

    private var title: String {
        target.name
            ?? target.takenAt?.formatted(date: .long, time: .omitted)
            ?? "날짜 정보 없음"
    }

    @ViewBuilder
    private var thumbnail: some View {
        let image = AssetImage(id: target.assetIdentifier, pixels: 120)
            .frame(width: 30, height: 30)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        if let zoom {
            image.zoomSource(id: Self.zoomID, in: zoom, cornerRadius: 6)
        } else {
            image
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                thumbnail
                VStack(alignment: .leading, spacing: 0) {
                    Text(title)
                        .font(.footnote.weight(.semibold))
                        .lineLimit(1)
                    Text(target.albumTitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.up")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.98))
        .foregroundStyle(.primary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("보던 사진으로 돌아가기, \(title), \(target.albumTitle)"))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("mini-bar")
    }
}
