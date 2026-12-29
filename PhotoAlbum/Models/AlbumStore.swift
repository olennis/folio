import Foundation
import os
import SwiftData

/// 앨범에서 뺀 사진 한 장의 기록. 실행 취소에 쓴다.
struct RemovedPhoto: Equatable {
    let token = UUID()
    let albumID: UUID
    let assetIdentifier: String
    let takenAt: Date?
    let position: Int
    let wasCover: Bool
    var title: String? = nil
    var latitude: Double? = nil
    var longitude: Double? = nil
    var placeName: String? = nil
}

/// 앨범과 사진 연결을 바꾸는 모든 동작. 뷰는 모델을 직접 고치지 않고 여기를 거친다.
@MainActor
struct AlbumStore {
    let context: ModelContext
    /// 앨범에서 뺀 사진의 기록. 자동 제안이 다시 묻지 않게 한다.
    var rejections = AlbumRejections()

    static let untitled = "제목 없는 앨범"

    // MARK: 앨범

    @discardableResult
    func createAlbum(title: String, kind: AlbumKind? = nil) -> Album {
        let all = (try? context.fetch(FetchDescriptor<Album>())) ?? []
        let front = (all.map(\.sortIndex).min() ?? 1) - 1
        let album = Album(title: Self.clean(title), sortIndex: front)
        // 종류를 정하지 않았으면 이름으로 짐작한다("2015년" → 연도).
        album.kind = kind ?? AlbumKind.inferred(from: title)
        context.insert(album)
        save()
        return album
    }

    func rename(_ album: Album, to title: String) {
        album.title = Self.clean(title)
        save()
    }

    func setKind(_ album: Album, to kind: AlbumKind) {
        album.kind = kind
        save()
    }

    /// 사진 순서를 바꾼다. 손으로 정한 순서 값은 그대로 두므로 언제든 되돌아갈 수 있다.
    func setSort(_ album: Album, to sort: AlbumSort) {
        guard album.sort != sort else { return }
        album.sort = sort
        album.refreshStats()
        save()
    }

    /// 앨범을 잠그거나 푼다. 잠글 수 있는지(Pro, 기기 암호)는 화면에서 먼저 확인한다.
    func setLocked(_ album: Album, _ locked: Bool) {
        album.isLocked = locked
        save()
    }

    /// 앨범을 열었다고 기록한다.
    func markOpened(_ album: Album, at date: Date = .now) {
        album.lastOpenedAt = date
        album.openCount += 1
        save()
    }

    /// 사진에 이름을 붙인다. 비우면 이름을 지운다.
    func setTitle(_ photo: Photo, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        photo.title = trimmed.isEmpty ? nil : trimmed
        save()
    }

    /// 앨범을 지울지 물을 때의 설명. 무료 사용자가 인물 앨범을 지우면 다른 사람으로 다시 만들 수 있다고 알린다.
    static func deleteMessage(for album: Album?, isPro: Bool) -> String {
        let base = "사진 원본과 다른 앨범에 들어 있는 사진은 지워지지 않아요."
        guard let album, album.kind == .person, !isPro else { return base }
        return base + " 인물 앨범을 지우면 무료로 다른 사람의 앨범을 다시 만들 수 있어요."
    }

    /// 앨범을 지운다. 사진 원본과 다른 앨범의 연결은 그대로 남는다.
    func delete(_ album: Album) {
        let photos = album.links.compactMap(\.photo)
        for link in album.links { unlink(link) }
        rejections.forgetAlbum(album.id)
        context.delete(album)
        purgeOrphans(photos)
        save()
    }

    // MARK: 앨범 안의 사진

    /// 사진을 앨범에 넣는다. 순서 값은 맨 뒤로 받고, 날짜순 앨범에서는 촬영 날짜 자리에 보인다. 이미 들어 있는 사진은 건너뛴다.
    /// `skippingRejected`면 사용자가 이 앨범에서 뺀 사진도 건너뛴다. 사람의 사진을 한꺼번에 넣을 때 쓴다.
    /// 아니면 사용자가 직접 넣은 것이므로 뺐던 기록을 지운다.
    @discardableResult
    func add(_ assets: [(id: String, takenAt: Date?)], to album: Album, skippingRejected: Bool = false) -> [AlbumPhoto] {
        var assets = assets
        if skippingRejected {
            let rejected = rejections.assetIDs(for: album.id)
            assets.removeAll { rejected.contains($0.id) }
        } else {
            rejections.forget(assets.map(\.id), for: album.id)
        }
        var present = Set(album.links.compactMap { $0.photo?.assetIdentifier })
        var position = (album.links.map(\.position).max() ?? -1) + 1
        var added: [AlbumPhoto] = []
        // 이미 다른 앨범에 있는 사진은 한 번에 찾아 둔다(사진마다 따로 찾으면 수천 장에서 느리다).
        var existing = photos(for: assets.map(\.id).filter { !present.contains($0) })
        for asset in assets where !present.contains(asset.id) {
            let photo = existing[asset.id] ?? {
                let new = Photo(assetIdentifier: asset.id, takenAt: asset.takenAt)
                context.insert(new)
                existing[asset.id] = new
                return new
            }()
            let link = AlbumPhoto(position: position)
            context.insert(link)
            link.album = album
            link.photo = photo
            present.insert(asset.id)
            position += 1
            added.append(link)
        }
        album.refreshStats()
        save()
        return added
    }

    @discardableResult
    func add(ids: [String], to album: Album) -> [AlbumPhoto] {
        add(ids.map { (id: $0, takenAt: nil) }, to: album)
    }

    /// 사진을 이 앨범에서만 뺀다. 어느 앨범에도 남지 않게 되면 사진 참조도 지운다.
    /// 돌려받은 값을 `restore`에 넘기면 같은 자리로 되돌릴 수 있다.
    /// 뺀 사진은 기억해 이 앨범에 다시 제안하지 않는다. 사용자가 뺀 것이 아니면(합치기 되돌리기) `remembering`을 끈다.
    @discardableResult
    func remove(_ link: AlbumPhoto, remembering: Bool = true) -> RemovedPhoto? {
        let album = link.album
        let photo = link.photo
        var removed: RemovedPhoto?
        if let album, let photo {
            let wasCover = album.coverAssetIdentifier == photo.assetIdentifier
            removed = RemovedPhoto(
                albumID: album.id,
                assetIdentifier: photo.assetIdentifier,
                takenAt: photo.takenAt,
                position: album.manualLinks.firstIndex { $0.id == link.id } ?? link.position,
                wasCover: wasCover,
                title: photo.title,
                latitude: photo.latitude,
                longitude: photo.longitude,
                placeName: photo.placeName
            )
            if wasCover { album.coverAssetIdentifier = nil }
            if remembering { rejections.remember([photo.assetIdentifier], for: album.id) }
        }
        unlink(link)
        if let album {
            reindex(album)
            album.refreshStats()
        }
        if let photo { purgeOrphans([photo]) }
        save()
        return removed
    }

    /// `remove`로 뺀 사진을 원래 자리에 다시 넣는다. 이미 들어 있으면 아무것도 하지 않는다.
    @discardableResult
    func restore(_ removed: RemovedPhoto, to album: Album) -> AlbumPhoto? {
        guard album.id == removed.albumID,
              let link = add([(id: removed.assetIdentifier, takenAt: removed.takenAt)], to: album).first
        else { return nil }
        var ordered = album.manualLinks.filter { $0.id != link.id }
        ordered.insert(link, at: min(max(removed.position, 0), ordered.count))
        for (index, item) in ordered.enumerated() { item.position = index }
        if removed.wasCover { album.coverAssetIdentifier = removed.assetIdentifier }
        album.refreshStats()
        // 사진 참조가 지워졌다가 새로 만들어졌으면 붙여 둔 이름과 위치를 돌려놓는다.
        if let photo = link.photo {
            photo.title = photo.title ?? removed.title
            photo.latitude = photo.latitude ?? removed.latitude
            photo.longitude = photo.longitude ?? removed.longitude
            photo.placeName = photo.placeName ?? removed.placeName
        }
        save()
        return link
    }

    /// 여러 사진을 이 앨범에서만 뺀다. 돌려받은 값을 `restore(_:to:)`에 넘기면 모두 같은 자리로 돌아간다.
    func remove(assetIDs: Set<String>, from album: Album) -> [RemovedPhoto] {
        links(to: assetIDs, in: album).compactMap { remove($0) }
    }

    /// 한꺼번에 뺀 사진을 되돌린다. 자리는 뺄 때마다 당겨졌으므로 뺀 순서의 거꾸로 넣는다.
    func restore(_ removed: [RemovedPhoto], to album: Album) {
        for item in removed.reversed() { restore(item, to: album) }
    }

    /// 주어진 사진 가운데 이 앨범에 든 것.
    func links(to assetIDs: Set<String>, in album: Album) -> [AlbumPhoto] {
        album.orderedLinks.filter { assetIDs.contains($0.photo?.assetIdentifier ?? "") }
    }

    func album(_ id: UUID) -> Album? {
        try? context.fetch(FetchDescriptor<Album>(predicate: #Predicate { $0.id == id })).first
    }

    /// 사람의 인물 앨범. 이어 둔 앨범이 먼저, 없으면 이름이 같은 인물 앨범(`AutoClassifier.album(of:in:)`과 같은 규칙).
    func personAlbum(id: UUID?, name: String?) -> Album? {
        if let id, let linked = album(id) { return linked }
        guard let name else { return nil }
        return ((try? context.fetch(FetchDescriptor<Album>())) ?? []).first { $0.kind == .person && $0.title == name }
    }

    /// 사진이 속한 앨범을 주어진 목록과 같게 맞춘다. 뺀 앨범에는 다시 제안하지 않는다.
    func setAlbums(_ albums: [Album], for photo: Photo) {
        let wanted = Set(albums.map(\.id))
        for link in photo.links {
            guard let album = link.album else { continue }
            if !wanted.contains(album.id) {
                if album.coverAssetIdentifier == photo.assetIdentifier { album.coverAssetIdentifier = nil }
                rejections.remember([photo.assetIdentifier], for: album.id)
                unlink(link)
                reindex(album)
                album.refreshStats()
            }
        }
        let current = Set(photo.links.compactMap { $0.album?.id })
        for album in albums where !current.contains(album.id) {
            rejections.forget([photo.assetIdentifier], for: album.id)
            let link = AlbumPhoto(position: (album.links.map(\.position).max() ?? -1) + 1)
            context.insert(link)
            link.album = album
            link.photo = photo
            album.refreshStats()
        }
        purgeOrphans([photo])
        save()
    }

    /// 앨범 안에서 사진의 수동 순서를 `delta`칸 옮긴다. 날짜순 앨범은 화면에서 먼저 수동 순서로 바꾸고 부른다.
    func move(_ link: AlbumPhoto, by delta: Int) {
        guard let album = link.album else { return }
        var ordered = album.manualLinks
        guard let from = ordered.firstIndex(where: { $0.id == link.id }) else { return }
        let to = min(max(from + delta, 0), ordered.count - 1)
        guard to != from else { return }
        ordered.insert(ordered.remove(at: from), at: to)
        for (index, item) in ordered.enumerated() { item.position = index }
        album.refreshStats()
        save()
    }

    func setCover(_ album: Album, to photo: Photo?) {
        album.coverAssetIdentifier = photo?.assetIdentifier
        save()
    }

    /// 사진 보관함에서 지운 사진을 모든 앨범에서 뺀다. 순서를 다시 매기고 사진 수·기간 같은 저장값을 다시 구하며,
    /// 표지였으면 표지를 비운다(첫 사진으로 돌아감). 어느 앨범에도 남지 않은 사진 기록은 지운다. 바뀐 앨범 수를 돌려준다.
    @discardableResult
    func forgetAssets(_ ids: Set<String>) -> Int {
        let photos = Array(photos(for: Array(ids)).values)
        guard !photos.isEmpty else { return 0 }
        var touched: [UUID: Album] = [:]
        for photo in photos {
            for link in Array(photo.links) {
                if let album = link.album {
                    if album.coverAssetIdentifier == photo.assetIdentifier { album.coverAssetIdentifier = nil }
                    touched[album.id] = album
                }
                unlink(link)
            }
        }
        for album in touched.values {
            reindex(album)
            album.refreshStats()
        }
        purgeOrphans(photos)
        save()
        return touched.count
    }

    /// 주어진 사진 가운데 잠긴(비밀) 앨범에 든 것. 다른 앨범에도 들어 있어도 포함한다.
    func lockedAssetIDs(among ids: [String]) -> Set<String> {
        let found = photos(for: ids).values
        return Set(found.filter { photo in photo.links.contains { $0.album?.isLocked == true } }.map(\.assetIdentifier))
    }

    func albums(containing photo: Photo) -> [Album] {
        photo.links.compactMap(\.album).sorted { $0.sortIndex < $1.sortIndex }
    }

    // MARK: 내부

    /// 저장해 둔 사진 수와 첫 사진이 없거나 예전 방식으로 구한 앨범을 센다. 이전 버전에서 만든 앨범을 위해 실행할 때 한 번 부른다.
    func refreshMissingStats() {
        let version = Album.currentStatsVersion
        let stale = FetchDescriptor<Album>(predicate: #Predicate { $0.cachedCount < 0 || $0.statsVersion < version })
        let albums = (try? context.fetch(stale)) ?? []
        guard !albums.isEmpty else { return }
        for album in albums { album.refreshStats() }
        save()
    }

    private func photos(for identifiers: [String]) -> [String: Photo] {
        guard !identifiers.isEmpty else { return [:] }
        let descriptor = FetchDescriptor<Photo>(predicate: #Predicate { identifiers.contains($0.assetIdentifier) })
        let found = (try? context.fetch(descriptor)) ?? []
        return Dictionary(found.map { ($0.assetIdentifier, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private func unlink(_ link: AlbumPhoto) {
        link.album = nil
        link.photo = nil
        context.delete(link)
    }

    private func reindex(_ album: Album) {
        for (index, link) in album.manualLinks.enumerated() { link.position = index }
    }

    private func purgeOrphans(_ photos: [Photo]) {
        for photo in photos where !photo.isDeleted && photo.links.isEmpty {
            context.delete(photo)
        }
    }

    private func save() {
        do {
            try context.save()
        } catch {
            // 저장 공간이 모자랄 때 등. Release에서도 기록을 남겨 원인을 찾을 수 있게 한다.
            Log.store.error("앨범 저장 실패: \(String(describing: error), privacy: .public)")
            assertionFailure("저장 실패: \(error)")
        }
    }

    private static func clean(_ title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? untitled : trimmed
    }
}
