import XCTest
@testable import PhotoAlbum

/// 사진 앱 앨범을 보관함에 늘어놓는 규칙과 앨범 안 순서.
final class PhotosAlbumTests: XCTestCase {
    private func album(_ id: String, _ count: Int, kind: PhotosAlbum.Kind = .user, latest: TimeInterval? = nil) -> PhotosAlbum {
        PhotosAlbum(id: id, title: id, kind: kind, count: count, latest: latest.map(Date.init(timeIntervalSince1970:)))
    }

    private func item(_ id: String, _ time: TimeInterval?, video: TimeInterval? = nil) -> PhotosAlbumItem {
        PhotosAlbumItem(id: id, takenAt: time.map(Date.init(timeIntervalSince1970:)), videoDuration: video)
    }

    func testFullAccessKeepsEmptyAlbumsButDropsEmptySmartAlbums() {
        let folder = PhotosNode.folder(PhotosFolder(id: "f", title: "f", items: []))
        let catalog = PhotosAlbumCatalog(
            mine: [.album(album("a", 0)), folder],
            smart: [album("s0", 0, kind: .smart), album("s1", 3, kind: .smart)]
        )
        XCTAssertEqual(catalog.mine.map(\.id), ["a", "f"], "사용자가 만든 앨범은 비어 있어도 보인다")
        XCTAssertEqual(catalog.smart.map(\.id), ["s1"])
        XCTAssertEqual(catalog.hiddenCount, 0)
    }

    func testLimitedAccessHidesUnseenAlbumsAndCountsThem() {
        let inner = PhotosFolder(id: "inner", title: "inner", items: [.album(album("c", 0))])
        let outer = PhotosFolder(id: "outer", title: "outer", items: [.album(album("b", 2)), .folder(inner)])
        let catalog = PhotosAlbumCatalog(
            mine: [.album(album("a", 0)), .folder(outer)],
            shared: [album("s", 0, kind: .shared)], isLimited: true
        )
        XCTAssertEqual(catalog.mine.map(\.id), ["outer"])
        XCTAssertEqual(catalog.folder("outer")?.items.map(\.id), ["b"], "보일 것이 없는 안쪽 폴더도 숨긴다")
        XCTAssertTrue(catalog.shared.isEmpty)
        XCTAssertEqual(catalog.hiddenCount, 3)
    }

    func testFindsNestedFolderAndAllAlbums() {
        let inner = PhotosFolder(id: "inner", title: "inner", items: [.album(album("c", 1))])
        let outer = PhotosFolder(id: "outer", title: "outer", items: [.folder(inner), .album(album("b", 1))])
        let catalog = PhotosAlbumCatalog(mine: [.folder(outer)], shared: [album("s", 1, kind: .shared)])
        XCTAssertEqual(catalog.folder("inner"), inner)
        XCTAssertNil(catalog.folder("없음"))
        XCTAssertEqual(catalog.all.map(\.id), ["c", "b", "s"])
    }

    func testAlbumOrders() {
        let folder = PhotosFolder(id: "다", title: "다", items: [.album(album("x", 1, latest: 300))])
        let nodes: [PhotosNode] = [.album(album("나", 1, latest: 200)), .folder(folder), .album(album("가", 0))]
        XCTAssertEqual(PhotosAlbumOrder.photosApp.sorted(nodes).map(\.id), ["나", "다", "가"])
        XCTAssertEqual(PhotosAlbumOrder.recent.sorted(nodes).map(\.id), ["다", "나", "가"], "폴더는 안의 최근 사진으로, 빈 앨범은 맨 뒤")
        XCTAssertEqual(PhotosAlbumOrder.title.sorted(nodes).map(\.id), ["가", "나", "다"])
    }

    func testItemOrdersKeepUndatedLastAndTiesStable() {
        let items = [item("없음", nil), item("b", 20), item("a", 10), item("b2", 20)]
        XCTAssertEqual(PhotosItemOrder.photosApp.sorted(items).map(\.id), ["없음", "b", "a", "b2"])
        XCTAssertEqual(PhotosItemOrder.oldest.sorted(items).map(\.id), ["a", "b", "b2", "없음"])
        XCTAssertEqual(PhotosItemOrder.newest.sorted(items).map(\.id), ["b", "b2", "a", "없음"])
    }

    func testSummary() {
        let year = TimeInterval(366 * 24 * 3600)
        XCTAssertEqual(PhotosAlbumSummary.count([]), "사진 0장")
        XCTAssertEqual(PhotosAlbumSummary.count([item("v", 0, video: 3)]), "동영상 1개")
        XCTAssertEqual(PhotosAlbumSummary.count([item("p", 0), item("v", 0, video: 3)]), "사진 1장 · 동영상 1개")
        XCTAssertNil(PhotosAlbumSummary.years([item("p", nil)]))
        XCTAssertEqual(PhotosAlbumSummary.years([item("p", year / 2)]), "1970년")
        XCTAssertEqual(PhotosAlbumSummary.years([item("p", year * 2), item("q", year / 2)]), "1970년 – 1972년")
        XCTAssertEqual(PhotosAlbumSummary.duration(65), "1:05")
        XCTAssertEqual(PhotosAlbumSummary.duration(3_725), "1:02:05")
    }

    func testSlideshowSkipsVideosAndWraps() {
        let items = [item("a", 1), item("v", 2, video: 3), item("b", 3)]
        XCTAssertEqual(PhotosAlbumViewer.nextPhoto(after: 0, in: items), 2)
        XCTAssertEqual(PhotosAlbumViewer.nextPhoto(after: 2, in: items), 0)
        XCTAssertNil(PhotosAlbumViewer.nextPhoto(after: 0, in: [items[0], items[1]]))
        XCTAssertNil(PhotosAlbumViewer.nextPhoto(after: 0, in: []))
    }

    @MainActor
    func testViewingSessionRemembersOnlyTheLastKindOfAlbum() throws {
        let name = "PhotosAlbumTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        let session = ViewingSession(defaults: defaults)
        session.record(album: Album(title: "Pholio"), assetIdentifier: "1")
        session.record(photosAlbum: album("여행", 3), assetIdentifier: "2")
        XCTAssertNil(session.albumID)
        let reopened = ViewingSession(defaults: defaults)
        XCTAssertNil(reopened.albumID)
        XCTAssertEqual(reopened.photosAlbum?.title, "여행")
        XCTAssertEqual(reopened.assetIdentifier, "2")
        reopened.record(album: Album(title: "Pholio"), assetIdentifier: "3")
        XCTAssertNil(ViewingSession(defaults: defaults).photosAlbum)
    }
}
