import SwiftData
import XCTest
@testable import PhotoAlbum

/// 정리 탭의 사진 지우기. 실제 사진 보관함은 건드리지 않고 가짜 삭제로 확인한다.
@MainActor
final class PhotoDeletionTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private var store: AlbumStore { AlbumStore(context: context) }
    private var defaults: UserDefaults!
    private let suite = "PhotoDeletionTests"

    override func setUp() async throws {
        container = try ModelContainer(
            for: Album.self, Photo.self, AlbumPhoto.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        container = nil
    }

    private func ids(_ album: Album) -> [String] {
        album.orderedLinks.compactMap { $0.photo?.assetIdentifier }
    }

    private func photoCount() -> Int {
        (try? context.fetchCount(FetchDescriptor<Photo>())) ?? -1
    }

    // MARK: forgetAssets

    func testForgetAssetsRemovesFromEveryAlbumAndRecountsAndReorders() {
        let trip = store.createAlbum(title: "제주 여행")
        let year = store.createAlbum(title: "2024년")
        store.add(ids: ["a", "b", "c", "d"], to: trip)
        store.add(ids: ["b", "e"], to: year)

        let touched = store.forgetAssets(["b", "c"])

        XCTAssertEqual(touched, 2, "지운 사진이 든 앨범 둘이 바뀐다")
        XCTAssertEqual(ids(trip), ["a", "d"])
        XCTAssertEqual(trip.orderedLinks.map(\.position), [0, 1], "순서를 빈칸 없이 다시 매긴다")
        XCTAssertEqual(trip.photoCount, 2, "저장해 둔 사진 수를 다시 센다")
        XCTAssertEqual(ids(year), ["e"])
        XCTAssertEqual(year.photoCount, 1)
        XCTAssertEqual(photoCount(), 3, "지운 사진의 기록(b, c)은 남지 않는다")
    }

    func testForgetAssetsClearsCoverAndFallsBackToFirstPhoto() {
        let album = store.createAlbum(title: "가족")
        store.add(ids: ["a", "b", "c"], to: album)
        store.setCover(album, to: album.orderedLinks[1].photo)
        XCTAssertEqual(album.coverIdentifier, "b")

        store.forgetAssets(["b"])

        XCTAssertNil(album.coverAssetIdentifier, "지운 사진이 표지였으면 표지를 비운다")
        XCTAssertEqual(album.coverIdentifier, "a", "표지는 첫 사진으로 돌아간다")
    }

    func testForgetAssetsKeepsCoverOfOtherPhotos() {
        let album = store.createAlbum(title: "가족")
        store.add(ids: ["a", "b", "c"], to: album)
        store.setCover(album, to: album.orderedLinks[2].photo)

        store.forgetAssets(["a"])

        XCTAssertEqual(album.coverIdentifier, "c")
        XCTAssertEqual(album.cachedFirstAsset, "b", "첫 사진 저장값도 다시 구한다")
    }

    func testForgetAssetsCleansPersonAndLockedAlbumsToo() {
        let person = store.createAlbum(title: "서윤", kind: .person)
        let secret = store.createAlbum(title: "비밀")
        store.add(ids: ["a", "b"], to: person)
        store.add(ids: ["b", "c"], to: secret)
        store.setLocked(secret, true)

        store.forgetAssets(["b"])

        XCTAssertEqual(ids(person), ["a"], "인물 앨범도 보통 앨범과 같이 정리한다")
        XCTAssertEqual(person.photoCount, 1)
        XCTAssertEqual(ids(secret), ["c"], "비밀 앨범 레코드도 정리한다")
        XCTAssertTrue(secret.isLocked, "잠금은 그대로")
    }

    func testForgetAssetsIgnoresPhotosNotInAnyAlbum() {
        let album = store.createAlbum(title: "가족")
        store.add(ids: ["a"], to: album)
        XCTAssertEqual(store.forgetAssets(["x", "y"]), 0, "앨범에 없던 사진은 바꿀 것이 없다")
        XCTAssertEqual(ids(album), ["a"])
    }

    // MARK: 잠긴 앨범 사진 빼기

    func testLockedAssetIDsIncludePhotosAlsoInOpenAlbums() {
        let open = store.createAlbum(title: "여행")
        let secret = store.createAlbum(title: "비밀")
        store.add(ids: ["a", "b"], to: open)
        store.add(ids: ["b", "c"], to: secret)
        store.setLocked(secret, true)

        XCTAssertEqual(store.lockedAssetIDs(among: ["a", "b", "c", "d"]), ["b", "c"])
    }

    func testPlanSkipsLockedAndKeepsOrder() {
        let plan = PhotoDeletionPlan(selected: ["a", "b", "c", "d"], locked: ["b", "d"])
        XCTAssertEqual(plan.deletable, ["a", "c"])
        XCTAssertEqual(plan.skippedLocked, ["b", "d"])
    }

    // MARK: 지우기 흐름

    private final class FakeDeleter: PhotoDeleting, @unchecked Sendable {
        enum Mode { case succeed, cancel, fail }
        var mode: Mode
        var requests: [[String]] = []
        init(_ mode: Mode) { self.mode = mode }

        func delete(_ ids: [String]) async throws {
            requests.append(ids)
            switch mode {
            case .succeed: return
            case .cancel: throw PhotoDeletionError.cancelled
            case .fail: throw NSError(domain: "test", code: 1)
            }
        }
    }

    private func deleter(_ fake: FakeDeleter, faces: @escaping (Set<String>) -> Void = { _ in }) -> (PhotoDeleter, ViewingSession) {
        let viewing = ViewingSession(defaults: defaults)
        return (PhotoDeleter(deleter: fake, forgetFaces: { faces($0) }, viewing: viewing), viewing)
    }

    func testDeletingSkipsLockedPhotosAndCleansUp() async {
        let open = store.createAlbum(title: "여행")
        let secret = store.createAlbum(title: "비밀")
        store.add(ids: ["a", "b"], to: open)
        store.add(ids: ["c"], to: secret)
        store.setLocked(secret, true)
        let fake = FakeDeleter(.succeed)
        var forgottenFaces: Set<String> = []
        let (photoDeleter, viewing) = deleter(fake) { forgottenFaces = $0 }
        viewing.record(album: open, assetIdentifier: "a")

        let outcome = await photoDeleter.delete(["a", "c", "z"], store: store)

        XCTAssertEqual(fake.requests, [["a", "z"]], "잠긴 앨범 사진(c)은 요청에서 뺀다")
        XCTAssertEqual(outcome, .deleted(ids: ["a", "z"], skippedLocked: 1))
        XCTAssertEqual(ids(open), ["b"], "앨범에서 바로 뺀다")
        XCTAssertEqual(ids(secret), ["c"], "잠긴 앨범은 그대로")
        XCTAssertEqual(forgottenFaces, ["a", "z"], "얼굴 데이터도 지운다")
        XCTAssertNil(viewing.assetIdentifier, "마지막에 본 사진을 지웠으면 미니 바 기록을 비운다")
        XCTAssertEqual(outcome.message, "잠긴 앨범 사진 1장은 빼고 2장을 지웠어요. 사진 앱의 ‘최근 삭제된 항목’에서 30일 안에 되돌릴 수 있어요.")
    }

    func testViewingSessionStaysWhenOtherPhotoIsDeleted() async {
        let album = store.createAlbum(title: "여행")
        store.add(ids: ["a", "b"], to: album)
        let (photoDeleter, viewing) = deleter(FakeDeleter(.succeed))
        viewing.record(album: album, assetIdentifier: "b")

        _ = await photoDeleter.delete(["a"], store: store)

        XCTAssertEqual(viewing.assetIdentifier, "b")
    }

    func testOnlyLockedPhotosAreNotRequested() async {
        let secret = store.createAlbum(title: "비밀")
        store.add(ids: ["a", "b"], to: secret)
        store.setLocked(secret, true)
        let fake = FakeDeleter(.succeed)

        let outcome = await deleter(fake).0.delete(["a", "b"], store: store)

        XCTAssertTrue(fake.requests.isEmpty, "모두 잠긴 앨범 사진이면 지우기를 요청하지 않는다")
        XCTAssertEqual(outcome, .onlyLocked(count: 2))
        XCTAssertEqual(ids(secret), ["a", "b"])
        XCTAssertNotNil(outcome.message)
    }

    func testCancelChangesNothingAndSaysNothing() async {
        let album = store.createAlbum(title: "여행")
        store.add(ids: ["a", "b"], to: album)
        var facesCalled = false
        let (photoDeleter, _) = deleter(FakeDeleter(.cancel)) { _ in facesCalled = true }

        let outcome = await photoDeleter.delete(["a"], store: store)

        XCTAssertEqual(outcome, .cancelled)
        XCTAssertNil(outcome.message, "취소하면 아무 안내도 하지 않는다")
        XCTAssertEqual(ids(album), ["a", "b"])
        XCTAssertFalse(facesCalled)
    }

    func testFailureKeepsRecordsAndExplains() async {
        let album = store.createAlbum(title: "여행")
        store.add(ids: ["a"], to: album)

        let outcome = await deleter(FakeDeleter(.fail)).0.delete(["a"], store: store)

        XCTAssertEqual(outcome, .failed)
        XCTAssertEqual(ids(album), ["a"], "실패하면 앨범 기록을 지우지 않는다")
        XCTAssertNotNil(outcome.message)
    }

    func testDeletedMessageWithoutLockedPhotos() {
        XCTAssertEqual(
            PhotoDeletionOutcome.deleted(ids: ["a", "b", "c"], skippedLocked: 0).message,
            "3장을 지웠어요. 사진 앱의 ‘최근 삭제된 항목’에서 30일 안에 되돌릴 수 있어요."
        )
    }

    // MARK: 선택 정리

    func testSelectionDropsOnlyDeletedPhotos() {
        let selected: Set<String> = ["a", "b", "c"]
        XCTAssertEqual(OrganizeView.selection(selected, after: .deleted(ids: ["a"], skippedLocked: 1)), ["b", "c"],
                       "잠겨서 뺀 사진은 선택에 남아 무엇이 빠졌는지 보인다")
        XCTAssertEqual(OrganizeView.selection(selected, after: .cancelled), selected, "취소하면 선택을 그대로 둔다")
        XCTAssertEqual(OrganizeView.selection(selected, after: .onlyLocked(count: 3)), selected)
        XCTAssertEqual(OrganizeView.selection(selected, after: .failed), selected)
    }
}
