import CoreLocation
import Photos
import SwiftData
import SwiftUI

/// 정리 탭의 "자동 분류". 보관함을 훑어 제안을 만들고, 장면 분석을 뒤에서 이어 간다.
@MainActor
final class AutoClassifyModel: ObservableObject {
    static let shared = AutoClassifyModel()

    @Published private(set) var suggestions: [AutoSuggestion] = []
    /// 장면 분석 진행: 본 수와 전체 수. 분석 중이 아니면 nil.
    @Published private(set) var sceneProgress: (done: Int, total: Int)?
    @Published private(set) var isRefreshing = false

    private var sceneTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private let defaults: UserDefaults
    private static let dismissedKey = "autoClassify.dismissed"
    /// 인물 앨범 채우기에서 넘긴 사진(사람 ID → 사진 ID). 사람 단위로 숨기면 새 사진까지 막히므로 사진 단위로 둔다.
    private static let dismissedPersonPhotosKey = "autoClassify.dismissedPersonPhotos"
    /// 지명을 한 번 붙인 여행은 다시 묻지 않는다.
    private var placeNames: [String: String] = [:]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private var dismissed: Set<String> {
        Set(defaults.stringArray(forKey: Self.dismissedKey) ?? [])
    }

    private var dismissedPersonPhotos: [UUID: Set<String>] {
        get {
            let raw = defaults.dictionary(forKey: Self.dismissedPersonPhotosKey) as? [String: [String]] ?? [:]
            return Dictionary(uniqueKeysWithValues: raw.compactMap { key, value in UUID(uuidString: key).map { ($0, Set(value)) } })
        }
        set {
            defaults.set(Dictionary(uniqueKeysWithValues: newValue.map { ($0.key.uuidString, Array($0.value)) }), forKey: Self.dismissedPersonPhotosKey)
        }
    }

    /// 채우기에서 넘긴 사진을 기억한다. 다음에는 그 뒤에 새로 찾은 사진만 묻는다.
    private func rememberSkipped(_ assetIDs: some Sequence<String>, for personID: UUID) {
        var all = dismissedPersonPhotos
        all[personID, default: []].formUnion(assetIDs)
        dismissedPersonPhotos = all
    }

    private var thresholds: AutoClassifier.Thresholds {
        var value = AutoClassifier.Thresholds()
        #if DEBUG
        // 캡처와 UI 테스트용: 시뮬레이터의 사진 몇 장으로도 제안이 나오게 한다(`-autoMinimum 1`).
        let minimum = defaults.integer(forKey: "autoMinimum")
        if minimum > 0 {
            value.tripMinimum = minimum
            value.sceneMinimum = minimum
            value.personMinimum = minimum
        }
        #endif
        return value
    }

    /// 제안을 다시 구한다. 보관함과 앨범을 백그라운드에서 읽는다.
    func refresh(container: ModelContainer) {
        refreshTask?.cancel()
        isRefreshing = true
        let dismissed = dismissed
        let dismissedPersonPhotos = dismissedPersonPhotos
        let thresholds = thresholds
        // 인물은 켜 둔 Pro 사용자만. 얼굴 저장소는 앨범 저장소와 따로 있다.
        let people = ProStore.shared.isPro && PeopleSettings.isEnabled ? PeopleIndexer.shared.container : nil
        refreshTask = Task {
            let (found, links) = await Self.compute(container: container, people: people, dismissed: dismissed,
                                                    dismissedPersonPhotos: dismissedPersonPhotos, thresholds: thresholds)
            guard !Task.isCancelled else { return }
            if !links.isEmpty { await save(links) }
            // 카드는 바로 보여 주고, 여행 지명은 네트워크로 받아 오는 대로 고친다.
            suggestions = withKnownNames(found)
            isRefreshing = false
            let named = await named(found)
            guard !Task.isCancelled else { return }
            suggestions = named
        }
    }

    /// 아직 장면을 안 본 사진을 뒤에서 분석한다. 끝나면 제안을 다시 구한다. Pro에서만 부른다.
    func startSceneAnalysis(container: ModelContainer) {
        guard sceneTask == nil else { return }
        sceneTask = Task {
            let ids = await Task.detached(priority: .utility) { Self.libraryPhotos().map(\.id) }.value
            let pending = await SceneIndex.shared.pending(among: ids)
            guard !pending.isEmpty else {
                sceneTask = nil
                return
            }
            sceneProgress = (0, pending.count)
            var lastRefresh = 0
            await SceneIndex.shared.analyze(pending) { done in
                await MainActor.run {
                    let model = AutoClassifyModel.shared
                    model.sceneProgress = (done, pending.count)
                    // 많이 볼 때는 중간중간 제안을 새로 고친다.
                    if done - lastRefresh >= 500 {
                        lastRefresh = done
                        model.refresh(container: container)
                    }
                }
            }
            sceneProgress = nil
            sceneTask = nil
            refresh(container: container)
        }
    }

    func dismiss(_ suggestion: AutoSuggestion) {
        suggestions.removeAll { $0.id == suggestion.id }
        if case .person(let id) = suggestion.source, suggestion.targetAlbumID != nil {
            rememberSkipped(suggestion.assetIDs, for: id)
            return
        }
        var set = dismissed
        set.insert(suggestion.id)
        defaults.set(Array(set), forKey: Self.dismissedKey)
        suggestions.removeAll { $0.id == suggestion.id }
    }

    /// 제안을 앨범에 반영한다. 새 앨범이면 만들고, 있는 앨범이면 채운다. 만든·채운 앨범을 돌려준다.
    @discardableResult
    func apply(_ suggestion: AutoSuggestion, title: String, assetIDs: [String], context: ModelContext) -> Album? {
        let store = AlbumStore(context: context)
        let album: Album
        if let id = suggestion.targetAlbumID,
           let existing = try? context.fetch(FetchDescriptor<Album>(predicate: #Predicate { $0.id == id })).first {
            album = existing
        } else {
            album = store.createAlbum(title: title, kind: suggestion.newKind)
        }
        let dates = PhotoLibrary.creationDates(for: assetIDs)
        store.add(assetIDs.map { (id: $0, takenAt: dates[$0]) }, to: album)
        suggestions.removeAll { $0.id == suggestion.id }
        if case .person(let id) = suggestion.source {
            let albumID = album.id
            let isNew = suggestion.targetAlbumID == nil
            // 고르지 않은 사진은 넘긴 것으로 기억한다.
            if !isNew { rememberSkipped(Set(suggestion.assetIDs).subtracting(assetIDs), for: id) }
            Task {
                // 인물 앨범 이름은 그 사람의 이름이 된다. 앨범과 이어 두면 앨범 이름을 바꿔도 새 사진을 채운다.
                if isNew { await PeopleIndexer.shared.rename(id, to: title) }
                await PeopleIndexer.shared.link(id, toAlbum: albumID)
            }
        }
        Task { await PhotoMetadata.refresh(context: context) }
        return album
    }

    // MARK: 같은 사람인가요?

    /// 같은 사람이에요: `source`를 `target`으로 합치고, 그 사진을 인물 앨범에 넣는다.
    func acceptSamePerson(_ suggestion: AutoSuggestion, context: ModelContext) async {
        guard case .samePerson(let source, let target) = suggestion.source else { return }
        suggestions.removeAll { $0.id == suggestion.id }
        await PeopleIndexer.shared.merge(source, into: target)
        if let albumID = suggestion.targetAlbumID,
           let album = try? context.fetch(FetchDescriptor<Album>(predicate: #Predicate { $0.id == albumID })).first {
            let dates = PhotoLibrary.creationDates(for: suggestion.assetIDs)
            AlbumStore(context: context).add(suggestion.assetIDs.map { (id: $0, takenAt: dates[$0]) }, to: album)
            Task { await PhotoMetadata.refresh(context: context) }
        }
        refresh(container: context.container)
    }

    /// 다른 사람이에요: 다시 묻지 않고, 다시 묶어도 두 사람을 합치지 않는다.
    func rejectSamePerson(_ suggestion: AutoSuggestion) async {
        guard case .samePerson(let source, let target) = suggestion.source else { return }
        suggestions.removeAll { $0.id == suggestion.id }
        await PeopleIndexer.shared.reject(source, notSameAs: target)
    }

    /// 사진이 겹쳐서 찾은 사람과 인물 앨범을 저장한다. 앨범 이름을 그 사람 이름으로 삼고,
    /// 그때 앨범 밖에 있던 사진은 넘긴 것으로 기억해 새로 찾은 사진만 채우기로 묻는다.
    private func save(_ links: [InferredLink]) async {
        for link in links {
            rememberSkipped(link.missing, for: link.personID)
            if link.needsName { await PeopleIndexer.shared.rename(link.personID, to: link.title) }
            await PeopleIndexer.shared.link(link.personID, toAlbum: link.albumID)
        }
    }

    // MARK: 계산

    nonisolated private static func compute(
        container: ModelContainer,
        people peopleContainer: ModelContainer?,
        dismissed: Set<String>,
        dismissedPersonPhotos: [UUID: Set<String>],
        thresholds: AutoClassifier.Thresholds
    ) async -> ([AutoSuggestion], [InferredLink]) {
        var photos = await Task.detached(priority: .userInitiated) { libraryPhotos() }.value
        let scenes = await SceneIndex.shared.scenes(for: photos.map(\.id))
        for index in photos.indices {
            if let found = scenes[photos[index].id] { photos[index].scenes = found }
        }
        let snapshot = photos
        return await Task.detached(priority: .userInitiated) {
            let albums = albumSnapshots(ModelContext(container))
            var people = peopleContainer.map { personSnapshots(ModelContext($0)) } ?? []
            // 연결 없이 만든 인물 앨범의 사람을 찾아, 이번 제안부터 그 앨범의 사람으로 본다.
            let links = AutoClassifier.inferredLinks(people, albums: albums)
            var skipped = dismissedPersonPhotos
            for link in links {
                if let index = people.firstIndex(where: { $0.id == link.personID }) { people[index].albumID = link.albumID }
                skipped[link.personID, default: []].formUnion(link.missing)
            }
            let found = AutoClassifier.suggestions(photos: snapshot, albums: albums, people: people, dismissed: dismissed,
                                                   dismissedPersonPhotos: skipped, thresholds: thresholds)
            return (found, links)
        }.value
    }

    /// 사진 보관함의 모든 사진. 이미지는 불러오지 않고 날짜와 위치만 읽는다.
    nonisolated static func libraryPhotos() -> [LibraryPhoto] {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else { return [] }
        var result: [LibraryPhoto] = []
        PHAsset.fetchAssets(with: .image, options: nil).enumerateObjects { asset, _, _ in
            let coordinate = asset.location?.coordinate
            result.append(LibraryPhoto(
                id: asset.localIdentifier,
                takenAt: asset.creationDate,
                latitude: coordinate?.latitude,
                longitude: coordinate?.longitude
            ))
        }
        return result
    }

    /// 같은 사람인지 견줄 때 사람마다 쓰는 얼굴 수. 고르게 뽑는다.
    nonisolated private static let sampleLimit = 30

    nonisolated private static func personSnapshots(_ context: ModelContext) -> [PersonSnapshot] {
        ((try? context.fetch(FetchDescriptor<Person>())) ?? []).map { person in
            let faces = person.faces
            let step = max(1, faces.count / sampleLimit)
            let samples = stride(from: 0, to: faces.count, by: step).prefix(sampleLimit).map { faces[$0].vector }
            return PersonSnapshot(
                id: person.id, name: person.name, isHidden: person.isHidden, assetIDs: person.assetIDs,
                albumID: person.albumID, samples: samples,
                excluded: Set(faces.flatMap(\.excludedPersonIDs))
            )
        }
    }

    nonisolated private static func albumSnapshots(_ context: ModelContext) -> [AlbumSnapshot] {
        let albums = (try? context.fetch(FetchDescriptor<Album>())) ?? []
        return albums.map { album in
            AlbumSnapshot(
                id: album.id,
                title: album.title,
                kind: album.kind,
                assetIDs: Set(album.links.compactMap { $0.isDeleted ? nil : $0.photo?.assetIdentifier })
            )
        }
    }

    /// 이미 알아 둔 지명만 붙인다(네트워크를 기다리지 않는다).
    private func withKnownNames(_ found: [AutoSuggestion]) -> [AutoSuggestion] {
        found.map { item in
            var item = item
            if let name = placeNames[item.id] { item.title = "\(name) 여행" }
            return item
        }
    }

    /// 여행 제안에 지명을 붙인다("2024년 7월 여행" → "제주시 여행"). 실패하면 원래 이름을 둔다.
    private func named(_ found: [AutoSuggestion]) async -> [AutoSuggestion] {
        var result = found
        var asked = 0
        for index in result.indices {
            guard case .trip = result[index].source, let center = result[index].center else { continue }
            if placeNames[result[index].id] == nil, asked < 8 {
                asked += 1
                let location = CLLocation(latitude: center.latitude, longitude: center.longitude)
                if let name = await PhotoMetadata.placeName(at: location), !name.isEmpty {
                    placeNames[result[index].id] = name
                }
            }
            if let name = placeNames[result[index].id] { result[index].title = "\(name) 여행" }
        }
        return result
    }
}

extension AutoSuggestion {
    /// 카드와 확인 화면의 설명. "사진 48장 · 2024년 7월 3일–6일" / "‘2015년’에 빠진 사진 12장"
    var detail: String {
        let count = "사진 \(assetIDs.count.formatted())장"
        switch source {
        case .trip(let start, let end):
            let days = start.formatted(.dateTime.year().month().day())
            let last = end.formatted(.dateTime.month().day())
            return Calendar.current.isDate(start, inSameDayAs: end) ? "\(days) · \(count)" : "\(days)–\(last) · \(count)"
        case .scene, .person:
            return targetAlbumID == nil ? "새 앨범 · \(count)" : "‘\(title)’에 빠진 \(count)"
        case .samePerson:
            return "‘\(title)’과 같은 사람인가요? · \(count)"
        }
    }

    var reason: String {
        switch source {
        case .trip: "집에서 먼 곳에서 며칠 동안 찍은 사진"
        case .scene(let scene): "\(scene.albumTitle) 사진으로 보여요"
        case .person: "같은 사람이 나온 사진"
        case .samePerson: "얼굴이 닮은 사람"
        }
    }
}
