import SwiftData
import XCTest
@testable import PhotoAlbum

/// 이전 빌드가 만든 저장소를 지금 모델로 열 수 있는지. 덮어 설치했을 때 앨범이 사라지거나
/// "앨범 정보를 열지 못했어요" 화면이 뜨면 안 된다.
@MainActor
final class StoreUpgradeTests: XCTestCase {
    /// `Photo.cloudIdentifier`를 더하기 전 빌드(최소 iOS 18.0으로 올린 빌드)가 예시 앨범으로 만든 저장소. 앨범 4개, 사진 6장, 연결 18개.
    func testStoreFromBeforeCloudIdentifierOpensWithEverythingKept() throws {
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "pholio-v1-before-cloud-id", withExtension: "store"))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("default.store")
        try FileManager.default.copyItem(at: fixture, to: url)

        let container = try ModelContainer(
            for: Schema(versionedSchema: PholioSchemaV1.self),
            migrationPlan: PholioMigrationPlan.self,
            configurations: ModelConfiguration(url: url)
        )
        let context = ModelContext(container)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Album>()), 4)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<AlbumPhoto>()), 18)
        let photos = try context.fetch(FetchDescriptor<Photo>())
        XCTAssertEqual(photos.count, 6)
        XCTAssertTrue(photos.allSatisfy { $0.cloudIdentifier == nil }, "새 칸은 비어 있는 채로 열린다")

        photos[0].cloudIdentifier = "cloud-1"
        try context.save()
        let reopened = ModelContext(container)
        let saved = try reopened.fetch(FetchDescriptor<Photo>(predicate: #Predicate { $0.cloudIdentifier == "cloud-1" }))
        XCTAssertEqual(saved.count, 1)
    }
}
