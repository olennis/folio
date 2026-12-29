import CoreGraphics
import os
import Foundation
import SwiftData

/// 사진에서 찾은 얼굴 하나. 임베딩과 상자는 기기 안에만 둔다.
@Model
final class Face {
    @Attribute(.unique) var id: UUID
    var assetLocalIdentifier: String
    /// 얼굴 상자. 사진 크기에 대한 비율(0~1), 왼쪽 위가 원점.
    var boxX: Double
    var boxY: Double
    var boxWidth: Double
    var boxHeight: Double
    /// 128차원 Float32 임베딩.
    var embedding: Data
    var quality: Float
    var person: Person?
    /// "이 사람 아님"으로 뺀 사람. 다시 묶을 때 이 사람에게는 붙지 않는다.
    var excludedPersonIDs: [UUID] = []
    var createdAt: Date

    init(assetLocalIdentifier: String, box: CGRect, embedding: [Float], quality: Float) {
        id = UUID()
        self.assetLocalIdentifier = assetLocalIdentifier
        boxX = box.minX
        boxY = box.minY
        boxWidth = box.width
        boxHeight = box.height
        self.embedding = FaceVector.data(embedding)
        self.quality = quality
        createdAt = .now
    }

    var box: CGRect { CGRect(x: boxX, y: boxY, width: boxWidth, height: boxHeight) }
    var vector: [Float] { FaceVector.vector(embedding) }
}

/// 같은 사람으로 묶인 얼굴들.
@Model
final class Person {
    @Attribute(.unique) var id: UUID
    var name: String?
    @Relationship(deleteRule: .nullify, inverse: \Face.person) var faces: [Face] = []
    /// 목록에 보여 줄 얼굴. 품질이 가장 좋은 얼굴을 고른다.
    var representativeFaceID: UUID?
    var isHidden: Bool = false
    /// 사용자가 이름을 붙이거나 합쳐서 확정한 사람. 다시 묶을 때 이 사람의 얼굴은 고정점이 된다.
    var isConfirmed: Bool = false
    /// 이 사람의 인물 앨범(앨범 저장소의 `Album.id`). 앨범 이름이 바뀌어도 이어진다. 앨범이 지워졌으면 무시한다.
    var albumID: UUID?
    var createdAt: Date

    init(name: String? = nil) {
        id = UUID()
        self.name = name
        createdAt = .now
    }

    var representativeFace: Face? {
        faces.first { $0.id == representativeFaceID } ?? faces.max { $0.quality < $1.quality }
    }

    /// 이 사람이 나온 사진(중복 없이).
    var assetIDs: [String] {
        var seen = Set<String>()
        return faces.sorted { $0.createdAt < $1.createdAt }.compactMap { seen.insert($0.assetLocalIdentifier).inserted ? $0.assetLocalIdentifier : nil }
    }
}

/// iCloud에만 있어 불러오지 못한 사진. iCloud 사진을 받지 않는 동안에는 다시 시도하지 않는다.
@Model
final class CloudOnlyAsset {
    @Attribute(.unique) var assetLocalIdentifier: String
    var checkedAt: Date

    init(assetLocalIdentifier: String) {
        self.assetLocalIdentifier = assetLocalIdentifier
        checkedAt = .now
    }
}

/// 얼굴을 찾아 본 사진. 중단된 뒤 다시 시작할 때 이미 본 사진을 건너뛴다.
@Model
final class IndexedAsset {
    @Attribute(.unique) var assetLocalIdentifier: String
    var faceCount: Int
    var indexedAt: Date

    init(assetLocalIdentifier: String, faceCount: Int) {
        self.assetLocalIdentifier = assetLocalIdentifier
        self.faceCount = faceCount
        indexedAt = .now
    }
}

/// 얼굴 저장소 구조의 버전. 다음 버전에서 `Face`·`Person`을 바꿀 때는 지금 모델을 여기 얼려 두고 V2를 더한다
/// (`PholioSchemaV1`과 같은 방법).
enum PeopleSchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)

    static var models: [any PersistentModel.Type] {
        [Face.self, Person.self, IndexedAsset.self, CloudOnlyAsset.self]
    }
}

enum PeopleMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [PeopleSchemaV1.self] }
    static var stages: [MigrationStage] { [] }
}

/// 얼굴 데이터 저장소. 앨범 저장소와 다른 파일이라 기능을 끄면 파일째 지운다.
///
/// 얼굴 특징값은 생체정보에 가까워 기기 밖으로 내보내지 않는다. 그래서 저장소를 담은 폴더를
/// iCloud·컴퓨터 백업에서 뺀다(SQLite 곁다리 파일까지 빠지도록 파일이 아니라 폴더에 건다).
/// 사진에서 다시 계산할 수 있는 데이터라 백업하지 않아도 된다. 새 기기에서는 처음부터 다시 찾는다.
enum FaceStoreContainer {
    static let models: [any PersistentModel.Type] = PeopleSchemaV1.models

    private static var applicationSupport: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    /// 백업에서 뺀 폴더.
    static var folder: URL { applicationSupport.appendingPathComponent("People", isDirectory: true) }

    static var url: URL { folder.appendingPathComponent("people.store") }

    /// 1.0.25까지 쓰던 자리(앱 지원 폴더 바로 아래, 백업에 들어감).
    private static var legacyURL: URL { applicationSupport.appendingPathComponent("people.store") }

    /// 열지 못한 저장소를 옮겨 두는 자리. 지우지 않고 한 벌만 남긴다.
    private static var brokenFolder: URL { folder.appendingPathComponent("Broken", isDirectory: true) }

    private static let suffixes = ["", "-wal", "-shm"]

    static func make(inMemory: Bool = false) throws -> ModelContainer {
        if inMemory {
            return try open(ModelConfiguration("people", isStoredInMemoryOnly: true))
        }
        try prepareFolder()
        do {
            return try open(ModelConfiguration("people", url: url))
        } catch {
            // 다음 버전의 저장소를 이전 앱으로 열었거나 파일이 망가졌다. 그대로 두면 인물 기능이 영영 멈추므로
            // 옮겨 두고 새로 만든다. 얼굴은 사진에서 다시 찾고, 인물 앨범은 이름이 같으면 다시 이어진다.
            moveAside()
            return try open(ModelConfiguration("people", url: url))
        }
    }

    private static func open(_ configuration: ModelConfiguration) throws -> ModelContainer {
        try ModelContainer(for: Schema(versionedSchema: PeopleSchemaV1.self), migrationPlan: PeopleMigrationPlan.self,
                           configurations: configuration)
    }

    /// 폴더를 만들고 백업에서 뺀다. 예전 자리에 저장소가 있으면 옮겨 온다.
    static func prepareFolder() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var folder = folder
        try folder.setResourceValues(values)
        if fm.fileExists(atPath: legacyURL.path), !fm.fileExists(atPath: url.path) {
            for suffix in suffixes {
                try? fm.moveItem(at: URL(fileURLWithPath: legacyURL.path + suffix), to: URL(fileURLWithPath: url.path + suffix))
            }
        }
    }

    private static func moveAside() {
        let fm = FileManager.default
        try? fm.removeItem(at: brokenFolder)
        try? fm.createDirectory(at: brokenFolder, withIntermediateDirectories: true)
        for suffix in suffixes {
            try? fm.moveItem(at: URL(fileURLWithPath: url.path + suffix),
                             to: brokenFolder.appendingPathComponent("people.store" + suffix))
        }
    }

    /// 저장된 얼굴·사람·기록을 모두 지운다. 파일과 곁다리 파일(-wal, -shm), 예전 자리와 옮겨 둔 것까지.
    static func deleteFiles() {
        let fm = FileManager.default
        for base in [url, legacyURL] {
            for suffix in suffixes {
                try? fm.removeItem(at: URL(fileURLWithPath: base.path + suffix))
            }
        }
        try? fm.removeItem(at: brokenFolder)
    }
}

/// 얼굴 저장소를 다루는 일. 백그라운드에서 돌도록 자기 컨텍스트를 가진다.
@ModelActor
actor FaceStore {
    // MARK: 기록

    func indexedAssetIDs() -> Set<String> {
        var descriptor = FetchDescriptor<IndexedAsset>()
        descriptor.propertiesToFetch = [\.assetLocalIdentifier]
        return Set(((try? modelContext.fetch(descriptor)) ?? []).map(\.assetLocalIdentifier))
    }

    func cloudOnlyAssetIDs() -> Set<String> {
        var descriptor = FetchDescriptor<CloudOnlyAsset>()
        descriptor.propertiesToFetch = [\.assetLocalIdentifier]
        return Set(((try? modelContext.fetch(descriptor)) ?? []).map(\.assetLocalIdentifier))
    }

    /// iCloud에만 있어 못 본 사진으로 남긴다. 이미 남겼으면 그대로 둔다.
    func markCloudOnly(_ assetID: String) {
        let found = try? modelContext.fetch(FetchDescriptor<CloudOnlyAsset>(predicate: #Predicate { $0.assetLocalIdentifier == assetID })).first
        if found == nil { modelContext.insert(CloudOnlyAsset(assetLocalIdentifier: assetID)) }
    }

    /// 사진 한 장에서 찾은 얼굴을 넣는다. 얼굴이 없어도 "본 사진"으로 기록한다.
    /// 넣은 얼굴은 바로 가장 가까운 사람에게 붙인다(증분). 붙일 사람이 없으면 다음 재묶음까지 기다린다.
    @discardableResult
    func add(assetID: String, faces: [(box: CGRect, embedding: [Float], quality: Float)], clusterer: AverageLinkageClusterer) -> Int {
        // 멈춘 작업과 새 작업이 같은 사진을 함께 봤으면 먼저 넣은 쪽만 남긴다(얼굴이 두 번 들어가지 않게).
        var seen = FetchDescriptor<IndexedAsset>(predicate: #Predicate { $0.assetLocalIdentifier == assetID })
        seen.fetchLimit = 1
        if ((try? modelContext.fetchCount(seen)) ?? 0) > 0 { return 0 }
        // 한 사진의 얼굴을 한꺼번에 넘겨, 두 얼굴이 같은 사람에게 붙지 않게 한다.
        let matches = clusterer.assign(faces.map(\.embedding), among: personSamples())
        var assigned = 0
        for (item, match) in zip(faces, matches) {
            let face = Face(assetLocalIdentifier: assetID, box: item.box, embedding: item.embedding, quality: item.quality)
            modelContext.insert(face)
            if let match, let person = person(match) {
                face.person = person
                assigned += 1
            }
        }
        modelContext.insert(IndexedAsset(assetLocalIdentifier: assetID, faceCount: faces.count))
        // iCloud에서 받아 와 이제 봤으면 건너뛴 기록을 지운다.
        if let skipped = try? modelContext.fetch(FetchDescriptor<CloudOnlyAsset>(predicate: #Predicate { $0.assetLocalIdentifier == assetID })) {
            skipped.forEach(modelContext.delete)
        }
        return assigned
    }

    func save() {
        do { try modelContext.save() } catch { Log.store.error("얼굴 저장소 저장 실패: \(String(describing: error), privacy: .public)") }
    }

    /// 보관함에서 사라진 사진의 얼굴과 기록을 지운다. 얼굴이 하나도 남지 않은 사람도 지운다.
    func remove(assetIDs: Set<String>) {
        guard !assetIDs.isEmpty else { return }
        let faces = (try? modelContext.fetch(FetchDescriptor<Face>())) ?? []
        for face in faces where assetIDs.contains(face.assetLocalIdentifier) { modelContext.delete(face) }
        let records = (try? modelContext.fetch(FetchDescriptor<IndexedAsset>())) ?? []
        for record in records where assetIDs.contains(record.assetLocalIdentifier) { modelContext.delete(record) }
        let skipped = (try? modelContext.fetch(FetchDescriptor<CloudOnlyAsset>())) ?? []
        for record in skipped where assetIDs.contains(record.assetLocalIdentifier) { modelContext.delete(record) }
        // 지운 얼굴이 사람의 faces에서 빠지는 것은 저장할 때라 먼저 저장한다.
        save()
        dropEmptyPeople()
        sampleCache = [:]
        save()
    }

    // MARK: 묶기

    /// 전체 재묶음을 한 횟수. 분석 중 재묶음이 너무 잦지 않은지 테스트에서 본다.
    private(set) var reclusterCount = 0

    /// 사람마다 비교에 쓸 얼굴(최대 `sampleLimit`장, 고르게 뽑음). 증분으로 붙일 때 쓴다.
    private var sampleCache: [UUID: [[Float]]] = [:]
    private static let sampleLimit = 60

    private func personSamples() -> [(id: UUID, members: [[Float]])] {
        let people = (try? modelContext.fetch(FetchDescriptor<Person>())) ?? []
        return people.compactMap { person in
            if let cached = sampleCache[person.id] { return (person.id, cached) }
            let faces = person.faces
            guard !faces.isEmpty else { return nil }
            let step = max(1, faces.count / Self.sampleLimit)
            let sample = stride(from: 0, to: faces.count, by: step).prefix(Self.sampleLimit).map { faces[$0].vector }
            sampleCache[person.id] = sample
            return (person.id, sample)
        }
    }

    private func person(_ id: UUID) -> Person? {
        try? modelContext.fetch(FetchDescriptor<Person>(predicate: #Predicate { $0.id == id })).first
    }

    /// 사람에 아직 안 붙은 얼굴 수. 많이 쌓이면 다시 묶는다.
    func unassignedCount() -> Int {
        // 선택 관계를 nil과 비교하는 Predicate는 iOS 17에서 믿기 어려워 불러와서 센다.
        ((try? modelContext.fetch(FetchDescriptor<Face>())) ?? []).filter { $0.person == nil }.count
    }

    /// 모든 얼굴을 처음부터 다시 묶는다. 확정한 사람의 얼굴은 고정점으로 두고, 다른 묶음은 겹치는 얼굴이
    /// 가장 많은 기존 사람을 이어받아 이름·숨김을 지킨다. `minimumFaces`보다 작은 묶음은 사람으로 만들지 않는다.
    func recluster(using clusterer: AverageLinkageClusterer, minimumFaces: Int = 2) {
        reclusterCount += 1
        // 품질 좋은 얼굴부터 넘긴다. 얼굴이 아주 많으면 앞쪽만 거리 표로 묶기 때문이다.
        let faces = (try? modelContext.fetch(FetchDescriptor<Face>(sortBy: [SortDescriptor(\.quality, order: .reverse), SortDescriptor(\.createdAt)]))) ?? []
        guard !faces.isEmpty else { return }
        let people = (try? modelContext.fetch(FetchDescriptor<Person>())) ?? []

        // 확정한 사람마다 고정 번호.
        let confirmed = people.filter(\.isConfirmed)
        let anchorLabel = Dictionary(uniqueKeysWithValues: confirmed.enumerated().map { ($1.id, $0) })
        var anchors: [Int: Int] = [:]
        var forbidden: [Int: Set<Int>] = [:]
        for (index, face) in faces.enumerated() {
            if let id = face.person?.id, let label = anchorLabel[id] { anchors[index] = label }
            let banned = Set(face.excludedPersonIDs.compactMap { anchorLabel[$0] })
            if !banned.isEmpty { forbidden[index] = banned }
        }

        // 같은 사진 속 두 얼굴은 다른 사람이다. 사진마다 번호를 매겨 넘긴다.
        var photoNumbers: [String: Int] = [:]
        let photos = faces.map { face -> Int in
            if let known = photoNumbers[face.assetLocalIdentifier] { return known }
            let number = photoNumbers.count
            photoNumbers[face.assetLocalIdentifier] = number
            return number
        }
        let labels = clusterer.cluster(faces.map(\.vector), anchors: anchors, forbidden: forbidden, photos: photos)
        var groups: [Int: [Face]] = [:]
        for (face, label) in zip(faces, labels) { groups[label, default: []].append(face) }

        var used = Set<UUID>()
        for (label, members) in groups.sorted(by: { $0.key < $1.key }) {
            if label < confirmed.count {
                // 확정한 사람: 고정점에 새로 붙은 얼굴까지. 그 사람을 뺀 얼굴은 붙이지 않는다.
                let person = confirmed[label]
                for face in members where !face.excludedPersonIDs.contains(person.id) { face.person = person }
                used.insert(person.id)
                continue
            }
            guard members.count >= minimumFaces else {
                for face in members where !(face.person?.isConfirmed ?? false) { face.person = nil }
                continue
            }
            // 확정하지 않은 사람 가운데 이 묶음과 가장 많이 겹치는 사람을 이어받는다.
            var counts: [UUID: Int] = [:]
            for face in members { if let p = face.person, !p.isConfirmed, !used.contains(p.id) { counts[p.id, default: 0] += 1 } }
            let keep = counts.max { $0.value < $1.value }.flatMap { best in people.first { $0.id == best.key } }
            let person = keep ?? {
                let new = Person()
                modelContext.insert(new)
                return new
            }()
            used.insert(person.id)
            for face in members where !face.excludedPersonIDs.contains(person.id) { face.person = person }
        }
        dropEmptyPeople()
        refreshRepresentatives()
        sampleCache = [:]
        save()
    }

    private func dropEmptyPeople() {
        for person in (try? modelContext.fetch(FetchDescriptor<Person>())) ?? [] where person.faces.allSatisfy(\.isDeleted) {
            modelContext.delete(person)
        }
    }

    private func refreshRepresentatives() {
        for person in (try? modelContext.fetch(FetchDescriptor<Person>())) ?? [] {
            if !person.faces.contains(where: { $0.id == person.representativeFaceID }) {
                person.representativeFaceID = person.faces.max { $0.quality < $1.quality }?.id
            }
        }
    }

    // MARK: 사용자 보정

    func rename(_ personID: UUID, to name: String) {
        guard let person = person(personID) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        person.name = trimmed.isEmpty ? nil : trimmed
        person.isConfirmed = true
        save()
    }

    /// 사람을 인물 앨범과 잇는다. 한 앨범에는 한 사람만 이어지므로 다른 사람의 같은 연결은 끊는다.
    /// 앨범과 이은 사람은 확인한 사람으로 고정해, 다시 묶어도 사라지거나 바뀌지 않게 한다.
    func link(_ personID: UUID, toAlbum albumID: UUID) {
        guard let person = person(personID) else { return }
        for other in (try? modelContext.fetch(FetchDescriptor<Person>())) ?? [] where other.albumID == albumID && other.id != personID {
            other.albumID = nil
        }
        person.albumID = albumID
        person.isConfirmed = true
        save()
    }

    /// "같은 사람 아님": `source`의 얼굴이 다시는 `target`에 붙지 않게 하고, 같은 사람인지 다시 묻지 않는다.
    func reject(_ sourceID: UUID, notSameAs targetID: UUID) {
        guard sourceID != targetID, let source = person(sourceID) else { return }
        for face in source.faces where !face.excludedPersonIDs.contains(targetID) {
            face.excludedPersonIDs.append(targetID)
        }
        save()
    }

    /// `source`의 얼굴을 모두 `target`으로 옮기고 `source`를 지운다.
    func merge(_ sourceID: UUID, into targetID: UUID) {
        guard sourceID != targetID, let source = person(sourceID), let target = person(targetID) else { return }
        for face in source.faces {
            face.person = target
            face.excludedPersonIDs.removeAll { $0 == targetID }
        }
        if target.name == nil { target.name = source.name }
        if target.albumID == nil { target.albumID = source.albumID }
        target.isHidden = target.isHidden && source.isHidden
        target.isConfirmed = true
        modelContext.delete(source)
        sampleCache = [:]
        save()
    }

    /// 합치기 전 두 사람의 모습. 합치기를 되돌릴 때 떠난 사람은 같은 ID로 다시 만들고,
    /// 남은 사람은 이름·연결·숨김을 합치기 전으로 돌린다.
    struct PersonBackup: Sendable, Equatable {
        struct State: Sendable, Equatable {
            let id: UUID
            let name: String?
            let isHidden: Bool
            let isConfirmed: Bool
            let albumID: UUID?
            let representativeFaceID: UUID?
        }
        let source: State
        let target: State
        /// 떠난 사람의 얼굴과, 그 얼굴이 합치기 전에 갖고 있던 "이 사람 아님" 목록.
        let excludedByFace: [UUID: [UUID]]
    }

    func backup(_ sourceID: UUID, mergingInto targetID: UUID) -> PersonBackup? {
        guard sourceID != targetID, let source = person(sourceID), let target = person(targetID) else { return nil }
        func state(_ p: Person) -> PersonBackup.State {
            .init(id: p.id, name: p.name, isHidden: p.isHidden, isConfirmed: p.isConfirmed,
                  albumID: p.albumID, representativeFaceID: p.representativeFaceID)
        }
        return PersonBackup(source: state(source), target: state(target),
                            excludedByFace: Dictionary(uniqueKeysWithValues: source.faces.map { ($0.id, $0.excludedPersonIDs) }))
    }

    /// 합치기를 되돌린다. 남은 사람에게 붙어 있는 그 얼굴들을 같은 ID의 사람으로 다시 떼어 낸다.
    func restore(_ backup: PersonBackup) {
        guard person(backup.source.id) == nil, let target = person(backup.target.id) else { return }
        let restored = Person(name: backup.source.name)
        restored.id = backup.source.id
        restored.isHidden = backup.source.isHidden
        restored.isConfirmed = backup.source.isConfirmed
        restored.albumID = backup.source.albumID
        restored.representativeFaceID = backup.source.representativeFaceID
        modelContext.insert(restored)
        for face in Array(target.faces) {
            guard let excluded = backup.excludedByFace[face.id] else { continue }
            face.person = restored
            face.excludedPersonIDs = excluded
        }
        target.name = backup.target.name
        target.albumID = backup.target.albumID
        target.isHidden = backup.target.isHidden
        target.isConfirmed = backup.target.isConfirmed
        refreshRepresentatives()
        sampleCache = [:]
        save()
    }

    /// "이 사람 아님" 직전 모습. 실행 취소하면 얼굴을 같은 사람에게 다시 붙이고 표시를 되돌린다.
    /// 마지막 얼굴까지 빼서 사람이 지워졌어도 같은 ID로 다시 만든다.
    struct ExclusionBackup: Sendable, Equatable {
        let person: PersonBackup.State
        /// 뺀 얼굴과, 그 얼굴이 빼기 전에 갖고 있던 "이 사람 아님" 목록.
        let excludedByFace: [UUID: [UUID]]
    }

    /// `exclude`를 부르기 직전에 부른다. 빼려는 얼굴 가운데 그 사람의 것이 없으면 nil.
    func exclusionBackup(faceIDs: Set<UUID>, from personID: UUID) -> ExclusionBackup? {
        guard let person = person(personID) else { return nil }
        let faces = person.faces.filter { faceIDs.contains($0.id) }
        guard !faces.isEmpty else { return nil }
        return ExclusionBackup(
            person: .init(id: person.id, name: person.name, isHidden: person.isHidden, isConfirmed: person.isConfirmed,
                          albumID: person.albumID, representativeFaceID: person.representativeFaceID),
            excludedByFace: Dictionary(uniqueKeysWithValues: faces.map { ($0.id, $0.excludedPersonIDs) })
        )
    }

    /// "이 사람 아님"을 되돌린다. 그 사이 다른 사람에게 묶인 얼굴도 다시 가져온다. 지워진 사진의 얼굴은 건너뛴다.
    func restore(_ backup: ExclusionBackup) {
        let target: Person
        if let existing = person(backup.person.id) {
            target = existing
            target.isConfirmed = backup.person.isConfirmed
        } else {
            target = Person(name: backup.person.name)
            target.id = backup.person.id
            target.isHidden = backup.person.isHidden
            target.isConfirmed = backup.person.isConfirmed
            target.albumID = backup.person.albumID
            target.representativeFaceID = backup.person.representativeFaceID
            modelContext.insert(target)
        }
        let faces = (try? modelContext.fetch(FetchDescriptor<Face>())) ?? []
        for face in faces {
            guard let excluded = backup.excludedByFace[face.id] else { continue }
            face.person = target
            face.excludedPersonIDs = excluded
        }
        save()
        dropEmptyPeople()
        refreshRepresentatives()
        sampleCache = [:]
        save()
    }

    /// "이 사람 아님": 얼굴을 사람에게서 떼고 다시는 그 사람에게 붙지 않게 한다.
    func exclude(faceIDs: Set<UUID>, from personID: UUID) {
        let faces = (try? modelContext.fetch(FetchDescriptor<Face>())) ?? []
        for face in faces where faceIDs.contains(face.id) && face.person?.id == personID {
            face.person = nil
            if !face.excludedPersonIDs.contains(personID) { face.excludedPersonIDs.append(personID) }
        }
        if let person = person(personID) {
            // 남은 얼굴이 이 사람이라는 것은 사용자가 확인한 셈이다.
            person.isConfirmed = true
            if person.faces.isEmpty { modelContext.delete(person) }
        }
        dropEmptyPeople()
        refreshRepresentatives()
        sampleCache = [:]
        save()
    }

    func setHidden(_ personID: UUID, _ hidden: Bool) {
        person(personID)?.isHidden = hidden
        save()
    }
}
