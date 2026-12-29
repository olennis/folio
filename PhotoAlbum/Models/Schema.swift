import SwiftData

/// 저장소 구조의 버전. 출시한 뒤 모델을 바꿀 때는 이 파일에서 이어 간다.
///
/// 바꾸는 방법:
/// 1. 지금 모델(`Album`, `Photo`, `AlbumPhoto`)을 그대로 `PholioSchemaV1` 안에 복사해 얼려 둔다.
/// 2. 바뀐 모델로 `PholioSchemaV2`를 만들고 `versionIdentifier`를 올린다.
/// 3. `PholioMigrationPlan.schemas`에 V2를 더하고, `stages`에 V1 → V2 단계를 넣는다.
///    속성 추가처럼 단순한 변경은 `.lightweight`, 값을 옮겨야 하면 `.custom`.
/// 4. 이전 버전 저장소를 만들어 열어 보는 테스트를 꼭 추가한다.
///
/// 출시 전에 `Photo.cloudIdentifier`(옵셔널)를 V1에 바로 더했다. 그 전 빌드의 저장소가 그대로 열리는 것을
/// `StoreUpgradeTests`가 고정 자료(`pholio-v1-before-cloud-id.store`)로 확인한다. `Album.sortRaw`와 `Album.statsVersion`도
/// 출시 전이라 기본값을 두고 같은 방법으로 더했다. 출시 뒤에는 위 순서를 따른다.
enum PholioSchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)

    static var models: [any PersistentModel.Type] {
        [Album.self, Photo.self, AlbumPhoto.self]
    }
}

enum PholioMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [PholioSchemaV1.self]
    }

    static var stages: [MigrationStage] {
        []
    }
}
