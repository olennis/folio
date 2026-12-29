import SwiftData
import XCTest
@testable import PhotoAlbum

@MainActor
final class AlbumStoreTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private var store: AlbumStore { AlbumStore(context: context) }

    override func setUp() async throws {
        container = try ModelContainer(
            for: Album.self, Photo.self, AlbumPhoto.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    override func tearDown() async throws {
        container = nil
    }

    private func count<T: PersistentModel>(_ type: T.Type) -> Int {
        (try? context.fetchCount(FetchDescriptor<T>())) ?? -1
    }

    private func ids(_ album: Album) -> [String] {
        album.orderedLinks.compactMap { $0.photo?.assetIdentifier }
    }

    // MARK: 정리 탭 앨범 표시

    func testOrganizeShowsEveryAlbumOfAPhotoButHidesLockedAlbumNames() {
        let year = store.createAlbum(title: "2024년")
        let jeju = store.createAlbum(title: "24년 제주 여행")
        let secret = store.createAlbum(title: "비밀")
        store.add(ids: ["a", "b"], to: year)
        store.add(ids: ["a"], to: jeju)
        store.add(ids: ["c"], to: secret)
        store.setLocked(secret, true)

        let names = OrganizeView.albumNames(in: context)
        XCTAssertEqual(Set(names["a"] ?? []), ["2024년", "24년 제주 여행"], "한 사진이 든 앨범을 모두 보여 준다")
        XCTAssertEqual(names["b"], ["2024년"])
        XCTAssertEqual(names["c"], [], "잠긴 앨범에만 든 사진은 앨범에 들었다는 것만 알린다")
        XCTAssertNil(names["d"], "앨범에 없는 사진은 미정리로 남는다")
        XCTAssertEqual(OrganizeView.label(names["c"]), "앨범에 든 사진")
        XCTAssertEqual(OrganizeView.label(nil), "미정리 사진")
    }

    func testOrganizeLabelPutsYearAlbumLast() {
        // 제주 여행을 나중에 넣어도 연도 앨범보다 먼저 보인다.
        let year = store.createAlbum(title: "2024년")
        let jeju = store.createAlbum(title: "24년 제주 여행")
        store.add(ids: ["a"], to: year)
        store.add(ids: ["a"], to: jeju)
        XCTAssertEqual(year.kind, .year)
        XCTAssertEqual(OrganizeView.albumNames(in: context)["a"], ["24년 제주 여행", "2024년"])
    }

    // MARK: 앨범 CRUD

    func testCreateRenameDeleteAlbum() {
        let album = store.createAlbum(title: "  제주 가족여행 ")
        XCTAssertEqual(album.title, "제주 가족여행")
        XCTAssertEqual(count(Album.self), 1)

        store.rename(album, to: "제주 2021")
        XCTAssertEqual(album.title, "제주 2021")

        store.rename(album, to: "   ")
        XCTAssertEqual(album.title, AlbumStore.untitled)

        store.delete(album)
        XCTAssertEqual(count(Album.self), 0)
    }

    func testNewAlbumGoesToFront() {
        let first = store.createAlbum(title: "A")
        let second = store.createAlbum(title: "B")
        XCTAssertLessThan(second.sortIndex, first.sortIndex)
    }

    // MARK: 사진 CRUD

    func testAddKeepsOrderAndSkipsDuplicates() {
        let album = store.createAlbum(title: "A")
        store.add(ids: ["p1", "p2"], to: album)
        let added = store.add(ids: ["p2", "p3", "p3"], to: album)

        XCTAssertEqual(added.count, 1)
        XCTAssertEqual(ids(album), ["p1", "p2", "p3"])
        XCTAssertEqual(count(Photo.self), 3)
        XCTAssertEqual(count(AlbumPhoto.self), 3)
    }

    func testPhotoBelongsToSeveralAlbums() throws {
        let trip = store.createAlbum(title: "제주 가족여행")
        let year = store.createAlbum(title: "2021년")
        store.add(ids: ["p1", "p2"], to: trip)
        store.add(ids: ["p1"], to: year)

        XCTAssertEqual(count(Photo.self), 2, "같은 사진은 한 번만 저장된다")
        XCTAssertEqual(count(AlbumPhoto.self), 3)

        let photo = try XCTUnwrap(year.orderedLinks.first?.photo)
        XCTAssertEqual(Set(store.albums(containing: photo).map(\.title)), ["제주 가족여행", "2021년"])
    }

    func testRemoveFromOneAlbumKeepsTheOther() throws {
        let trip = store.createAlbum(title: "제주 가족여행")
        let year = store.createAlbum(title: "2021년")
        store.add(ids: ["p1", "p2", "p3"], to: trip)
        store.add(ids: ["p1"], to: year)

        store.remove(try XCTUnwrap(trip.orderedLinks.first))

        XCTAssertEqual(ids(trip), ["p2", "p3"])
        XCTAssertEqual(trip.orderedLinks.map(\.position), [0, 1], "빠진 자리를 메운다")
        XCTAssertEqual(ids(year), ["p1"])
        XCTAssertEqual(count(Photo.self), 3)
    }

    func testRemovingFromLastAlbumDropsPhotoReference() throws {
        let album = store.createAlbum(title: "A")
        store.add(ids: ["p1"], to: album)

        store.remove(try XCTUnwrap(album.orderedLinks.first))

        XCTAssertEqual(count(Photo.self), 0)
        XCTAssertEqual(count(AlbumPhoto.self), 0)
        XCTAssertEqual(count(Album.self), 1)
    }

    func testDeleteAlbumKeepsPhotosUsedElsewhere() {
        let trip = store.createAlbum(title: "제주 가족여행")
        let year = store.createAlbum(title: "2021년")
        store.add(ids: ["p1", "p2"], to: trip)
        store.add(ids: ["p1"], to: year)

        store.delete(trip)

        XCTAssertEqual(count(Album.self), 1)
        XCTAssertEqual(ids(year), ["p1"])
        XCTAssertEqual(count(Photo.self), 1, "다른 앨범에 없는 p2만 사라진다")
        XCTAssertEqual(count(AlbumPhoto.self), 1)
    }

    func testSetAlbumsAddsAndRemovesMemberships() throws {
        let a = store.createAlbum(title: "A")
        let b = store.createAlbum(title: "B")
        let c = store.createAlbum(title: "C")
        store.add(ids: ["p1", "p2"], to: a)
        store.add(ids: ["p1"], to: b)
        let photo = try XCTUnwrap(a.orderedLinks.first?.photo)

        store.setAlbums([b, c], for: photo)

        XCTAssertEqual(ids(a), ["p2"])
        XCTAssertEqual(ids(b), ["p1"])
        XCTAssertEqual(ids(c), ["p1"])
        XCTAssertEqual(count(AlbumPhoto.self), 3)
    }

    func testMoveReordersWithinOneAlbumOnly() throws {
        let a = store.createAlbum(title: "A")
        let b = store.createAlbum(title: "B")
        store.add(ids: ["p1", "p2", "p3"], to: a)
        store.add(ids: ["p1", "p2", "p3"], to: b)

        store.move(try XCTUnwrap(a.orderedLinks.first), by: 2)
        XCTAssertEqual(ids(a), ["p2", "p3", "p1"])
        XCTAssertEqual(ids(b), ["p1", "p2", "p3"], "순서는 앨범마다 따로다")

        store.move(try XCTUnwrap(a.orderedLinks.last), by: 5)
        XCTAssertEqual(ids(a), ["p2", "p3", "p1"], "끝을 넘어가지 않는다")
    }

    // MARK: 정렬

    private func day(_ value: Double) -> Date { Date(timeIntervalSince1970: value * 86_400) }

    func testAlbumSortsByDateWithUndatedPhotosLast() {
        let album = store.createAlbum(title: "A")
        XCTAssertEqual(album.sort, .date, "새 앨범은 날짜순으로 시작한다")
        store.add([(id: "none", takenAt: nil), (id: "d3", takenAt: day(3)), (id: "d1", takenAt: day(1))], to: album)
        XCTAssertEqual(ids(album), ["d1", "d3", "none"])
        XCTAssertEqual(album.coverIdentifier, "d1", "표지는 보이는 첫 사진을 따른다")

        store.add([(id: "d2", takenAt: day(2)), (id: "d3b", takenAt: day(3))], to: album)
        XCTAssertEqual(ids(album), ["d1", "d2", "d3", "d3b", "none"], "새 사진은 날짜 자리에 끼우고, 같은 날짜는 넣은 순서")
    }

    func testSwitchingSortKeepsManualOrder() throws {
        let album = store.createAlbum(title: "A")
        store.setSort(album, to: .manual)
        store.add([(id: "d3", takenAt: day(3)), (id: "d1", takenAt: day(1)), (id: "d2", takenAt: day(2))], to: album)
        XCTAssertEqual(ids(album), ["d3", "d1", "d2"])
        store.move(try XCTUnwrap(album.orderedLinks.last), by: -2)
        XCTAssertEqual(ids(album), ["d2", "d3", "d1"])

        let revision = album.revision
        store.setSort(album, to: .date)
        XCTAssertGreaterThan(album.revision, revision, "화면이 목록을 다시 구해야 한다")
        XCTAssertEqual(ids(album), ["d1", "d2", "d3"])
        XCTAssertEqual(album.coverIdentifier, "d1")

        // 날짜순일 때 빼고 되돌리고 더해도 손으로 정한 순서는 남는다.
        let removed = try XCTUnwrap(store.remove(try XCTUnwrap(album.orderedLinks.last)))
        XCTAssertEqual(ids(album), ["d1", "d2"])
        XCTAssertNotNil(store.restore(removed, to: album))
        XCTAssertEqual(ids(album), ["d1", "d2", "d3"])
        store.add([(id: "d0", takenAt: day(0))], to: album)
        XCTAssertEqual(ids(album), ["d0", "d1", "d2", "d3"])

        store.setSort(album, to: .manual)
        XCTAssertEqual(ids(album), ["d2", "d3", "d1", "d0"], "새 사진은 수동 순서의 맨 뒤")
        XCTAssertEqual(album.coverIdentifier, "d2")
    }

    func testCoverFallsBackWhenCoverPhotoIsRemoved() throws {
        let album = store.createAlbum(title: "A")
        store.add(ids: ["p1", "p2"], to: album)
        let second = try XCTUnwrap(album.orderedLinks.last)

        store.setCover(album, to: second.photo)
        XCTAssertEqual(album.coverIdentifier, "p2")

        store.remove(second)
        XCTAssertEqual(album.coverIdentifier, "p1")
    }

    func testRemovedPhotoCanBeRestoredToSamePlace() throws {
        let album = store.createAlbum(title: "A")
        store.add(ids: ["p1", "p2", "p3"], to: album)
        let middle = try XCTUnwrap(album.orderedLinks.dropFirst().first)
        store.setCover(album, to: middle.photo)

        let removed = try XCTUnwrap(store.remove(middle))
        XCTAssertEqual(ids(album), ["p1", "p3"])
        XCTAssertEqual(count(Photo.self), 2)

        XCTAssertNotNil(store.restore(removed, to: album))
        XCTAssertEqual(ids(album), ["p1", "p2", "p3"])
        XCTAssertEqual(album.coverIdentifier, "p2", "표지였던 사진은 표지로 돌아온다")
        XCTAssertEqual(count(Photo.self), 3)

        XCTAssertNil(store.restore(removed, to: album), "이미 들어 있으면 다시 넣지 않는다")
        XCTAssertEqual(count(AlbumPhoto.self), 3)
    }

    // MARK: 앨범에서 뺀 사진 기억

    /// 다른 테스트나 앱의 기록과 섞이지 않는 저장소.
    private func isolatedStore() -> AlbumStore {
        AlbumStore(context: context, rejections: AlbumRejections(defaults: UserDefaults(suiteName: "rejections-\(UUID())")!))
    }

    func testRemovedPhotoIsRememberedOnlyForThatAlbumUntilPutBack() throws {
        let store = isolatedStore()
        let a = store.createAlbum(title: "A")
        let b = store.createAlbum(title: "B")
        store.add(ids: ["p1", "p2"], to: a)
        store.add(ids: ["p1"], to: b)

        let removed = try XCTUnwrap(store.remove(try XCTUnwrap(a.orderedLinks.first)))
        XCTAssertEqual(store.rejections.assetIDs(for: a.id), ["p1"])
        XCTAssertTrue(store.rejections.assetIDs(for: b.id).isEmpty, "다른 앨범에는 영향이 없다")

        store.restore(removed, to: a)
        XCTAssertTrue(store.rejections.assetIDs(for: a.id).isEmpty, "실행 취소하면 잊는다")

        store.remove(try XCTUnwrap(a.orderedLinks.first))
        XCTAssertTrue(store.add([(id: "p1", takenAt: nil)], to: a, skippingRejected: true).isEmpty, "한꺼번에 넣을 때는 건너뛴다")
        XCTAssertEqual(store.add(ids: ["p1"], to: a).count, 1, "직접 고르면 들어간다")
        XCTAssertTrue(store.rejections.assetIDs(for: a.id).isEmpty, "직접 다시 넣으면 잊는다")

        store.remove(try XCTUnwrap(a.orderedLinks.first), remembering: false)
        XCTAssertTrue(store.rejections.assetIDs(for: a.id).isEmpty, "사용자가 뺀 것이 아니면 남기지 않는다")
    }

    func testAlbumPickerAndDeleteKeepRejectionsInStep() throws {
        let store = isolatedStore()
        let a = store.createAlbum(title: "A")
        let b = store.createAlbum(title: "B")
        store.add(ids: ["p1", "p2"], to: a)
        let photo = try XCTUnwrap(a.orderedLinks.first?.photo)

        store.setAlbums([b], for: photo)
        XCTAssertEqual(store.rejections.assetIDs(for: a.id), ["p1"], "앨범 선택에서 푼 것도 뺀 것이다")
        store.setAlbums([a, b], for: photo)
        XCTAssertTrue(store.rejections.assetIDs(for: a.id).isEmpty)

        store.remove(try XCTUnwrap(a.orderedLinks.first))
        let id = a.id
        store.delete(a)
        XCTAssertTrue(store.rejections.assetIDs(for: id).isEmpty, "앨범을 지우면 기록도 지운다")
    }

    func testRemovingSeveralPhotosCanBeUndoneToSamePlaces() {
        let store = isolatedStore()
        let album = store.createAlbum(title: "A")
        store.add(ids: ["p1", "p2", "p3", "p4", "p5"], to: album)
        let removed = store.remove(assetIDs: ["p1", "p2", "p4", "elsewhere"], from: album)
        XCTAssertEqual(removed.count, 3)
        XCTAssertEqual(ids(album), ["p3", "p5"])

        store.restore(removed, to: album)
        XCTAssertEqual(ids(album), ["p1", "p2", "p3", "p4", "p5"])
        XCTAssertTrue(store.rejections.assetIDs(for: album.id).isEmpty)
    }

    func testPersonAlbumPrefersLinkThenSameNamedPersonAlbum() {
        let store = isolatedStore()
        let linked = store.createAlbum(title: "우리 딸", kind: .person)
        let named = store.createAlbum(title: "서윤", kind: .person)
        store.createAlbum(title: "하온", kind: .custom)
        XCTAssertEqual(store.personAlbum(id: linked.id, name: "서윤")?.id, linked.id)
        XCTAssertEqual(store.personAlbum(id: UUID(), name: "서윤")?.id, named.id, "이어 둔 앨범이 지워졌으면 이름으로 찾는다")
        XCTAssertNil(store.personAlbum(id: nil, name: "하온"), "인물 앨범만 본다")
        XCTAssertNil(store.personAlbum(id: nil, name: nil))
    }
}
