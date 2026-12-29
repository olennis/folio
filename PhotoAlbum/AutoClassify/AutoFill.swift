import Foundation

/// 앨범별 "새 사진 자동으로 넣기". 채우기 제안 가운데 확실한 사진만 골라 묻지 않고 넣는다.
///
/// "확실함"은 아래를 모두 만족하는 것이다. 하나라도 어긋나면 지금처럼 채우기 제안으로 묻는다.
/// 1. 사람과 앨범이 ID로 이어져 있다(이름만 같은 앨범은 안 된다).
/// 2. 설정을 켠 뒤에 찍은 사진이다. 켜기 전에 앨범에서 뺐을 수 있는 옛 사진은 건드리지 않는다.
/// 3. 자동으로 넣은 적이 없는 사진이다. 넣은 뒤 사용자가 뺐으면 다시 넣지 않는다.
/// 4. 사진에 그 사람의 얼굴이 하나만 있고, 얼굴 품질이 `minimumQuality` 이상이다.
/// 5. 사용자가 앨범에 둔 그 사람의 얼굴이 `minimumReferences`개 이상이고, 그 얼굴들과의 평균 거리가 `maximumDistance` 미만이다.
/// 6. 다음으로 가까운 다른 사람보다 `minimumMargin` 이상 가깝다. 닮은 형제자매를 거르는 조건이다.
struct AutoFillThresholds: Sendable {
    /// 묶기 기준(0.45)보다 좁다. 묶기는 틀려도 물어보고 넣지만, 자동은 묻지 않기 때문이다.
    /// 실제 얼굴 자료(LFW)로 잰 값은 `AutoFillAccuracyTests`에 있다.
    var maximumDistance: Float = 0.40
    var minimumMargin: Float = 0.05
    var minimumReferences = 10
    /// 얼굴 찾기가 받아들이는 최소 품질(0.25)보다 높게 잡는다.
    var minimumQuality: Float = 0.4
}

/// 사진 한 장에 있는 어떤 사람의 얼굴 하나.
struct FaceSnapshot: Sendable, Equatable {
    let assetID: String
    let vector: [Float]
    let quality: Float
}

/// 앨범 하나의 자동 넣기 설정.
struct AutoFillRule: Sendable, Equatable {
    /// 설정을 켠 때. 이 뒤에 찍은 사진만 자동으로 넣는다.
    let since: Date
    /// 자동으로 넣은 적이 있는 사진. 다시 넣지 않고, 사용자가 확인한 얼굴이 아니므로 견주는 기준으로도 쓰지 않는다.
    var added: Set<String> = []
}

/// 묻지 않고 넣을 사진.
struct AutoFill: Sendable, Equatable {
    let personID: UUID
    let albumID: UUID
    let assetIDs: [String]
}

/// 자동으로 넣은 뒤 보여 주는 알림. 사용자가 확인하거나 되돌릴 때까지 남는다.
struct AutoFillNotice: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    let personID: UUID
    let albumID: UUID
    var assetIDs: [String]
}

extension AutoClassifier {
    /// 채우기 제안에서 확실한 사진만 고른다. 제안에 없는 사진(이미 들었거나, 넘겼거나, 뺀 사진)은 절대 고르지 않는다.
    static func autoFills(
        from suggestions: [AutoSuggestion],
        people: [PersonSnapshot],
        albums: [AlbumSnapshot],
        photos: [LibraryPhoto],
        rules: [UUID: AutoFillRule],
        thresholds: AutoFillThresholds = AutoFillThresholds()
    ) -> [AutoFill] {
        guard !rules.isEmpty else { return [] }
        let taken = Dictionary(photos.map { ($0.id, $0.takenAt) }, uniquingKeysWith: { a, _ in a })
        return suggestions.compactMap { item -> AutoFill? in
            guard case .person(let personID) = item.source,
                  let albumID = item.targetAlbumID, let rule = rules[albumID],
                  let person = people.first(where: { $0.id == personID }), person.albumID == albumID,
                  let album = albums.first(where: { $0.id == albumID })
            else { return nil }
            let references = person.faces
                .filter { album.assetIDs.contains($0.assetID) && !rule.added.contains($0.assetID) }
                .map(\.vector)
            guard references.count >= thresholds.minimumReferences else { return nil }
            // 숨긴 사람도 견준다. 숨긴 사람을 닮은 얼굴이 자동으로 들어가면 안 된다.
            let rivals = people.filter { $0.id != personID && !$0.samples.isEmpty }.map(\.samples)
            let faces = Dictionary(grouping: person.faces, by: \.assetID)
            let certain = item.assetIDs.filter { id in
                guard let date = taken[id] ?? nil, date >= rule.since, !rule.added.contains(id),
                      let found = faces[id], found.count == 1 else { return false }
                return isCertain(found[0], references: references, rivals: rivals, thresholds: thresholds)
            }
            return certain.isEmpty ? nil : AutoFill(personID: personID, albumID: albumID, assetIDs: certain)
        }
    }

    /// 얼굴 하나가 그 사람이라고 묻지 않아도 될 만큼 확실한지.
    static func isCertain(
        _ face: FaceSnapshot, references: [[Float]], rivals: [[[Float]]], thresholds: AutoFillThresholds = AutoFillThresholds()
    ) -> Bool {
        guard face.quality >= thresholds.minimumQuality, references.count >= thresholds.minimumReferences else { return false }
        let own = averageDistance([face.vector], references)
        guard own < thresholds.maximumDistance else { return false }
        return rivals.allSatisfy { averageDistance([face.vector], $0) - own >= thresholds.minimumMargin }
    }

    /// 자동으로 넣은 사진을 제안에서 뺀다. 남은 사진이 없는 제안은 없앤다.
    static func removing(_ fills: [AutoFill], from suggestions: [AutoSuggestion]) -> [AutoSuggestion] {
        let added = Dictionary(fills.map { ($0.albumID, Set($0.assetIDs)) }, uniquingKeysWith: { $0.union($1) })
        return suggestions.compactMap { item in
            guard case .person = item.source, let albumID = item.targetAlbumID, let gone = added[albumID] else { return item }
            let rest = item.assetIDs.filter { !gone.contains($0) }
            guard !rest.isEmpty else { return nil }
            return AutoSuggestion(id: item.id, source: item.source, title: item.title, assetIDs: rest, targetAlbumID: albumID)
        }
    }
}

/// 자동 넣기 설정과 기록. 넘긴 사진 기록(`AutoClassifyModel`)과 같이 `UserDefaults`에 둔다.
/// 앨범 저장소의 구조를 바꾸지 않아 이전 버전의 저장소가 그대로 열린다.
struct AutoFillSettings {
    let defaults: UserDefaults
    private static let sinceKey = "autoFill.since"
    private static let addedKey = "autoFill.added"
    private static let noticesKey = "autoFill.notices"

    /// 켠 앨범과 켠 때. 없으면 꺼진 것이다(기본값).
    private var since: [String: Double] {
        get { defaults.dictionary(forKey: Self.sinceKey) as? [String: Double] ?? [:] }
        nonmutating set { defaults.set(newValue, forKey: Self.sinceKey) }
    }

    private var added: [String: [String]] {
        get { defaults.dictionary(forKey: Self.addedKey) as? [String: [String]] ?? [:] }
        nonmutating set { defaults.set(newValue, forKey: Self.addedKey) }
    }

    var notices: [AutoFillNotice] {
        get { defaults.data(forKey: Self.noticesKey).flatMap { try? JSONDecoder().decode([AutoFillNotice].self, from: $0) } ?? [] }
        nonmutating set { defaults.set(try? JSONEncoder().encode(newValue), forKey: Self.noticesKey) }
    }

    var isEmpty: Bool { since.isEmpty }

    func isOn(_ albumID: UUID) -> Bool { since[albumID.uuidString] != nil }

    /// 켠다. 껐다 다시 켜면 그때부터 찍은 사진만 자동으로 넣는다. 자동으로 넣었던 기록은 꺼도 남긴다.
    func set(_ on: Bool, for albumID: UUID, now: Date = .now) {
        if on {
            guard !isOn(albumID) else { return }
            since[albumID.uuidString] = now.timeIntervalSince1970
        } else {
            since[albumID.uuidString] = nil
        }
    }

    var rules: [UUID: AutoFillRule] {
        let added = added
        return Dictionary(uniqueKeysWithValues: since.compactMap { key, time in
            UUID(uuidString: key).map {
                ($0, AutoFillRule(since: Date(timeIntervalSince1970: time), added: Set(added[key] ?? [])))
            }
        })
    }

    /// 자동으로 넣은 사진을 기록하고 알림에 더한다. 아직 확인하지 않은 같은 앨범의 알림이 있으면 합친다.
    func record(_ fill: AutoFill) {
        var all = added
        all[fill.albumID.uuidString] = Array(Set(all[fill.albumID.uuidString] ?? []).union(fill.assetIDs))
        added = all
        var list = notices
        if let index = list.firstIndex(where: { $0.albumID == fill.albumID && $0.personID == fill.personID }) {
            list[index].assetIDs += fill.assetIDs.filter { !list[index].assetIDs.contains($0) }
        } else {
            list.append(AutoFillNotice(personID: fill.personID, albumID: fill.albumID, assetIDs: fill.assetIDs))
        }
        notices = list
    }

    /// 지워진 앨범의 설정과 기록을 지운다.
    func prune(keeping albumIDs: Set<UUID>) {
        let keep = Set(albumIDs.map(\.uuidString))
        let (oldSince, oldAdded, oldNotices) = (since, added, notices)
        let (newSince, newAdded) = (oldSince.filter { keep.contains($0.key) }, oldAdded.filter { keep.contains($0.key) })
        let newNotices = oldNotices.filter { albumIDs.contains($0.albumID) }
        if newSince.count != oldSince.count { since = newSince }
        if newAdded.count != oldAdded.count { added = newAdded }
        if newNotices.count != oldNotices.count { notices = newNotices }
    }
}
