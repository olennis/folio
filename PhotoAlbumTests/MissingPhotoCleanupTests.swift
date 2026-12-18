import Photos
import SwiftData
import XCTest
@testable import PhotoAlbum

/// 앱 밖에서 지운 사진 정리. 언제 지우고 언제 남기는지를 고정한다.
final class MissingPhotoCleanupTests: XCTestCase {
    private func ids(_ count: Int, prefix: String = "p") -> Set<String> {
        Set((0..<count).map { "\(prefix)\($0)" })
    }

    private func decide(
        _ status: PHAuthorizationStatus = .authorized,
        referenced: Set<String>,
        existing: Set<String>,
        remapped: Set<String> = [],
        empty: Bool = false
    ) -> MissingPhotoCleanup.Decision {
        MissingPhotoCleanup.decide(
            status: status, referenced: referenced, existing: existing, remapped: remapped, libraryIsEmpty: empty
        )
    }

    // MARK: 권한 경계

    func testOnlyFullAccessEverForgets() {
        let referenced: Set = ["a", "b", "c", "d"]
        XCTAssertEqual(decide(.authorized, referenced: referenced, existing: ["a", "b", "c"]), .forget(["d"]))
        for status in [PHAuthorizationStatus.limited, .denied, .restricted, .notDetermined] {
            XCTAssertEqual(
                decide(status, referenced: referenced, existing: ["a"]), .skip(.notFullAccess),
                "전체 접근이 아니면(\(status.rawValue)) 보이지 않는 사진을 지운 것으로 보지 않는다"
            )
        }
    }

    func testLimitedAccessKeepsRecordsEvenWhenNothingIsVisible() {
        XCTAssertEqual(decide(.limited, referenced: ["a", "b"], existing: []), .skip(.notFullAccess),
                       "일부만 허용에서 고르지 않은 사진은 그대로 남아, 전체 허용으로 돌아오면 다시 보인다")
    }

    // MARK: 지운 것 판단

    func testPhotoThatStillExistsIsNeverForgotten() {
        // iCloud에서 아직 안 받은 사진도 PhotoKit 조회에는 나온다. 이미지 로드 실패는 판단에 쓰지 않는다.
        XCTAssertEqual(decide(referenced: ["a", "b"], existing: ["a", "b"]), .skip(.nothingMissing))
    }

    func testRemappedIdentifiersAreKept() {
        XCTAssertEqual(decide(referenced: ["a", "b", "c"], existing: ["a"], remapped: ["b"]), .forget(["c"]),
                       "iCloud 식별자로 다시 찾아진 사진은 ID만 바뀐 것이라 남긴다")
    }

    func testEmptyLibraryIsNotTrusted() {
        XCTAssertEqual(decide(referenced: ["a"], existing: [], empty: true), .skip(.libraryEmpty))
    }

    // MARK: 안전장치

    func testEverythingGoneAtOnceIsTreatedAsAnAccident() {
        XCTAssertEqual(decide(referenced: ids(5), existing: []), .skip(.tooMany),
                       "앨범 사진이 모두 사라졌다면 새 기기 복원 등으로 ID가 바뀐 것일 수 있다")
        XCTAssertEqual(decide(referenced: ids(4), existing: []), .forget(ids(4)),
                       "앨범 사진이 아주 적으면 모두 지운 경우도 정리한다")
    }

    func testBulkThresholdNeedsBothCountAndHalf() {
        let referenced = ids(100)
        let keep50 = Set(referenced.sorted().prefix(50))
        XCTAssertEqual(decide(referenced: referenced, existing: keep50), .skip(.tooMany), "50장이 한꺼번에, 절반")

        let referenced101 = ids(101)
        let keep51 = Set(referenced101.sorted().prefix(51))
        guard case .forget(let gone) = decide(referenced: referenced101, existing: keep51) else {
            return XCTFail("50장이어도 절반이 안 되면 정리한다")
        }
        XCTAssertEqual(gone.count, 50)

        let referenced60 = ids(60)
        let keep11 = Set(referenced60.sorted().prefix(11))
        guard case .forget(let many) = decide(referenced: referenced60, existing: keep11) else {
            return XCTFail("절반이 넘어도 49장이면 정리한다")
        }
        XCTAssertEqual(many.count, 49)
    }

    // MARK: 정리 결과

    @MainActor
    func testForgottenPhotoReturnsToUnsortedListWhenRestored() throws {
        let container = try ModelContainer(
            for: Album.self, Photo.self, AlbumPhoto.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let store = AlbumStore(context: container.mainContext)
        let album = store.createAlbum(title: "여행")
        store.add(ids: ["a", "b"], to: album)
        store.setCover(album, to: album.orderedLinks[1].photo)

        store.forgetAssets(["b"])

        XCTAssertEqual(album.photoCount, 1)
        XCTAssertEqual(album.coverIdentifier, "a", "지워진 표지 대신 첫 사진, 회색 표지가 남지 않는다")
        XCTAssertNil(OrganizeView.albumNames(in: container.mainContext)["b"],
                     "‘최근 삭제된 항목’에서 되살리면 미정리 사진으로 다시 보인다")

        store.forgetAssets(["a"])
        XCTAssertEqual(album.photoCount, 0, "0장이 돼도 앨범은 남는다")
        XCTAssertNil(album.coverIdentifier, "0장 앨범은 기본 빈 표지")
        XCTAssertFalse(album.isDeleted)
    }
}
