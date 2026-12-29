import Combine
import Photos
import SwiftData
import SwiftUI

/// 정리 탭의 "자동 분류". 얼굴로 찾은 사람과 앨범을 견줘 인물 앨범 제안을 만든다.
@MainActor
final class AutoClassifyModel: ObservableObject {
    static let shared = AutoClassifyModel()

    @Published private(set) var suggestions: [AutoSuggestion] = []
    @Published private(set) var isRefreshing = false
    /// 방금 "같은 사람이에요"로 합친 것. 잠깐 실행 취소를 띄운다.
    @Published private(set) var lastMerge: SamePersonMerge?
    /// 자동으로 넣고 아직 확인받지 않은 사진. 사용자가 자리에 없을 때 넣으므로 시간이 지나도 스스로 사라지지 않는다.
    @Published private(set) var autoFillNotices: [AutoFillNotice] = []

    /// 되돌리는 데 필요한 것: 합치기 전 사람과, 그때 앨범에 새로 넣은 사진.
    struct SamePersonMerge: Identifiable {
        let id = UUID()
        let title: String
        let backup: FaceStore.PersonBackup
        let albumID: UUID?
        let addedAssetIDs: [String]
    }

    private var refreshTask: Task<Void, Never>?
    /// 마지막으로 제안을 구한 때. 분석 중에는 너무 자주 구하지 않는다.
    private var refreshedAt: Date?
    private let defaults: UserDefaults
    /// 앨범에서 뺀 사진과 새 앨범을 만들 때 선택을 푼 사진.
    private let rejections: AlbumRejections
    private static let dismissedKey = "autoClassify.dismissed"
    /// 인물 앨범 채우기에서 넘긴 사진(사람 ID → 사진 ID). 사람 단위로 숨기면 새 사진까지 막히므로 사진 단위로 둔다.
    private static let dismissedPersonPhotosKey = "autoClassify.dismissedPersonPhotos"

    private let autoFill: AutoFillSettings
    private var idleObserver: AnyCancellable?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        rejections = AlbumRejections(defaults: defaults)
        autoFill = AutoFillSettings(defaults: defaults)
        autoFillNotices = autoFill.notices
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
            value.personMinimum = minimum
        }
        #endif
        return value
    }

    /// 제안을 다시 구한다. 보관함과 앨범을 백그라운드에서 읽는다.
    /// 분석 중에 부른다. 마지막으로 구한 지 `interval`초가 지났을 때만 다시 구한다.
    func refreshIfStale(container: ModelContainer, interval: TimeInterval = 60) {
        if let refreshedAt, Date.now.timeIntervalSince(refreshedAt) < interval { return }
        refresh(container: container)
    }

    func refresh(container: ModelContainer) {
        refreshedAt = .now
        refreshTask?.cancel()
        isRefreshing = true
        let dismissed = dismissed
        let dismissedPersonPhotos = dismissedPersonPhotos
        let thresholds = thresholds
        let rejections = rejections
        let rules = autoFill.rules
        // 인물은 켜 둔 사람만. 얼굴 저장소는 앨범 저장소와 따로 있다.
        let people = PeopleSettings.isEnabled ? PeopleIndexer.shared.container : nil
        refreshTask = Task {
            let (found, links, fills) = await Self.compute(container: container, people: people, dismissed: dismissed,
                                                           dismissedPersonPhotos: dismissedPersonPhotos, rejections: rejections,
                                                           thresholds: thresholds, rules: rules)
            guard !Task.isCancelled else { return }
            let added = applyAutoFills(fills, context: container.mainContext)
            suggestions = AutoClassifier.removing(added, from: found)
            if !links.isEmpty { await save(links) }
            guard !Task.isCancelled else { return }
            isRefreshing = false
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
    /// 새 인물 앨범이면 그 이름을 사람 이름으로 삼고 사람과 앨범을 잇는다(끝날 때까지 기다린다).
    @discardableResult
    func apply(_ suggestion: AutoSuggestion, title: String, assetIDs: [String], context: ModelContext) async -> Album? {
        let store = AlbumStore(context: context, rejections: rejections)
        let album: Album
        /// 같은 이름을 적어 이미 있는 사람과 합칠 때 그 사람.
        var sameNameOwner: UUID?
        if let id = suggestion.targetAlbumID,
           let existing = try? context.fetch(FetchDescriptor<Album>(predicate: #Predicate { $0.id == id })).first {
            album = existing
        } else if case .person(let personID) = suggestion.source,
                  let existing = sameNamePersonAlbum(title, context: context) {
            // 이미 있는 인물 앨범과 같은 이름을 적었으면 같은 사람으로 본다. 같은 이름의 앨범을 하나 더 만들지 않고
            // 그 앨범을 채우며, 이어진 사람이 있으면 그 사람과 합친다(무료 한도와 상관없이).
            album = existing
            if let owner = PeopleIndexer.shared.linkedPerson(toAlbum: existing.id), owner != personID { sameNameOwner = owner }
        } else {
            album = store.createAlbum(title: title, kind: .person)
        }
        let dates = PhotoLibrary.creationDates(for: assetIDs)
        // 있던 앨범에서 뺀 사진은 되살리지 않는다(같은 이름을 적어 그 앨범을 채울 때).
        store.add(assetIDs.map { (id: $0, takenAt: dates[$0]) }, to: album, skippingRejected: true)
        // 선택을 푼 사진은 이 앨범에서 뺀 것으로 기억한다. 새 앨범도 마찬가지다. 안 그러면 만들자마자 채우기로 다시 묻는다.
        let present = Set(album.links.compactMap { $0.photo?.assetIdentifier })
        rejections.remember(Set(suggestion.assetIDs).subtracting(assetIDs).subtracting(present), for: album.id)
        suggestions.removeAll { $0.id == suggestion.id }
        if case .person(let id) = suggestion.source, let owner = sameNameOwner {
            await PeopleIndexer.shared.merge(id, into: owner)
        } else if case .person(let id) = suggestion.source {
            let albumID = album.id
            let isNew = suggestion.targetAlbumID == nil
            // 인물 앨범 이름은 그 사람의 이름이 된다. 앨범과 이어 두면 앨범 이름을 바꿔도 새 사진을 채운다.
            if isNew { await PeopleIndexer.shared.rename(id, to: title) }
            await PeopleIndexer.shared.link(id, toAlbum: albumID)
        }
        Task { await PhotoMetadata.refresh(context: context) }
        return album
    }

    /// 이름이 같은 인물 앨범.
    private func sameNamePersonAlbum(_ title: String, context: ModelContext) -> Album? {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        return ((try? context.fetch(FetchDescriptor<Album>())) ?? []).first { $0.kind == .person && $0.title == name }
    }

    // MARK: 새 사진 자동으로 넣기

    func isAutoFillOn(_ albumID: UUID) -> Bool { autoFill.isOn(albumID) }

    /// 앨범의 "새 사진 자동으로 넣기"를 켜거나 끈다. 꺼도 이미 넣은 사진은 그대로 둔다.
    func setAutoFill(_ on: Bool, for albumID: UUID, now: Date = .now) {
        objectWillChange.send()
        autoFill.set(on, for: albumID, now: now)
    }

    /// 앱이 뜰 때 한 번 부른다. 정리 탭을 열지 않아도, 얼굴 분석이 끝날 때마다 켜 둔 앨범을 채운다.
    func startAutoFill(container: ModelContainer) {
        guard idleObserver == nil else { return }
        // 지난번에 백그라운드에서 찾아 둔 사진.
        if !autoFill.isEmpty { refreshIfStale(container: container, interval: 5) }
        idleObserver = PeopleIndexer.shared.$progress
            .map { $0 == nil }
            .removeDuplicates()
            .dropFirst()
            .filter { $0 }
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.autoFill.isEmpty else { return }
                    self.refresh(container: container)
                }
            }
    }

    /// 확실한 사진을 앨범에 넣고 기록한다. 실제로 넣은 것만 돌려준다.
    /// 고르는 동안 설정을 껐거나, 앨범을 지웠거나, 사진을 넘겼을 수 있어 넣기 직전에 다시 본다.
    @discardableResult
    func applyAutoFills(_ fills: [AutoFill], context: ModelContext) -> [AutoFill] {
        if !autoFill.isEmpty || !autoFillNotices.isEmpty, let albums = try? context.fetch(FetchDescriptor<Album>()) {
            autoFill.prune(keeping: Set(albums.map(\.id)))
        }
        let store = AlbumStore(context: context, rejections: rejections)
        let skipped = dismissedPersonPhotos
        var applied: [AutoFill] = []
        for fill in fills {
            guard let rule = autoFill.rules[fill.albumID], let album = store.album(fill.albumID) else { continue }
            let blocked = rule.added.union(skipped[fill.personID] ?? [])
            let ids = fill.assetIDs.filter { !blocked.contains($0) }
            guard !ids.isEmpty else { continue }
            let dates = PhotoLibrary.creationDates(for: ids)
            let added = store
                .add(ids.map { (id: $0, takenAt: dates[$0]) }, to: album, skippingRejected: true)
                .compactMap { $0.photo?.assetIdentifier }
            guard !added.isEmpty else { continue }
            let done = AutoFill(personID: fill.personID, albumID: fill.albumID, assetIDs: added)
            autoFill.record(done)
            applied.append(done)
        }
        if autoFillNotices != autoFill.notices { autoFillNotices = autoFill.notices }
        if !applied.isEmpty { Task { await PhotoMetadata.refresh(context: context) } }
        return applied
    }

    /// 자동으로 넣은 사진을 앨범에서 뺀다. 앨범에서 뺀 사진으로 기억해(`AlbumRejections`) 다시 넣지도, 묻지도 않는다.
    func undoAutoFill(_ notice: AutoFillNotice, context: ModelContext) {
        acknowledgeAutoFill(notice)
        let store = AlbumStore(context: context, rejections: rejections)
        guard let album = store.album(notice.albumID) else { return }
        _ = store.remove(assetIDs: Set(notice.assetIDs), from: album)
    }

    /// 자동으로 넣은 사진을 그대로 두고 알림만 닫는다.
    func acknowledgeAutoFill(_ notice: AutoFillNotice) {
        autoFill.notices = autoFill.notices.filter { $0.id != notice.id }
        autoFillNotices = autoFill.notices
    }

    // MARK: 같은 사람인가요?

    /// 같은 사람이에요: `source`를 `target`으로 합치고, 그 사진을 인물 앨범에 넣는다.
    func acceptSamePerson(_ suggestion: AutoSuggestion, context: ModelContext) async {
        guard case .samePerson(let source, let target) = suggestion.source else { return }
        suggestions.removeAll { $0.id == suggestion.id }
        let backup = await PeopleIndexer.shared.backup(source, mergingInto: target)
        await PeopleIndexer.shared.merge(source, into: target)
        var added: [String] = []
        if let albumID = suggestion.targetAlbumID,
           let album = try? context.fetch(FetchDescriptor<Album>(predicate: #Predicate { $0.id == albumID })).first {
            let dates = PhotoLibrary.creationDates(for: suggestion.assetIDs)
            added = AlbumStore(context: context, rejections: rejections)
                .add(suggestion.assetIDs.map { (id: $0, takenAt: dates[$0]) }, to: album, skippingRejected: true)
                .compactMap { $0.photo?.assetIdentifier }
            Task { await PhotoMetadata.refresh(context: context) }
        }
        if let backup {
            lastMerge = SamePersonMerge(title: suggestion.title, backup: backup,
                                        albumID: suggestion.targetAlbumID, addedAssetIDs: added)
        }
        refresh(container: context.container)
    }

    /// 방금 합친 것을 되돌린다. 사람을 다시 나누고, 그때 앨범에 넣은 사진만 뺀다.
    /// 닮은 두 아이를 잘못 합치면 앨범이 섞이므로 한 번에 되돌릴 수 있어야 한다.
    func undoSamePerson(_ merge: SamePersonMerge, context: ModelContext) async {
        if lastMerge?.id == merge.id { lastMerge = nil }
        await PeopleIndexer.shared.restore(merge.backup)
        if let albumID = merge.albumID,
           let album = try? context.fetch(FetchDescriptor<Album>(predicate: #Predicate { $0.id == albumID })).first {
            let added = Set(merge.addedAssetIDs)
            let store = AlbumStore(context: context, rejections: rejections)
            for link in album.orderedLinks where added.contains(link.photo?.assetIdentifier ?? "") {
                store.remove(link, remembering: false)
            }
        }
        refresh(container: context.container)
    }

    func clearLastMerge(_ merge: SamePersonMerge) {
        if lastMerge?.id == merge.id { lastMerge = nil }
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

    nonisolated static func compute(
        container: ModelContainer,
        people peopleContainer: ModelContainer?,
        dismissed: Set<String>,
        dismissedPersonPhotos: [UUID: Set<String>],
        rejections: AlbumRejections,
        thresholds: AutoClassifier.Thresholds,
        rules: [UUID: AutoFillRule] = [:]
    ) async -> (suggestions: [AutoSuggestion], links: [InferredLink], fills: [AutoFill]) {
        await Task.detached(priority: .userInitiated) {
            let snapshot = libraryPhotos()
            let albums = albumSnapshots(ModelContext(container), rejections: rejections)
            var people = peopleContainer.map { personSnapshots(ModelContext($0), facesFor: Set(rules.keys)) } ?? []
            // 연결 없이 만든 인물 앨범의 사람을 찾아, 이번 제안부터 그 앨범의 사람으로 본다.
            let links = AutoClassifier.inferredLinks(people, albums: albums)
            var skipped = dismissedPersonPhotos
            for link in links {
                if let index = people.firstIndex(where: { $0.id == link.personID }) { people[index].albumID = link.albumID }
                skipped[link.personID, default: []].formUnion(link.missing)
            }
            let found = AutoClassifier.suggestions(photos: snapshot, albums: albums, people: people, dismissed: dismissed,
                                                   dismissedPersonPhotos: skipped, thresholds: thresholds)
            let fills = AutoClassifier.autoFills(from: found, people: people, albums: albums, photos: snapshot, rules: rules)
            return (found, links, fills)
        }.value
    }

    /// 사진 보관함의 모든 사진. 이미지는 불러오지 않고 찍은 날짜만 읽는다.
    nonisolated static func libraryPhotos() -> [LibraryPhoto] {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else { return [] }
        var result: [LibraryPhoto] = []
        PHAsset.fetchAssets(with: .image, options: nil).enumerateObjects { asset, _, _ in
            result.append(LibraryPhoto(id: asset.localIdentifier, takenAt: asset.creationDate))
        }
        return result
    }

    /// 같은 사람인지 견줄 때 사람마다 쓰는 얼굴 수. 고르게 뽑는다.
    nonisolated private static let sampleLimit = 30

    nonisolated private static func personSnapshots(_ context: ModelContext, facesFor albums: Set<UUID>) -> [PersonSnapshot] {
        ((try? context.fetch(FetchDescriptor<Person>())) ?? []).map { person in
            let faces = person.faces
            let step = max(1, faces.count / sampleLimit)
            let samples = stride(from: 0, to: faces.count, by: step).prefix(sampleLimit).map { faces[$0].vector }
            let wantsFaces = person.albumID.map { albums.contains($0) } ?? false
            return PersonSnapshot(
                id: person.id, name: person.name, isHidden: person.isHidden, assetIDs: person.assetIDs,
                albumID: person.albumID, samples: samples,
                excluded: Set(faces.flatMap(\.excludedPersonIDs)),
                faces: wantsFaces
                    ? faces.map { FaceSnapshot(assetID: $0.assetLocalIdentifier, vector: $0.vector, quality: $0.quality) } : []
            )
        }
    }

    nonisolated private static func albumSnapshots(_ context: ModelContext, rejections: AlbumRejections) -> [AlbumSnapshot] {
        let albums = (try? context.fetch(FetchDescriptor<Album>())) ?? []
        return albums.map { album in
            var snapshot = AlbumSnapshot(
                id: album.id,
                title: album.title,
                kind: album.kind,
                assetIDs: Set(album.links.compactMap { $0.isDeleted ? nil : $0.photo?.assetIdentifier })
            )
            // 사진을 읽은 뒤에 읽는다. 그 사이에 뺀 사진이 "앨범에 없고 뺀 기록도 없는" 사진으로 보이지 않게 한다.
            snapshot.rejectedIDs = rejections.assetIDs(for: snapshot.id)
            return snapshot
        }
    }

}

extension AutoSuggestion {
    /// 카드와 확인 화면의 설명. "새 앨범 · 사진 48장" / "‘하온’에 빠진 사진 12장"
    var detail: String {
        let count = "사진 \(assetIDs.count.formatted())장"
        switch source {
        case .person:
            if targetAlbumID != nil { return "‘\(title)’에 빠진 \(count)" }
            return title.isEmpty ? "이름을 붙이면 인물 앨범이 생겨요 · \(count)" : "새 앨범 · \(count)"
        case .samePerson:
            return "‘\(title)’\(Josa.과와(title)) 같은 사람인가요? · \(count)"
        }
    }

    var reason: String {
        switch source {
        case .person: "같은 사람이 나온 사진"
        case .samePerson: "얼굴이 닮은 사람"
        }
    }
}
