import Foundation

/// 사진 보관함의 사진 한 장. 채울 사진을 찍은 순서로 늘어놓는 데 쓴다.
struct LibraryPhoto: Sendable, Equatable {
    let id: String
    let takenAt: Date?
}

/// 자동 분류가 보는 사람 한 명의 요약(얼굴로 찾은 사람).
struct PersonSnapshot: Sendable, Equatable {
    let id: UUID
    let name: String?
    let isHidden: Bool
    let assetIDs: [String]
    /// 이어 둔 인물 앨범(`Album.id`).
    var albumID: UUID? = nil
    /// 같은 사람인지 견줄 때 쓰는 얼굴 임베딩 일부.
    var samples: [[Float]] = []
    /// "이 사람 아님"이나 "같은 사람 아님"으로 뺀 사람.
    var excluded: Set<UUID> = []
    /// 이 사람의 모든 얼굴. "새 사진 자동으로 넣기"를 켠 앨범의 사람만 채운다(`autoFills`).
    var faces: [FaceSnapshot] = []
}

/// 사진이 겹쳐서 찾은 사람과 인물 앨범의 짝. 저장해 두면 다음부터는 ID로 잇는다.
struct InferredLink: Sendable, Equatable {
    let personID: UUID
    let albumID: UUID
    let title: String
    let needsName: Bool
    /// 이을 때 이미 앨범 밖에 있던 사진. 사용자가 일부러 뺀 것으로 보고 채우기로 묻지 않는다.
    let missing: [String]
}

/// 자동 분류가 보는 앨범 한 개의 요약. 모델 객체 대신 값으로 넘겨 백그라운드에서 쓴다.
struct AlbumSnapshot: Sendable, Equatable {
    let id: UUID
    let title: String
    let kind: AlbumKind
    let assetIDs: Set<String>
    /// 사용자가 이 앨범에서 뺀 사진. 이 앨범에 다시 제안하지 않는다.
    var rejectedIDs: Set<String> = []
}

/// 자동 분류 제안 하나: 한 사람의 사진으로 인물 앨범을 만들거나 채우자는 것, 또는 같은 사람인지 묻는 것.
struct AutoSuggestion: Identifiable, Sendable, Equatable {
    enum Source: Sendable, Equatable {
        case person(UUID)
        /// 앨범과 이어지지 않은 사람(`source`)이 인물 앨범과 이어진 사람(`target`)과 같아 보인다.
        case samePerson(source: UUID, target: UUID)
    }

    /// 같은 묶음이면 다시 계산해도 같은 값. 숨긴 제안을 기억하는 데 쓴다.
    let id: String
    let source: Source
    /// 만들 앨범 이름, 또는 채울 앨범의 이름.
    var title: String
    /// 넣을 사진. 채울 앨범에 이미 든 사진은 뺐다. 찍은 순서.
    let assetIDs: [String]
    /// 채울 앨범. nil이면 새로 만든다.
    let targetAlbumID: UUID?

    /// 앨범이 없는 사람의 새 인물 앨범 제안. 이름이 없으면(`title`이 비었으면) "누구예요?"로 묻는다.
    var asksWho: Bool {
        if case .person = source, targetAlbumID == nil { true } else { false }
    }

    var symbol: String {
        switch source {
        case .person: "person.crop.circle"
        case .samePerson: "person.2.fill"
        }
    }
}

/// 얼굴로 찾은 사람마다 인물 앨범을 제안한다. 상태 없는 계산이라 어느 스레드에서 불러도 된다.
enum AutoClassifier {
    struct Thresholds: Sendable {
        /// 새 인물 앨범을 제안할 최소 사진 수. 이어진 앨범을 채울 때는 한 장이라도 제안한다.
        var personMinimum = 10
        /// 두 사람의 얼굴 평균 거리가 이보다 가까우면 같은 사람인지 묻는다. 묶기 기준(0.45)보다 넓게 잡아,
        /// 자동으로는 안 묶였지만 같은 사람일 수 있는 경우를 사용자에게 맡긴다.
        var samePersonDistance: Float = 0.55
        /// 한 번에 묻는 "같은 사람인가요?" 수. 너무 많으면 귀찮다.
        var samePersonLimit = 5
        /// 두 사람이 이만큼 많은 사진에 함께 나왔으면 다른 사람이므로 묻지 않는다. 한 장은 거울이나 사진 속 사진일 수 있어 봐준다.
        var togetherPhotos = 2
    }

    static func suggestions(
        photos: [LibraryPhoto],
        albums: [AlbumSnapshot],
        people: [PersonSnapshot] = [],
        dismissed: Set<String> = [],
        dismissedPersonPhotos: [UUID: Set<String>] = [:],
        thresholds: Thresholds = Thresholds()
    ) -> [AutoSuggestion] {
        let same = samePerson(people, albums: albums, thresholds: thresholds).filter { !dismissed.contains($0.id) }
        // 이어진 사람과 닮은 묶음은 "누구예요?"(새 사람)보다 "같은 사람인가요?"를 먼저 묻는다. 같은 아이가 두 묶음으로
        // 나뉘었을 때 무료 사용자가 자기 아이의 두 번째 묶음에서 결제 화면을 보지 않게 한다.
        let asked = Set(same.compactMap { item -> UUID? in
            if case .samePerson(let source, _) = item.source { source } else { nil }
        })
        let found = Self.people(people, photos: photos, albums: albums, dismissedPhotos: dismissedPersonPhotos, thresholds: thresholds)
            .filter { item in
                guard item.asksWho, case .person(let id) = item.source else { return true }
                return !asked.contains(id)
            }
        return found.filter { !dismissed.contains($0.id) } + same
    }

    // MARK: 인물

    /// 사람이 이어진 인물 앨범. 이어 둔 앨범이 먼저, 없으면 이름이 같은 인물 앨범(이어 두기 전의 앨범).
    static func album(of person: PersonSnapshot, in albums: [AlbumSnapshot]) -> AlbumSnapshot? {
        if let id = person.albumID, let linked = albums.first(where: { $0.id == id }) { return linked }
        return person.name.flatMap { name in albums.first { $0.kind == .person && $0.title == name } }
    }

    /// 사람과 이어지지 않은 인물 앨범(연결 기능 전에 만들었거나 직접 만든 앨범)에서 그 사람을 찾는다.
    /// 사람 사진의 절반 이상, 3장 이상이 한 인물 앨범에 들어 있으면 그 앨범의 사람으로 본다.
    /// 한 앨범에는 한 사람만, 겹치는 사진이 많은 짝부터 잇는다. `missing`은 그 사람 사진 가운데 앨범에 없는 것.
    static func inferredLinks(_ people: [PersonSnapshot], albums: [AlbumSnapshot]) -> [InferredLink] {
        var taken = Set(people.compactMap { album(of: $0, in: albums)?.id })
        let candidates = albums.filter { $0.kind == .person && !taken.contains($0.id) }
        var pairs: [(person: PersonSnapshot, album: AlbumSnapshot, overlap: Int)] = []
        for person in people where !person.isHidden && album(of: person, in: albums) == nil {
            for album in candidates {
                let overlap = person.assetIDs.reduce(0) { $0 + (album.assetIDs.contains($1) ? 1 : 0) }
                if overlap >= 3, overlap * 2 >= person.assetIDs.count { pairs.append((person, album, overlap)) }
            }
        }
        var linked = Set<UUID>()
        var result: [InferredLink] = []
        for pair in pairs.sorted(by: { $0.overlap > $1.overlap })
        where !linked.contains(pair.person.id) && !taken.contains(pair.album.id) {
            linked.insert(pair.person.id)
            taken.insert(pair.album.id)
            result.append(InferredLink(
                personID: pair.person.id, albumID: pair.album.id, title: pair.album.title,
                needsName: pair.person.name == nil,
                missing: pair.person.assetIDs.filter { !pair.album.assetIDs.contains($0) }
            ))
        }
        return result
    }

    /// 같은 사람이 나온 사진을 인물 앨범으로. 이어진 인물 앨범이 있으면 빠진 사진을 채운다.
    /// 사용자가 앨범에서 뺀 사진(`AlbumSnapshot.rejectedIDs`)은 그 앨범에 다시 묻지 않는다.
    /// 채우기에서 넘긴 사진(`dismissedPhotos`)도 다시 묻지 않지만, 그 뒤에 새로 찾은 사진은 다시 묻는다.
    /// 숨긴 사람은 제안하지 않는다. 사진 순서는 찍은 순서.
    static func people(
        _ people: [PersonSnapshot],
        photos: [LibraryPhoto],
        albums: [AlbumSnapshot],
        dismissedPhotos: [UUID: Set<String>] = [:],
        thresholds: Thresholds
    ) -> [AutoSuggestion] {
        let taken = Dictionary(photos.map { ($0.id, $0.takenAt ?? .distantPast) }, uniquingKeysWith: { a, _ in a })
        return people.filter { !$0.isHidden }.compactMap { person in
            let target = album(of: person, in: albums)
            let skipped = target.map { (dismissedPhotos[person.id] ?? []).union($0.rejectedIDs) } ?? []
            let missing = person.assetIDs
                .filter { !(target?.assetIDs.contains($0) ?? false) && !skipped.contains($0) }
                .sorted { (taken[$0] ?? .distantPast) < (taken[$1] ?? .distantPast) }
            let enough = target == nil ? missing.count >= thresholds.personMinimum : !missing.isEmpty
            guard enough else { return nil }
            return AutoSuggestion(
                // 채우기는 사진 단위로 넘기므로 사람 단위로 숨기는 새 앨범 제안과 ID를 나눈다.
                id: target == nil ? "person-\(person.id.uuidString)" : "person-fill-\(person.id.uuidString)",
                source: .person(person.id),
                // 이름 없는 사람은 비워 두고 화면에서 "누구예요?"로 묻는다.
                title: target?.title ?? person.name ?? "",
                assetIDs: missing,
                targetAlbumID: target?.id
            )
        }
        .sorted { $0.assetIDs.count > $1.assetIDs.count }
    }

    /// 인물 앨범과 이어지지 않은 사람 가운데, 이어진 사람과 얼굴이 가까운 사람을 "같은 사람인가요?"로 묻는다.
    /// 사람마다 가장 가까운 한 명만, 가까운 순으로 `samePersonLimit`개까지. 숨긴 사람과 이미 아니라고 한 짝은 뺀다.
    /// 넣을 사진에서 그 앨범에서 뺀 사진은 빠진다. 모두 뺀 사진이면 묻지 않는다.
    static func samePerson(_ people: [PersonSnapshot], albums: [AlbumSnapshot], thresholds: Thresholds) -> [AutoSuggestion] {
        let targets = people.compactMap { person -> (person: PersonSnapshot, album: AlbumSnapshot)? in
            guard !person.samples.isEmpty, let album = album(of: person, in: albums) else { return nil }
            return (person, album)
        }
        guard !targets.isEmpty else { return [] }
        let linked = Set(targets.map(\.person.id))
        var found: [(suggestion: AutoSuggestion, distance: Float)] = []
        for person in people where !person.isHidden && !linked.contains(person.id) && !person.samples.isEmpty {
            var best: (target: PersonSnapshot, album: AlbumSnapshot, distance: Float)?
            let photos = Set(person.assetIDs)
            for target in targets where !person.excluded.contains(target.person.id) && !target.person.excluded.contains(person.id) {
                // 형제처럼 닮아도 함께 찍힌 사진이 있으면 다른 사람이다.
                if target.person.assetIDs.lazy.filter(photos.contains).prefix(thresholds.togetherPhotos).count >= thresholds.togetherPhotos { continue }
                let distance = averageDistance(person.samples, target.person.samples)
                if distance < thresholds.samePersonDistance, distance < (best?.distance ?? .infinity) {
                    best = (target.person, target.album, distance)
                }
            }
            guard let best else { continue }
            let assetIDs = person.assetIDs.filter { !best.album.rejectedIDs.contains($0) }
            guard !assetIDs.isEmpty else { continue }
            found.append((AutoSuggestion(
                id: "same-\(person.id.uuidString)-\(best.target.id.uuidString)",
                source: .samePerson(source: person.id, target: best.target.id),
                title: best.album.title,
                assetIDs: assetIDs,
                targetAlbumID: best.album.id
            ), best.distance))
        }
        return found.sorted { $0.distance < $1.distance }.prefix(thresholds.samePersonLimit).map(\.suggestion)
    }

    /// 두 얼굴 묶음의 모든 쌍 거리 평균(묶기와 같은 평균 연결).
    static func averageDistance(_ a: [[Float]], _ b: [[Float]]) -> Float {
        guard !a.isEmpty, !b.isEmpty else { return .infinity }
        var sum: Float = 0
        for x in a { for y in b { sum += FaceVector.distance(x, y) } }
        return sum / Float(a.count * b.count)
    }
}

/// 얼굴 찾기 진행 문구. 첫 가치까지 얼마나 걸리는지 알려 준다.
enum PeopleProgress {
    /// 사진 한 장을 보는 데 드는 시간(iPhone 15 Pro 실측 0.097초, docs/RELEASE.md A-4). 기기마다 다르니 어림값이다.
    static let secondsPerPhoto: Double = 0.1

    /// "얼굴 찾는 중 1,240/8,300장 · 약 12분 남음"
    static func text(done: Int, total: Int) -> String {
        "얼굴 찾는 중 \(done.formatted())/\(total.formatted())장 · \(remaining(total - done))"
    }

    static func remaining(_ photos: Int) -> String {
        let minutes = Int((Double(max(photos, 0)) * secondsPerPhoto / 60).rounded(.up))
        if minutes <= 1 { return "곧 끝나요" }
        if minutes < 60 { return "약 \(minutes)분 남음" }
        let hours = Double(minutes) / 60
        return "약 \(hours < 10 ? hours.formatted(.number.precision(.fractionLength(0...1))) : Int(hours.rounded()).formatted())시간 남음"
    }

    /// 아직 "누구예요?"가 없을 때의 안내.
    static func hint(isIndexing: Bool) -> String {
        let minimum = AutoClassifier.Thresholds().personMinimum
        return isIndexing
            ? "같은 사람이 \(minimum)장 넘게 모이면 ‘누구예요?’로 알려 드려요. 앱을 켜 두거나, 충전할 때 이어서 찾아요."
            : "같은 사람이 나온 사진이 \(minimum)장 넘게 모이면 ‘누구예요?’로 알려 드려요."
    }
}
