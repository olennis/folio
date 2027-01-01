import Photos
import SwiftUI

/// 사진 앱의 앨범 목록을 읽어 두고, 사진 앱에서 바뀌면 다시 읽는다. 사진 앱의 앨범은 절대 고치지 않는다.
@MainActor
final class PhotosAlbumLibrary: NSObject, ObservableObject {
    static let shared = PhotosAlbumLibrary()

    /// 아직 읽지 못했으면 nil.
    @Published private(set) var catalog: PhotosAlbumCatalog?
    /// 사진 보관함이 바뀔 때마다 는다. 열려 있는 앨범 화면이 안의 사진을 다시 읽는 신호.
    @Published private(set) var revision = 0

    private var registered = false
    private var loading: Task<Void, Never>?

    /// 화면이 나타날 때와 권한이 바뀔 때 부른다. 권한을 정하기 전에는 PhotoKit을 건드리지 않는다.
    func refresh(after delay: Duration = .zero) {
        guard PhotoLibrary.canRead else {
            loading?.cancel()
            catalog = nil
            return
        }
        if !registered {
            registered = true
            PHPhotoLibrary.shared().register(self)
        }
        loading?.cancel()
        loading = Task {
            if delay != .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled else { return }
            let loaded = await Task.detached(priority: .userInitiated) { PhotosAlbumReader.catalog() }.value
            guard !Task.isCancelled else { return }
            // 앨범 하나만 바뀌어도 전부 바뀌었다는 알림이 온다. 실제로 달라졌을 때만 화면을 다시 그린다.
            if loaded != catalog { catalog = loaded }
        }
    }
}

extension PhotosAlbumLibrary: PHPhotoLibraryChangeObserver {
    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        Task { @MainActor in
            self.revision += 1
            self.refresh(after: .milliseconds(500))
        }
    }
}

/// PhotoKit에서 앨범을 읽는 부분. 앨범이 많으면 수백 ms가 걸려 메인 스레드 밖에서 부른다.
enum PhotosAlbumReader {
    static func catalog() -> PhotosAlbumCatalog {
        var tree = nodes(PHCollectionList.fetchTopLevelUserCollections(with: nil))
        let known = Set(tree.flatMap(\.albums).map(\.id))
        var shared: [PhotosAlbum] = []
        // "일부만 허용"이면 맨 위 목록이 빈 채로 온다. 종류별 조회에는 나오므로 빠진 앨범을 여기서 채운다.
        PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil).enumerateObjects { collection, _, _ in
            if collection.assetCollectionSubtype == .albumCloudShared {
                shared.append(album(collection, kind: .shared))
            } else if !known.contains(collection.localIdentifier) {
                tree.append(.album(album(collection, kind: .user)))
            }
        }
        var smart: [PhotosAlbum] = []
        PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .any, options: nil).enumerateObjects { collection, _, _ in
            // "최근 항목"은 보관함 전체라 앨범으로 보여 줄 것이 아니다.
            guard collection.assetCollectionSubtype != .smartAlbumUserLibrary else { return }
            smart.append(album(collection, kind: .smart))
        }
        return PhotosAlbumCatalog(
            mine: tree, shared: shared, smart: smart,
            isLimited: PHPhotoLibrary.authorizationStatus(for: .readWrite) == .limited
        )
    }

    /// 앨범에 든 사진과 동영상을 사진 앱 순서대로. 앨범이 지워졌으면 nil.
    static func items(of albumID: String) -> [PhotosAlbumItem]? {
        guard PhotoLibrary.canRead, let collection = PHAssetCollection
            .fetchAssetCollections(withLocalIdentifiers: [albumID], options: nil).firstObject else { return nil }
        var items: [PhotosAlbumItem] = []
        PHAsset.fetchAssets(in: collection, options: nil).enumerateObjects { asset, _, _ in
            items.append(PhotosAlbumItem(
                id: asset.localIdentifier, takenAt: asset.creationDate,
                videoDuration: asset.mediaType == .video ? asset.duration : nil
            ))
        }
        return items
    }

    private static func nodes(_ collections: PHFetchResult<PHCollection>) -> [PhotosNode] {
        var nodes: [PhotosNode] = []
        collections.enumerateObjects { collection, _, _ in
            if let list = collection as? PHCollectionList {
                let children = self.nodes(PHCollection.fetchCollections(in: list, options: nil))
                nodes.append(.folder(PhotosFolder(id: list.localIdentifier, title: title(list), items: children)))
            } else if let one = collection as? PHAssetCollection, one.assetCollectionSubtype != .albumCloudShared {
                nodes.append(.album(album(one, kind: .user)))
            }
        }
        return nodes
    }

    private static func album(_ collection: PHAssetCollection, kind: PhotosAlbum.Kind) -> PhotosAlbum {
        // 사용자 앨범에는 대표 사진(key asset)이 오지 않고 추정 개수는 틀릴 수 있어, 직접 세고 최근 것을 표지로 쓴다.
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.fetchLimit = 1
        let latest = PHAsset.fetchAssets(in: collection, options: options).firstObject
        // 동영상 첫 장면보다 사진이 표지로 낫다. 동영상뿐인 앨범이면 동영상을 쓴다.
        var cover = latest
        if latest?.mediaType == .video {
            options.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
            cover = PHAsset.fetchAssets(in: collection, options: options).firstObject ?? latest
        }
        return PhotosAlbum(
            id: collection.localIdentifier, title: title(collection), kind: kind,
            count: PHAsset.fetchAssets(in: collection, options: nil).count,
            coverID: cover?.localIdentifier, latest: latest?.creationDate,
            isFavorites: collection.assetCollectionSubtype == .smartAlbumFavorites
        )
    }

    private static func title(_ collection: PHCollection) -> String {
        guard let title = collection.localizedTitle, !title.isEmpty else { return "이름 없는 앨범" }
        return title
    }
}

#if DEBUG && targetEnvironment(simulator)
/// `-seedPhotosAlbums`: 시뮬레이터 사진 앱에 예시 앨범과 폴더를 만든다. 사진 앱에 쓰는 코드라 시뮬레이터 밖에서는 빠진다.
enum PhotosAlbumSeed {
    static func runIfRequested() async {
        guard CommandLine.arguments.contains("-seedPhotosAlbums"), PhotoLibrary.canRead,
              PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil).count == 0
        else { return }
        var assets: [PHAsset] = []
        PHAsset.fetchAssets(with: nil).enumerateObjects { asset, _, _ in assets.append(asset) }
        guard !assets.isEmpty else { return }
        let all = assets
        try? await PHPhotoLibrary.shared().performChanges {
            func make(_ title: String, from start: Int, count: Int) -> PHObjectPlaceholder {
                let request = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
                let picked = (0..<min(count, all.count)).map { all[(start + $0) % all.count] }
                request.addAssets(picked as NSArray)
                return request.placeholderForCreatedAssetCollection
            }
            _ = make("산책길", from: 0, count: 40)
            _ = make("바다 여행", from: 2, count: 24)
            _ = make("우리 집", from: 4, count: 12)
            let folder = PHCollectionListChangeRequest.creationRequestForCollectionList(withTitle: "2025 여행")
            folder.addChildCollections([make("부산", from: 1, count: 3), make("강릉", from: 3, count: 4)] as NSArray)
        }
    }
}
#endif
