import Foundation

/// 마지막으로 크게 본 사진. 미니 바가 이 자리로 돌아간다. 앱을 다시 켜도 남는다.
@MainActor
final class ViewingSession: ObservableObject {
    static let shared = ViewingSession()

    @Published private(set) var albumID: UUID?
    @Published private(set) var assetIdentifier: String?
    /// 사진 앱 앨범에서 보던 사진이면 그 앨범. `albumID`와 동시에 있지 않다.
    @Published private(set) var photosAlbum: PhotosAlbumReference?

    struct PhotosAlbumReference: Equatable {
        let id: String
        let title: String
    }

    private let defaults: UserDefaults
    private static let albumKey = "viewing.albumID"
    private static let assetKey = "viewing.assetIdentifier"
    private static let photosAlbumKey = "viewing.photosAlbumID"
    private static let photosTitleKey = "viewing.photosAlbumTitle"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        albumID = defaults.string(forKey: Self.albumKey).flatMap(UUID.init(uuidString:))
        assetIdentifier = defaults.string(forKey: Self.assetKey)
        photosAlbum = defaults.string(forKey: Self.photosAlbumKey).map {
            PhotosAlbumReference(id: $0, title: defaults.string(forKey: Self.photosTitleKey) ?? "")
        }
    }

    func record(album: Album, assetIdentifier: String) {
        guard albumID != album.id || self.assetIdentifier != assetIdentifier else { return }
        setPhotosAlbum(nil)
        albumID = album.id
        self.assetIdentifier = assetIdentifier
        defaults.set(album.id.uuidString, forKey: Self.albumKey)
        defaults.set(assetIdentifier, forKey: Self.assetKey)
    }

    func record(photosAlbum album: PhotosAlbum, assetIdentifier: String) {
        let reference = PhotosAlbumReference(id: album.id, title: album.title)
        guard photosAlbum != reference || self.assetIdentifier != assetIdentifier else { return }
        setPhotosAlbum(reference)
        albumID = nil
        defaults.removeObject(forKey: Self.albumKey)
        self.assetIdentifier = assetIdentifier
        defaults.set(assetIdentifier, forKey: Self.assetKey)
    }

    private func setPhotosAlbum(_ reference: PhotosAlbumReference?) {
        photosAlbum = reference
        defaults.set(reference?.id, forKey: Self.photosAlbumKey)
        defaults.set(reference?.title, forKey: Self.photosTitleKey)
    }

    func clear() {
        setPhotosAlbum(nil)
        albumID = nil
        assetIdentifier = nil
        defaults.removeObject(forKey: Self.albumKey)
        defaults.removeObject(forKey: Self.assetKey)
    }
}
