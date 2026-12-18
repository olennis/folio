import Foundation
import Photos

/// 사진 보관함에서 실제로 지우는 부분. 테스트에서는 가짜로 바꿔 끼워 실제 사진을 건드리지 않는다.
protocol PhotoDeleting {
    /// iOS가 "삭제할까요?" 확인 창을 직접 띄운다. 사용자가 취소하면 `PhotoDeletionError.cancelled`를 던진다.
    func delete(_ ids: [String]) async throws
}

enum PhotoDeletionError: Error {
    case cancelled
}

struct PhotoKitDeleter: PhotoDeleting {
    func delete(_ ids: [String]) async throws {
        // 이미 다른 곳에서 지워진 사진뿐이면 요청할 것이 없다.
        guard PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil).count > 0 else { return }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil))
            }
        } catch {
            if Self.isUserCancel(error) { throw PhotoDeletionError.cancelled }
            throw error
        }
    }

    static func isUserCancel(_ error: Error) -> Bool {
        let error = error as NSError
        return error.domain == PHPhotosErrorDomain && error.code == PHPhotosError.Code.userCancelled.rawValue
    }
}

/// 고른 사진 가운데 지울 것과 뺄 것. 잠긴(비밀) 앨범에 든 사진은 정리 탭에서 지우지 않는다.
/// 정리 탭은 잠긴 앨범 이름을 보여 주지 않아, 비밀 앨범 사진인 줄 모르고 지울 수 있기 때문이다.
struct PhotoDeletionPlan: Equatable {
    let deletable: [String]
    let skippedLocked: [String]

    init(selected: [String], locked: Set<String>) {
        deletable = selected.filter { !locked.contains($0) }
        skippedLocked = selected.filter(locked.contains)
    }
}

enum PhotoDeletionOutcome: Equatable {
    /// 지웠다. `skippedLocked`는 잠긴 앨범 사진이라 뺀 수.
    case deleted(ids: [String], skippedLocked: Int)
    /// 고른 사진이 모두 잠긴 앨범 사진이라 지우기를 요청하지 않았다.
    case onlyLocked(count: Int)
    /// 시스템 확인 창에서 취소했다. 아무것도 알리지 않는다.
    case cancelled
    case failed

    /// 화면 아래에 잠깐 띄우는 안내. 취소면 nil.
    var message: String? {
        switch self {
        case let .deleted(ids, skipped):
            let done = skipped > 0
                ? "잠긴 앨범 사진 \(skipped)장은 빼고 \(ids.count)장을 지웠어요."
                : "\(ids.count)장을 지웠어요."
            return done + " 사진 앱의 ‘최근 삭제된 항목’에서 30일 안에 되돌릴 수 있어요."
        case let .onlyLocked(count):
            return "잠긴 앨범에 든 사진 \(count)장은 지우지 않았어요. 앨범 잠금을 풀면 지울 수 있어요."
        case .cancelled:
            return nil
        case .failed:
            return "사진을 지우지 못했어요. 잠시 후 다시 해 주세요."
        }
    }
}

/// 정리 탭의 사진 지우기. 잠긴 앨범 사진을 빼고 지운 뒤, 앨범·얼굴·마지막 본 사진 기록을 바로 맞춘다.
///
/// 사진 앱 등 앱 밖에서 지운 사진은 여기를 거치지 않으므로 앨범에 빈 칸으로 남는다(알려진 한계).
@MainActor
struct PhotoDeleter {
    var deleter: any PhotoDeleting = PhotoKitDeleter()
    /// 지운 사진의 얼굴 데이터를 지운다. nil이면 `PeopleIndexer.shared`.
    var forgetFaces: ((Set<String>) async -> Void)?
    /// nil이면 `ViewingSession.shared`.
    var viewing: ViewingSession?

    func delete(_ ids: [String], store: AlbumStore) async -> PhotoDeletionOutcome {
        let plan = PhotoDeletionPlan(selected: ids, locked: store.lockedAssetIDs(among: ids))
        guard !plan.deletable.isEmpty else {
            return plan.skippedLocked.isEmpty ? .cancelled : .onlyLocked(count: plan.skippedLocked.count)
        }
        do {
            try await deleter.delete(plan.deletable)
        } catch PhotoDeletionError.cancelled {
            return .cancelled
        } catch {
            Log.store.error("사진 삭제 실패: \(String(describing: error), privacy: .public)")
            return .failed
        }
        let gone = Set(plan.deletable)
        store.forgetAssets(gone)
        if let forgetFaces {
            await forgetFaces(gone)
        } else {
            await PeopleIndexer.shared.forget(assetIDs: gone)
        }
        let viewing = viewing ?? .shared
        if let current = viewing.assetIdentifier, gone.contains(current) { viewing.clear() }
        return .deleted(ids: plan.deletable, skippedLocked: plan.skippedLocked.count)
    }
}
