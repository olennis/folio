import Foundation
import Photos
import SwiftData

/// 사진 앱 등 앱 밖에서 지운 사진을 앨범에서 조용히 뺀다(회색 빈 칸 없애기).
///
/// 원칙: **전체 접근이고 지워진 것이 확실할 때만** 정리한다. 애매하면 남긴다.
/// - 일부만 허용·거부·미결정에서는 보이지 않는 사진이 지운 사진과 구별되지 않으므로 아무것도 지우지 않는다.
///   전체 허용으로 돌아오면 사진이 그대로 보인다.
/// - 사진은 있는데 이미지를 못 불러오는 경우(iCloud에서 아직 안 받음, 네트워크 없음)는 사진 자체가 조회되므로 지운 것이 아니다.
/// - 앨범에 든 사진 ID만 조회한다. 보관함 전체를 훑지 않는다.
/// - 새 기기 복원 등으로 ID가 바뀐 사진은 iCloud 식별자로 다시 찾아지면 지운 것으로 보지 않는다.
///   한꺼번에 많이 사라진 것으로 나오면(`Decision.tooMany`) 사고로 보고 정리하지 않는다.
enum MissingPhotoCleanup {
    enum SkipReason: Equatable {
        case notFullAccess, nothingMissing, libraryEmpty, tooMany
    }

    enum Decision: Equatable {
        case skip(SkipReason)
        case forget(Set<String>)
    }

    /// 한꺼번에 사라진 것이 이 수 이상이면서 앨범 사진의 절반 이상이면 정리하지 않는다.
    static let bulkMinimum = 50
    /// 앨범 사진이 이 수 이상인데 하나도 남김없이 사라졌으면 정리하지 않는다.
    static let allMissingMinimum = 5

    /// 지울 사진을 정한다. 순수 함수라 권한·안전장치를 단위 테스트로 고정한다.
    /// - Parameters:
    ///   - referenced: 앨범에 든 사진 ID
    ///   - existing: 그 가운데 사진 보관함에서 조회된 ID(숨긴 사진·연사·공유 사진 포함)
    ///   - remapped: 조회는 안 됐지만 iCloud 식별자로 다른 ID의 사진이 찾아진 ID(ID가 바뀐 것)
    ///   - libraryIsEmpty: 사진 보관함에 사진이 한 장도 없다고 나왔는지(아직 준비 안 됨·동기화 중일 수 있음)
    static func decide(
        status: PHAuthorizationStatus,
        referenced: Set<String>,
        existing: Set<String>,
        remapped: Set<String> = [],
        libraryIsEmpty: Bool
    ) -> Decision {
        guard status == .authorized else { return .skip(.notFullAccess) }
        let missing = referenced.subtracting(existing).subtracting(remapped)
        guard !missing.isEmpty else { return .skip(.nothingMissing) }
        guard !libraryIsEmpty else { return .skip(.libraryEmpty) }
        let allGone = missing.count == referenced.count && referenced.count >= allMissingMinimum
        let bulk = missing.count >= bulkMinimum && missing.count * 2 >= referenced.count
        guard !allGone, !bulk else { return .skip(.tooMany) }
        return .forget(missing)
    }

    private static var running = false
    private static var pending: Task<Void, Never>?

    /// 앱이 켜질 때·앞으로 돌아올 때·사진 보관함이 바뀔 때 부른다. 바뀜이 잇따르면 잠잠해진 뒤 한 번만 본다.
    @MainActor
    static func schedule(container: ModelContainer, after delay: Duration = .seconds(2)) {
        pending?.cancel()
        pending = Task { @MainActor in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            // 정리 탭처럼 보관함 목록을 직접 읽는 화면이 다시 읽게 한다(권한과 상관없이 보이는 목록만 바뀜).
            NotificationCenter.default.post(name: .photoLibrarySettled, object: nil)
            await run(container: container)
        }
    }

    @MainActor
    static func run(container: ModelContainer) async {
        guard !running, PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized else { return }
        running = true
        defer { running = false }
        // 저장소 읽기와 PhotoKit 조회는 백그라운드에서 한다(앨범 사진 수천 장이면 수십 ms).
        let decision = await Task.detached(priority: .utility) { () -> Decision in
            let context = ModelContext(container)
            let photos = (try? context.fetch(FetchDescriptor<Photo>())) ?? []
            var cloudIDs: [String: String] = [:]
            for photo in photos { if let cloud = photo.cloudIdentifier { cloudIDs[photo.assetIdentifier] = cloud } }
            let referenced = Set(photos.map(\.assetIdentifier))
            guard !referenced.isEmpty else { return .skip(.nothingMissing) }
            let existing = PhotoLibrary.existingIdentifiers(Array(referenced))
            let gone = referenced.subtracting(existing)
            return decide(
                status: PHPhotoLibrary.authorizationStatus(for: .readWrite),
                referenced: referenced,
                existing: existing,
                remapped: gone.isEmpty ? [] : PhotoLibrary.remappedIdentifiers(gone, cloudIDs: cloudIDs),
                libraryIsEmpty: gone.isEmpty ? false : PhotoLibrary.isEmpty
            )
        }.value
        switch decision {
        case .forget(let ids):
            // 조회와 적용 사이에 권한이 바뀌었으면 그만둔다.
            guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized else { return }
            AlbumStore(context: container.mainContext).forgetAssets(ids)
            await PeopleIndexer.shared.forget(assetIDs: ids)
            if let current = ViewingSession.shared.assetIdentifier, ids.contains(current) { ViewingSession.shared.clear() }
            Log.store.info("앱 밖에서 지운 사진 \(ids.count)장을 앨범에서 뺌")
        case .skip(.tooMany), .skip(.libraryEmpty):
            Log.store.notice("사라진 사진 정리를 건너뜀: \(String(describing: decision), privacy: .public)")
        case .skip:
            break
        }
    }
}

/// 사진 보관함 변경을 지켜보다가 정리를 맡긴다. `PeopleIndexer`의 감시는 인물 찾기를 켰을 때만 의미가 있어 따로 둔다.
final class MissingPhotoObserver: NSObject, PHPhotoLibraryChangeObserver {
    static let shared = MissingPhotoObserver()
    private var container: ModelContainer?
    private var registered = false

    @MainActor
    func start(container: ModelContainer) {
        self.container = container
        if !registered {
            registered = true
            PHPhotoLibrary.shared().register(self)
        }
        MissingPhotoCleanup.schedule(container: container, after: .zero)
    }

    /// 앱이 앞으로 돌아왔을 때. 아직 시작 전(첫 실행 안내·권한 전)이면 아무것도 하지 않는다.
    @MainActor
    func foreground() {
        guard let container else { return }
        MissingPhotoCleanup.schedule(container: container, after: .seconds(1))
    }

    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        Task { @MainActor in
            guard let container = self.container else { return }
            MissingPhotoCleanup.schedule(container: container)
        }
    }
}

extension Notification.Name {
    /// 사진 보관함이 바뀌고 잠잠해졌다.
    static let photoLibrarySettled = Notification.Name("photoLibrarySettled")
}

extension PhotoLibrary {
    /// 주어진 ID 가운데 사진 보관함에 있는 것. 숨긴 사진, 연사의 나머지 사진, 공유·동기화된 사진도 센다.
    /// "최근 삭제된 항목"에 있는 사진은 나오지 않는다.
    nonisolated static func existingIdentifiers(_ ids: [String]) -> Set<String> {
        let options = PHFetchOptions()
        options.includeHiddenAssets = true
        options.includeAllBurstAssets = true
        options.includeAssetSourceTypes = [.typeUserLibrary, .typeCloudShared, .typeiTunesSynced]
        var found = Set<String>()
        // 아주 많으면 나눠서 묻는다.
        stride(from: 0, to: ids.count, by: 500).forEach { start in
            let chunk = Array(ids[start..<min(start + 500, ids.count)])
            PHAsset.fetchAssets(withLocalIdentifiers: chunk, options: options).enumerateObjects { asset, _, _ in
                found.insert(asset.localIdentifier)
            }
        }
        return found
    }

    /// 조회되지 않은 ID 가운데 iCloud 식별자로 다른 ID의 사진이 찾아지는 것(새 기기 복원 등으로 ID만 바뀜).
    /// 찾지 못했다는 답이 분명할 때만 지운 것으로 본다. 다른 오류면 바뀐 것으로 보고 남긴다.
    nonisolated static func remappedIdentifiers(_ missing: Set<String>, cloudIDs: [String: String]) -> Set<String> {
        let pairs = missing.compactMap { id in cloudIDs[id].map { (id, PHCloudIdentifier(stringValue: $0)) } }
        guard !pairs.isEmpty else { return [] }
        let results = PHPhotoLibrary.shared().localIdentifierMappings(for: pairs.map(\.1))
        var remapped = Set<String>()
        for (id, cloud) in pairs {
            switch results[cloud] {
            case .success:
                remapped.insert(id)
            case .failure(let error):
                if (error as? PHPhotosError)?.code != .identifierNotFound { remapped.insert(id) }
            case nil:
                remapped.insert(id)
            }
        }
        return remapped
    }

    /// 사진 보관함이 비어 있다고 나오는지. 권한 직후·복원 직후에 잠깐 그럴 수 있다.
    nonisolated static var isEmpty: Bool {
        let options = PHFetchOptions()
        options.fetchLimit = 1
        options.includeHiddenAssets = true
        return PHAsset.fetchAssets(with: options).count == 0
    }
}
