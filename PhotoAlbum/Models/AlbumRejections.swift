import Foundation

/// 사용자가 앨범에서 뺀 사진(앨범 ID → 사진 ID). 자동 제안이 같은 앨범에 다시 넣자고 하지 않게 한다.
///
/// 사람이 아니라 앨범에 붙여 기억한다. 얼굴을 다시 묶거나 사람을 합치거나 얼굴 데이터를 지우고 다시 찾아도 남는다.
/// 사용자가 그 앨범에 직접 다시 넣으면 잊는다. 기록과 삭제는 `AlbumStore`가 앨범을 바꿀 때 함께 한다.
struct AlbumRejections: @unchecked Sendable {
    static let key = "autoClassify.rejectedAlbumPhotos"

    /// `UserDefaults`는 여러 스레드에서 써도 안전하다(그래서 `@unchecked Sendable`).
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private var stored: [String: [String]] {
        defaults.dictionary(forKey: Self.key) as? [String: [String]] ?? [:]
    }

    func assetIDs(for albumID: UUID) -> Set<String> {
        Set(stored[albumID.uuidString] ?? [])
    }

    func remember(_ assetIDs: some Sequence<String>, for albumID: UUID) {
        update(albumID) { $0.formUnion(assetIDs) }
    }

    func forget(_ assetIDs: some Sequence<String>, for albumID: UUID) {
        update(albumID) { $0.subtract(assetIDs) }
    }

    func forgetAlbum(_ albumID: UUID) {
        update(albumID) { $0.removeAll() }
    }

    private func update(_ albumID: UUID, _ change: (inout Set<String>) -> Void) {
        var all = stored
        let before = Set(all[albumID.uuidString] ?? [])
        var after = before
        change(&after)
        guard after != before else { return }
        all[albumID.uuidString] = after.isEmpty ? nil : after.sorted()
        defaults.set(all, forKey: Self.key)
    }
}
