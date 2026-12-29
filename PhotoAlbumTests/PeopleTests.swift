import CoreGraphics
import SwiftData
import XCTest
@testable import PhotoAlbum

/// 사람 묶기·저장소·분석 흐름. 얼굴 찾기와 임베딩은 가짜 부품으로 바꿔 시뮬레이터에서도 돈다.
final class PeopleTests: XCTestCase {
    /// 사람마다 다른 방향의 단위 벡터 근처에 흩뿌린 가짜 임베딩. 같은 사람끼리는 0.3 안, 다른 사람과는 1 이상.
    static func embedding(person: Int, jitter: Int) -> [Float] {
        var v = [Float](repeating: 0, count: 128)
        v[person] = 1
        var rng = SplitMix64(seed: UInt64(person * 1000 + jitter))
        for i in 0..<128 { v[i] += Float(Double(rng.next() % 1000) / 1000 - 0.5) * 0.04 }
        return v
    }

    // MARK: 묶기

    func testAverageLinkageSeparatesPeople() {
        var vectors: [[Float]] = [], truth: [Int] = []
        for person in 0..<5 {
            for j in 0..<8 { vectors.append(Self.embedding(person: person, jitter: j)); truth.append(person) }
        }
        let labels = AverageLinkageClusterer().cluster(vectors)
        let metrics = ClusterMetrics.pairwise(predicted: labels, truth: truth)
        XCTAssertEqual(metrics.precision, 1)
        XCTAssertEqual(metrics.recall, 1)
        // 같은 입력이면 같은 결과.
        XCTAssertEqual(labels, AverageLinkageClusterer().cluster(vectors))
    }

    func testAnchorsKeepLabelsAndForbiddenLabelIsNeverTaken() {
        let vectors = (0..<6).map { Self.embedding(person: 0, jitter: $0) }
        // 0번은 사람 7로 고정, 5번은 사람 7이 될 수 없다.
        let labels = AverageLinkageClusterer().cluster(vectors, anchors: [0: 7], forbidden: [5: [7]])
        XCTAssertEqual(labels[0], 7)
        XCTAssertEqual(labels[1], 7, "고정점 주변의 같은 사람은 그 사람을 따른다")
        XCTAssertNotEqual(labels[5], 7, "'이 사람 아님'으로 뺀 얼굴은 그 사람이 되지 않는다")
    }

    /// 두 사람 사이에 닮은 얼굴 몇 장이 다리를 놓아도 합치지 않는다.
    func testBridgeFacesDoNotChainTwoPeople() {
        let a = (0..<10).map { Self.embedding(person: 0, jitter: $0) }
        let b = (0..<10).map { Self.embedding(person: 1, jitter: $0) }
        // a와 b 가운데를 잇는 얼굴 다섯 장. 이웃끼리는 0.3 안이다.
        let bridge = (1...5).map { step -> [Float] in
            let t = Float(step) / 6
            return zip(a[0], b[0]).map { $0 * (1 - t) + $1 * t }
        }
        let vectors = a + b + bridge
        let average = AverageLinkageClusterer().cluster(vectors)
        XCTAssertNotEqual(average[0], average[10], "평균 연결은 두 사람을 따로 둔다")
    }

    /// 얼굴이 많아 일부만 거리 표로 묶어도, 나머지는 같은 사람에게 붙는다.
    func testFacesBeyondLinkageLimitJoinTheirPerson() {
        var vectors: [[Float]] = [], truth: [Int] = []
        for person in 0..<4 {
            for j in 0..<15 { vectors.append(Self.embedding(person: person, jitter: j)); truth.append(person) }
        }
        // 앞 20장(사람 0·1)만 거리 표에 들어가고, 사람 2·3은 남은 얼굴끼리 다시 묶는다.
        let ordered = AverageLinkageClusterer(linkageLimit: 20).cluster(vectors)
        let metrics = ClusterMetrics.pairwise(predicted: ordered, truth: truth)
        XCTAssertEqual(metrics.precision, 1)
        XCTAssertEqual(metrics.recall, 1)
    }

    // MARK: 같은 사진 속 두 얼굴은 다른 사람

    /// `testThresholdIsConfigurable`처럼 거리를 정확히 아는 얼굴. 0번 축에서 `offset`만큼 떨어진 사람에 작은 흔들림을 더한다.
    private func lookalike(offset: Float, jitter: Int) -> [Float] {
        var v = [Float](repeating: 0, count: 128)
        v[0] = 1
        v[1] = offset
        v[10 + jitter] = 0.05
        return v
    }

    func testFacesInOnePhotoAreNeverTheSamePerson() {
        // 거리 0.4인 닮은 두 아이. 거리만 보면 한 사람이다.
        let faces = (0..<6).map { lookalike(offset: 0, jitter: $0) } + (0..<6).map { lookalike(offset: 0.4, jitter: 6 + $0) }
        XCTAssertEqual(Set(AverageLinkageClusterer().cluster(faces)).count, 1)
        // 0번과 6번이 한 사진에 함께 나왔다. 한 장이면 나머지 얼굴까지 모두 나뉜다.
        var photos = Array(0..<12)
        photos[6] = 0
        let labels = AverageLinkageClusterer().cluster(faces, photos: photos)
        XCTAssertEqual(Set(labels[0..<6]).count, 1)
        XCTAssertEqual(Set(labels[6..<12]).count, 1)
        XCTAssertNotEqual(labels[0], labels[6])
    }

    /// 거울·사진 속 사진·콜라주: 한 사진에 거의 같은 얼굴이 두 번 나오면 규칙을 쓰지 않는다.
    func testMirroredFaceInOnePhotoDoesNotSplitThePerson() {
        let faces = (0..<4).map { lookalike(offset: 0, jitter: $0) } + (0..<4).map { lookalike(offset: 0.15, jitter: 4 + $0) }
        var photos = Array(0..<8)
        photos[4] = 0
        XCTAssertEqual(Set(AverageLinkageClusterer().cluster(faces, photos: photos)).count, 1)
        XCTAssertGreaterThan(Set(AverageLinkageClusterer(samePhotoDuplicateDistance: 0).cluster(faces, photos: photos)).count, 1)
    }

    /// 사용자가 한 사람으로 확정한 얼굴은 같은 사진에 있어도 나누지 않는다. 확정하지 않은 얼굴은 규칙을 따른다.
    func testConfirmedFacesOverrideSamePhotoRule() {
        let faces = [lookalike(offset: 0, jitter: 0), lookalike(offset: 0.4, jitter: 1), lookalike(offset: 0, jitter: 2)]
        XCTAssertEqual(AverageLinkageClusterer().cluster(faces, anchors: [0: 0, 1: 0], photos: [0, 0, 1]), [0, 0, 0])
        let labels = AverageLinkageClusterer().cluster(faces, anchors: [0: 0], photos: [0, 0, 1])
        XCTAssertEqual(labels[0], 0)
        XCTAssertNotEqual(labels[1], 0)
        XCTAssertEqual(labels[2], 0)
    }

    /// 거리 표에 못 든 얼굴도 규칙을 지킨다. 겨루면 가까운 얼굴이 갖는다.
    func testSamePhotoRuleHoldsBeyondLinkageLimit() {
        let faces = (0..<4).map { lookalike(offset: 0, jitter: $0) }
            + [lookalike(offset: 0.38, jitter: 4), lookalike(offset: 0.05, jitter: 5), lookalike(offset: 0.38, jitter: 6)]
        // 4·5번은 한 사진, 6번은 거리 표에 든 0번과 한 사진.
        let labels = AverageLinkageClusterer(linkageLimit: 4).cluster(faces, photos: [0, 1, 2, 3, 4, 4, 0])
        XCTAssertEqual(Set(labels[0..<4]).count, 1)
        XCTAssertEqual(labels[5], labels[0])
        XCTAssertNotEqual(labels[4], labels[0])
        XCTAssertNotEqual(labels[6], labels[0])
        XCTAssertEqual(labels[4], labels[6], "남은 얼굴끼리는 다시 묶인다")
    }

    func testAssignGivesEachPersonAtMostOneFacePerPhoto() {
        let people = [(id: "a", members: (0..<3).map { lookalike(offset: 0, jitter: $0) })]
        let clusterer = AverageLinkageClusterer()
        XCTAssertEqual(clusterer.assign([lookalike(offset: 0.38, jitter: 5), lookalike(offset: 0.05, jitter: 6)], among: people), [nil, "a"])
        // 거울 속 같은 얼굴은 둘 다 붙는다.
        XCTAssertEqual(clusterer.assign([lookalike(offset: 0, jitter: 5), lookalike(offset: 0.1, jitter: 6)], among: people), ["a", "a"])
        // 다음으로 가까운 사람이 있으면 그 사람에게 간다.
        let two = people + [(id: "b", members: [lookalike(offset: 0.6, jitter: 9)])]
        XCTAssertEqual(clusterer.assign([lookalike(offset: 0.28, jitter: 5), lookalike(offset: 0, jitter: 6)], among: two), ["b", "a"])
    }

    func testThresholdIsConfigurable() {
        let a = Self.embedding(person: 0, jitter: 0)
        var b = a
        b[1] += 0.5 // 거리 0.5
        XCTAssertEqual(Set(AverageLinkageClusterer(threshold: 0.6).cluster([a, b])).count, 1)
        XCTAssertEqual(Set(AverageLinkageClusterer(threshold: 0.4).cluster([a, b])).count, 2)
    }

    // MARK: 저장소

    /// 테스트가 끝난 뒤에도 쓰일 수 있는 저장소. XCTest는 실행이 끝날 때까지 테스트 객체를 들고 있다.
    private var keepAlive: [AnyObject] = []

    private func makeStore() throws -> (FaceStore, ModelContainer) {
        let container = try FaceStoreContainer.make(inMemory: true)
        return (FaceStore(modelContainer: container), container)
    }

    private func add(_ store: FaceStore, person: Int, count: Int, prefix: String) async {
        for j in 0..<count {
            await store.add(assetID: "\(prefix)-\(j)", faces: [(CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.2), Self.embedding(person: person, jitter: j), 0.5)],
                            clusterer: AverageLinkageClusterer())
        }
        await store.save()
    }

    @MainActor
    private func people(_ container: ModelContainer) -> [Person] {
        let context = ModelContext(container)
        return ((try? context.fetch(FetchDescriptor<Person>())) ?? []).sorted { $0.faces.count > $1.faces.count }
    }

    // MARK: 인물 앨범 연결

    @MainActor
    func testLinkKeepsOneAlbumPerPersonAndSurvivesReclusterAndMerge() async throws {
        let (store, container) = try makeStore()
        await add(store, person: 0, count: 5, prefix: "a")
        await add(store, person: 1, count: 4, prefix: "b")
        await store.recluster(using: AverageLinkageClusterer())
        let found = people(container)
        let (a, b) = (found[0].id, found[1].id)
        let album = UUID()

        await store.link(a, toAlbum: album)
        await store.link(b, toAlbum: album)
        var byID = Dictionary(uniqueKeysWithValues: people(container).map { ($0.id, $0) })
        XCTAssertNil(byID[a]?.albumID, "한 앨범에는 한 사람만 잇는다")
        XCTAssertEqual(byID[b]?.albumID, album)
        XCTAssertTrue(byID[b]?.isConfirmed ?? false, "앨범과 이은 사람은 고정한다")

        await store.recluster(using: AverageLinkageClusterer())
        byID = Dictionary(uniqueKeysWithValues: people(container).map { ($0.id, $0) })
        XCTAssertEqual(byID[b]?.albumID, album, "다시 묶어도 연결이 남는다")

        // 이어진 사람을 합치면 남는 사람이 연결을 이어받는다.
        await store.merge(b, into: a)
        XCTAssertEqual(people(container).first { $0.id == a }?.albumID, album)
    }

    @MainActor
    func testUndoSamePersonSplitsThemBackExactly() async throws {
        let (store, container) = try makeStore()
        await add(store, person: 0, count: 5, prefix: "a")
        await add(store, person: 1, count: 4, prefix: "b")
        await store.recluster(using: AverageLinkageClusterer())
        let found = people(container)
        let (a, b) = (found[0].id, found[1].id)
        let bFaces = Set(found[1].faces.map(\.id))
        let album = UUID()
        await store.rename(b, to: "하온")
        await store.link(b, toAlbum: album)
        await store.reject(b, notSameAs: a) // 한 번 "다른 사람"이라 했다가 합친 경우

        let saved = await store.backup(b, mergingInto: a)
        let backup = try XCTUnwrap(saved)
        await store.merge(b, into: a)
        XCTAssertEqual(people(container).count, 1)
        XCTAssertEqual(people(container)[0].albumID, album, "합치면 남는 사람이 연결을 이어받는다")

        await store.restore(backup)
        let byID = Dictionary(uniqueKeysWithValues: people(container).map { ($0.id, $0) })
        XCTAssertEqual(byID.count, 2)
        XCTAssertEqual(Set(byID[b]?.faces.map(\.id) ?? []), bFaces, "같은 얼굴이 같은 ID의 사람으로 돌아온다")
        XCTAssertEqual(byID[b]?.name, "하온")
        XCTAssertEqual(byID[b]?.albumID, album)
        XCTAssertNil(byID[a]?.albumID, "남은 사람은 합치기 전처럼 연결이 없다")
        XCTAssertNil(byID[a]?.name)
        XCTAssertEqual(byID[a]?.faces.count, 5)
        XCTAssertTrue(byID[b]?.faces.allSatisfy { $0.excludedPersonIDs.contains(a) } ?? false, "\"다른 사람\" 표시도 돌아온다")

        // 이미 되돌렸으면 다시 되돌려도 아무 일도 없다.
        await store.restore(backup)
        XCTAssertEqual(people(container).count, 2)
    }

    @MainActor
    func testRejectMarksFacesSoTheyNeverJoinThatPerson() async throws {
        let (store, container) = try makeStore()
        await add(store, person: 0, count: 5, prefix: "a")
        await add(store, person: 1, count: 4, prefix: "b")
        await store.recluster(using: AverageLinkageClusterer())
        let found = people(container)
        await store.reject(found[1].id, notSameAs: found[0].id)
        let faces = people(container).first { $0.id == found[1].id }?.faces ?? []
        XCTAssertFalse(faces.isEmpty)
        XCTAssertTrue(faces.allSatisfy { $0.excludedPersonIDs.contains(found[0].id) })
    }

    @MainActor
    func testReclusterMakesPeopleAndNewFacesJoinIncrementally() async throws {
        let (store, container) = try makeStore()
        await add(store, person: 0, count: 5, prefix: "a")
        await add(store, person: 1, count: 3, prefix: "b")
        await add(store, person: 2, count: 1, prefix: "c") // 한 장뿐이라 사람으로 만들지 않는다
        await store.recluster(using: AverageLinkageClusterer())
        var found = people(container)
        XCTAssertEqual(found.map(\.faces.count), [5, 3])
        XCTAssertEqual(found[0].assetIDs.count, 5)
        XCTAssertNotNil(found[0].representativeFace)

        // 새 사진은 다시 묶지 않아도 가장 가까운 사람에게 바로 붙는다.
        await add(store, person: 1, count: 2, prefix: "b2")
        found = people(container)
        XCTAssertEqual(found.map(\.faces.count).sorted(), [5, 5])
        let unassigned = await store.unassignedCount()
        XCTAssertEqual(unassigned, 1)
    }

    /// 닮은 두 아이가 한 사진에 나오면, 바로 붙일 때도 다시 묶을 때도 한 사람이 되지 않는다. 합치면 그 뜻을 따른다.
    @MainActor
    func testSiblingsInOnePhotoStayTwoPeopleUntilMerged() async throws {
        let (store, container) = try makeStore()
        let box = CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.2)
        for j in 0..<5 {
            await store.add(assetID: "both-\(j)", faces: [(box, lookalike(offset: 0, jitter: j), 0.5), (box, lookalike(offset: 0.4, jitter: 10 + j), 0.5)],
                            clusterer: AverageLinkageClusterer())
        }
        await store.recluster(using: AverageLinkageClusterer())
        XCTAssertEqual(people(container).map(\.faces.count), [5, 5])
        await store.add(assetID: "new", faces: [(box, lookalike(offset: 0, jitter: 20), 0.5), (box, lookalike(offset: 0.4, jitter: 21), 0.5)],
                        clusterer: AverageLinkageClusterer())
        await store.save()
        let found = people(container)
        XCTAssertEqual(found.map(\.faces.count), [6, 6])
        XCTAssertTrue(found.allSatisfy { $0.assetIDs.count == 6 }, "사진마다 한 얼굴씩")

        await store.merge(found[1].id, into: found[0].id)
        await store.recluster(using: AverageLinkageClusterer())
        XCTAssertEqual(people(container).map(\.faces.count), [12], "사용자가 합친 사람은 다시 나누지 않는다")
    }

    @MainActor
    func testNameSurvivesReclusterAndMergeAndExclude() async throws {
        let (store, container) = try makeStore()
        await add(store, person: 0, count: 4, prefix: "a")
        await add(store, person: 1, count: 4, prefix: "b")
        await store.recluster(using: AverageLinkageClusterer())
        var found = people(container)
        let first = found[0].id, second = found[1].id

        await store.rename(first, to: "  서윤  ")
        await store.recluster(using: AverageLinkageClusterer())
        found = people(container)
        XCTAssertEqual(found.first { $0.id == first }?.name, "서윤", "이름 붙인 사람은 다시 묶어도 그대로")
        XCTAssertTrue(found.first { $0.id == first }?.isConfirmed ?? false)

        // 두 사람 합치기.
        await store.merge(second, into: first)
        found = people(container)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found[0].faces.count, 8)

        // 이 사람 아님: 뺀 얼굴은 다시 묶어도 그 사람에게 돌아오지 않는다.
        let wrong = Set(found[0].faces.prefix(2).map(\.id))
        await store.exclude(faceIDs: wrong, from: first)
        await store.recluster(using: AverageLinkageClusterer())
        found = people(container)
        let person = try XCTUnwrap(found.first { $0.id == first })
        XCTAssertTrue(person.faces.allSatisfy { !wrong.contains($0.id) })
        XCTAssertEqual(person.faces.count, 6)
    }

    @MainActor
    func testExcludeCanBeUndone() async throws {
        let (store, container) = try makeStore()
        await add(store, person: 0, count: 5, prefix: "a")
        await store.recluster(using: AverageLinkageClusterer())
        let personID = try XCTUnwrap(people(container).first?.id)
        await store.rename(personID, to: "서윤")
        let wrong = Set(try XCTUnwrap(people(container).first).faces.prefix(2).map(\.id))

        let saved = await store.exclusionBackup(faceIDs: wrong, from: personID)
        let backup = try XCTUnwrap(saved)
        await store.exclude(faceIDs: wrong, from: personID)
        XCTAssertEqual(people(container).first { $0.id == personID }?.faces.count, 3)

        await store.restore(backup)
        let restored = try XCTUnwrap(people(container).first { $0.id == personID })
        XCTAssertEqual(restored.faces.count, 5, "뺀 얼굴이 같은 사람에게 돌아온다")
        XCTAssertEqual(restored.name, "서윤")
        XCTAssertTrue(restored.faces.allSatisfy { !$0.excludedPersonIDs.contains(personID) }, "\"이 사람 아님\" 표시도 지운다")
    }

    @MainActor
    func testExcludingEveryFaceCanBeUndoneWithSameID() async throws {
        let (store, container) = try makeStore()
        await add(store, person: 0, count: 3, prefix: "a")
        await store.recluster(using: AverageLinkageClusterer())
        let personID = try XCTUnwrap(people(container).first?.id)
        let all = Set(try XCTUnwrap(people(container).first).faces.map(\.id))

        let saved = await store.exclusionBackup(faceIDs: all, from: personID)
        let backup = try XCTUnwrap(saved)
        await store.exclude(faceIDs: all, from: personID)
        XCTAssertNil(people(container).first { $0.id == personID }, "얼굴이 모두 빠지면 사람이 지워진다")

        await store.restore(backup)
        XCTAssertEqual(people(container).first { $0.id == personID }?.faces.count, 3, "같은 ID로 다시 만든다")
    }

    @MainActor
    func testHideAndRemoveDeletedPhotos() async throws {
        let (store, container) = try makeStore()
        await add(store, person: 0, count: 3, prefix: "a")
        await store.recluster(using: AverageLinkageClusterer())
        let id = try XCTUnwrap(people(container).first?.id)
        await store.setHidden(id, true)
        XCTAssertTrue(people(container).first?.isHidden ?? false)

        await store.remove(assetIDs: ["a-0", "a-1", "a-2"])
        XCTAssertTrue(people(container).isEmpty, "사진이 모두 지워지면 사람도 사라진다")
        let indexed = await store.indexedAssetIDs()
        XCTAssertTrue(indexed.isEmpty)
    }

    // MARK: 분석 흐름

    private struct FakeSource: FacePhotoSource {
        let ids: [String]
        func assetIDs() -> [String] { ids }
        func image(for assetID: String, allowNetwork: Bool) -> CGImage? {
            // 사진 ID를 1x1 이미지의 빨강 값에 담는다. 가짜 검출기가 다시 읽는다.
            var pixel: [UInt8] = [UInt8(ids.firstIndex(of: assetID) ?? 0), 0, 0, 255]
            return RGBImage(width: 1, height: 1, pixels: pixel).cgImage()
                ?? { pixel.removeAll(); return nil }()
        }
    }

    /// 사진 번호를 보고 "사람 = 번호 % 3" 얼굴 하나를 내준다.
    private struct FakeDetector: FaceDetecting {
        func detect(in image: CGImage) throws -> [DetectedFace] {
            [DetectedFace(box: CGRect(x: 0, y: 0, width: 1, height: 1), landmarks: FaceGeometry.chipPoints(), quality: 0.9)]
        }
    }

    private struct FakeAligner: FaceAligning {
        func chip(from image: RGBImage, landmarks: [CGPoint]) -> RGBImage? { image }
    }

    private struct FakeEmbedder: FaceEmbedder {
        func embeddings(for chips: [RGBImage]) throws -> [[Float]] {
            chips.map { chip in
                let index = Int(chip.pixels[0])
                return PeopleTests.embedding(person: index % 3, jitter: index)
            }
        }
    }

    /// "누구예요?"에 이름을 적으면 사람 이름, 인물 앨범, 둘의 연결이 한꺼번에 생긴다.
    @MainActor
    func testNamingNewPersonCreatesAlbumNameAndLink() async throws {
        let (store, faces) = try makeStore()
        await add(store, person: 0, count: 4, prefix: "a")
        await store.recluster(using: AverageLinkageClusterer())
        PeopleIndexer.shared.configure(container: faces, source: FakeSource(ids: []),
                                       pipeline: FacePipeline(detector: FakeDetector(), aligner: FakeAligner(), embedder: FakeEmbedder()))
        let person = try XCTUnwrap(people(faces).first)
        let albums = try ModelContainer(for: Album.self, Photo.self, AlbumPhoto.self,
                                        configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        // apply가 띄운 사진 정보 새로 고침이 테스트가 끝난 뒤 이 저장소를 만지므로 살려 둔다.
        keepAlive.append(albums)
        let snapshot = PersonSnapshot(id: person.id, name: nil, isHidden: false, assetIDs: person.assetIDs)
        var thresholds = AutoClassifier.Thresholds()
        thresholds.personMinimum = 1
        let ask = try XCTUnwrap(AutoClassifier.people([snapshot], photos: [], albums: [], thresholds: thresholds).first)
        XCTAssertTrue(ask.asksWho)

        let model = AutoClassifyModel(defaults: UserDefaults(suiteName: "naming-\(UUID())")!)
        let applied = await model.apply(ask, title: "하온", assetIDs: ask.assetIDs, context: albums.mainContext)
        let album = try XCTUnwrap(applied)

        XCTAssertEqual(album.title, "하온")
        XCTAssertEqual(album.kind, .person)
        XCTAssertEqual(album.links.count, 4)
        let named = try XCTUnwrap(people(faces).first { $0.id == person.id })
        XCTAssertEqual(named.name, "하온")
        XCTAssertEqual(named.albumID, album.id)
    }

    // MARK: 앨범에서 뺀 사진

    /// 새 앨범을 만들 때 선택을 푼 사진과 앨범에서 뺀 사진은, 다시 묶은 뒤에도 그 앨범에 제안하지 않는다. 새로 찾은 사진은 제안한다.
    @MainActor
    func testUncheckedAndRemovedPhotosAreNotSuggestedAgainAfterRecluster() async throws {
        let (first, faces) = try makeStore()
        await add(first, person: 0, count: 5, prefix: "a")
        await first.recluster(using: AverageLinkageClusterer())
        PeopleIndexer.shared.configure(container: faces, source: FakeSource(ids: []),
                                       pipeline: FacePipeline(detector: FakeDetector(), aligner: FakeAligner(), embedder: FakeEmbedder()))
        let person = try XCTUnwrap(people(faces).first)
        let albums = try ModelContainer(for: Album.self, Photo.self, AlbumPhoto.self,
                                        configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        keepAlive.append(albums)
        var thresholds = AutoClassifier.Thresholds()
        thresholds.personMinimum = 1
        let snapshot = PersonSnapshot(id: person.id, name: nil, isHidden: false, assetIDs: person.assetIDs)
        let ask = try XCTUnwrap(AutoClassifier.people([snapshot], photos: [], albums: [], thresholds: thresholds).first)

        let defaults = UserDefaults(suiteName: "rejected-\(UUID())")!
        let rejections = AlbumRejections(defaults: defaults)
        let applied = await AutoClassifyModel(defaults: defaults)
            .apply(ask, title: "하온", assetIDs: ask.assetIDs.filter { $0 != "a-4" }, context: albums.mainContext)
        let album = try XCTUnwrap(applied)
        XCTAssertEqual(album.links.count, 4)
        let albumStore = AlbumStore(context: albums.mainContext, rejections: rejections)
        XCTAssertEqual(albumStore.remove(assetIDs: ["a-0"], from: album).count, 1)
        XCTAssertEqual(rejections.assetIDs(for: album.id), ["a-0", "a-4"])

        // 연결은 인덱서의 저장소가 저장했으므로 새 문맥에서 다시 묶는다.
        let store = FaceStore(modelContainer: faces)
        await store.recluster(using: AverageLinkageClusterer())
        XCTAssertEqual(people(faces).first?.faces.count, 5, "얼굴은 여전히 그 사람의 것이다")
        let (again, _, _) = await AutoClassifyModel.compute(container: albums, people: faces, dismissed: [], dismissedPersonPhotos: [:],
                                                         rejections: rejections, thresholds: thresholds)
        XCTAssertTrue(again.isEmpty, "뺀 사진과 선택을 푼 사진을 다시 묻지 않는다")

        await add(store, person: 0, count: 1, prefix: "new")
        await store.recluster(using: AverageLinkageClusterer())
        let (fill, _, _) = await AutoClassifyModel.compute(container: albums, people: faces, dismissed: [], dismissedPersonPhotos: [:],
                                                        rejections: rejections, thresholds: thresholds)
        XCTAssertEqual(fill.map(\.assetIDs), [["new-0"]], "새로 찾은 사진만 묻는다")
        XCTAssertEqual(fill.first?.targetAlbumID, album.id)
    }

    /// "이 사람 아님"으로 뺀 사진을 앨범에서도 빼면 다시 묶은 뒤에도 돌아오지 않고, 실행 취소하면 얼굴과 앨범이 모두 돌아온다.
    @MainActor
    func testExcludedPhotosLeaveAlbumStayOutAfterReclusterAndCanBeUndone() async throws {
        let (store, faces) = try makeStore()
        await add(store, person: 0, count: 5, prefix: "a")
        await store.recluster(using: AverageLinkageClusterer())
        let person = try XCTUnwrap(people(faces).first)
        let albums = try ModelContainer(for: Album.self, Photo.self, AlbumPhoto.self,
                                        configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        keepAlive.append(albums)
        let rejections = AlbumRejections(defaults: UserDefaults(suiteName: "excluded-\(UUID())")!)
        let albumStore = AlbumStore(context: albums.mainContext, rejections: rejections)
        let album = albumStore.createAlbum(title: "하온", kind: .person)
        let order = (0..<5).map { "a-\($0)" }
        albumStore.add(ids: order, to: album)
        await store.link(person.id, toAlbum: album.id)

        let wrong: Set<String> = ["a-0", "a-1"]
        let wrongFaces = Set(person.faces.filter { wrong.contains($0.assetLocalIdentifier) }.map(\.id))
        let saved = await store.exclusionBackup(faceIDs: wrongFaces, from: person.id)
        let backup = try XCTUnwrap(saved)
        await store.exclude(faceIDs: wrongFaces, from: person.id)
        XCTAssertEqual(albumStore.links(to: wrong, in: album).count, 2, "앨범에 남아 있으니 물어야 한다")
        let removed = albumStore.remove(assetIDs: wrong, from: album)

        await store.recluster(using: AverageLinkageClusterer())
        XCTAssertEqual(people(faces).first { $0.id == person.id }?.faces.count, 3)
        XCTAssertEqual(album.orderedLinks.compactMap { $0.photo?.assetIdentifier }, ["a-2", "a-3", "a-4"])
        let (found, _, _) = await AutoClassifyModel.compute(container: albums, people: faces, dismissed: [], dismissedPersonPhotos: [:],
                                                         rejections: rejections, thresholds: .init())
        XCTAssertTrue(found.isEmpty)

        albumStore.restore(removed, to: album)
        await store.restore(backup)
        XCTAssertEqual(album.orderedLinks.compactMap { $0.photo?.assetIdentifier }, order)
        XCTAssertEqual(people(faces).first { $0.id == person.id }?.faces.count, 5)
        XCTAssertTrue(rejections.assetIDs(for: album.id).isEmpty)
    }

    /// 무료는 인물 앨범과 한 사람만 잇는다. 이미 이어진 사람은 다른 앨범으로 옮겨 이을 수 있다.
    @MainActor
    func testFreeUsersLinkOnlyOnePerson() async throws {
        try XCTSkipIf(ProStore.shared.isPro, "Pro로 켜진 기기에서는 한도가 없다")
        let (store, faces) = try makeStore()
        await add(store, person: 0, count: 4, prefix: "a")
        await add(store, person: 1, count: 4, prefix: "b")
        await store.recluster(using: AverageLinkageClusterer())
        PeopleIndexer.shared.configure(container: faces, source: FakeSource(ids: []),
                                       pipeline: FacePipeline(detector: FakeDetector(), aligner: FakeAligner(), embedder: FakeEmbedder()))
        let found = people(faces)
        let (first, second) = (found[0].id, found[1].id)

        let linkedFirst = await PeopleIndexer.shared.link(first, toAlbum: UUID())
        XCTAssertTrue(linkedFirst)
        XCTAssertFalse(PeopleIndexer.shared.canLink(second))
        let linkedSecond = await PeopleIndexer.shared.link(second, toAlbum: UUID())
        XCTAssertFalse(linkedSecond, "두 번째 사람은 잇지 않는다")
        XCTAssertNil(people(faces).first { $0.id == second }?.albumID)
        XCTAssertTrue(PeopleIndexer.shared.canLink(first), "이미 이어진 사람은 된다")
    }

    /// 무료 사용자가 인물 앨범을 지우면 그 자리가 돌아온다. 다른 사람으로 다시 만들 수 있다.
    @MainActor
    func testDeletingPersonAlbumFreesTheFreeSlot() async throws {
        try XCTSkipIf(ProStore.shared.isPro, "Pro로 켜진 기기에서는 한도가 없다")
        let (store, faces) = try makeStore()
        await add(store, person: 0, count: 4, prefix: "a")
        await add(store, person: 1, count: 4, prefix: "b")
        await store.recluster(using: AverageLinkageClusterer())
        let indexer = PeopleIndexer.shared
        indexer.configure(container: faces, source: FakeSource(ids: []),
                          pipeline: FacePipeline(detector: FakeDetector(), aligner: FakeAligner(), embedder: FakeEmbedder()))
        let albums = try ModelContainer(for: Album.self, Photo.self, AlbumPhoto.self,
                                        configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        keepAlive.append(albums)
        indexer.albumContainer = albums
        defer { indexer.albumContainer = nil }
        let found = people(faces)
        let (first, second) = (found[0].id, found[1].id)
        let albumStore = AlbumStore(context: albums.mainContext)
        let album = albumStore.createAlbum(title: "하온", kind: .person)

        let linked = await indexer.link(first, toAlbum: album.id)
        XCTAssertTrue(linked)
        XCTAssertFalse(indexer.canLink(second))
        XCTAssertEqual(indexer.linkedAlbumIDs(), [album.id])

        albumStore.delete(album)
        XCTAssertTrue(indexer.canLink(second), "지운 앨범의 사람은 무료 한 자리를 차지하지 않는다")
        XCTAssertTrue(indexer.linkedAlbumIDs().isEmpty)
    }

    /// "누구예요?"에 이미 있는 인물 앨범과 같은 이름을 적으면 새 앨범을 만들지 않고 그 사람과 합쳐 채운다.
    @MainActor
    func testNamingWithExistingNameMergesIntoThatPerson() async throws {
        let (store, faces) = try makeStore()
        await add(store, person: 0, count: 4, prefix: "a")
        await add(store, person: 1, count: 4, prefix: "b")
        await store.recluster(using: AverageLinkageClusterer())
        let indexer = PeopleIndexer.shared
        indexer.configure(container: faces, source: FakeSource(ids: []),
                          pipeline: FacePipeline(detector: FakeDetector(), aligner: FakeAligner(), embedder: FakeEmbedder()))
        let albums = try ModelContainer(for: Album.self, Photo.self, AlbumPhoto.self,
                                        configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        keepAlive.append(albums)
        indexer.albumContainer = albums
        defer { indexer.albumContainer = nil }
        let found = people(faces)
        let (haon, split) = (found[0], found[1])
        let albumStore = AlbumStore(context: albums.mainContext)
        let album = albumStore.createAlbum(title: "하온", kind: .person)
        albumStore.add(ids: haon.assetIDs, to: album)
        await store.link(haon.id, toAlbum: album.id)

        let snapshot = PersonSnapshot(id: split.id, name: nil, isHidden: false, assetIDs: split.assetIDs)
        var thresholds = AutoClassifier.Thresholds()
        thresholds.personMinimum = 1
        let ask = try XCTUnwrap(AutoClassifier.people([snapshot], photos: [], albums: [], thresholds: thresholds).first)
        let model = AutoClassifyModel(defaults: UserDefaults(suiteName: "same-name-\(UUID())")!)
        let applied = await model.apply(ask, title: "하온", assetIDs: ask.assetIDs, context: albums.mainContext)

        XCTAssertEqual(applied?.id, album.id, "같은 이름의 앨범을 하나 더 만들지 않는다")
        XCTAssertEqual(try albums.mainContext.fetchCount(FetchDescriptor<Album>()), 1)
        XCTAssertEqual(album.links.count, 8, "두 묶음의 사진이 한 앨범에")
        let remaining = people(faces)
        XCTAssertEqual(remaining.count, 1, "두 묶음이 한 사람으로 합쳐진다")
        XCTAssertEqual(remaining.first?.id, haon.id)
        XCTAssertEqual(remaining.first?.albumID, album.id)
    }

    func testIndexingResumesWithoutRedoingPhotosAndDropsDeletedOnes() async throws {
        let (store, container) = try makeStore()
        let pipeline = FacePipeline(detector: FakeDetector(), aligner: FakeAligner(), embedder: FakeEmbedder())
        let ids = (0..<30).map { "photo-\($0)" }

        // 첫 실행: 사진 30장, 사람 3명.
        await PeopleIndexer.run(store: store, source: FakeSource(ids: ids), pipeline: pipeline, clusterer: AverageLinkageClusterer(),
                                reclusterEvery: 10, allowNetwork: false) { _, _ in }
        var indexed = await store.indexedAssetIDs()
        XCTAssertEqual(indexed.count, 30)
        let counts = await MainActor.run { people(container).map(\.faces.count) }
        XCTAssertEqual(counts, [10, 10, 10])

        // 다시 돌리면 볼 사진이 없다(진행 0/0).
        let seen = ProgressBox()
        await PeopleIndexer.run(store: store, source: FakeSource(ids: ids), pipeline: pipeline, clusterer: AverageLinkageClusterer(),
                                reclusterEvery: 10, allowNetwork: false) { done, total in await seen.record(done, total) }
        let first = await seen.values.first
        XCTAssertEqual(first?.1, 0)

        // 사진 3장이 지워지고 2장이 늘면 그만큼만 바뀐다.
        let changed = Array(ids.dropFirst(3)) + ["photo-new-0", "photo-new-1"]
        let seen2 = ProgressBox()
        await PeopleIndexer.run(store: store, source: FakeSource(ids: changed), pipeline: pipeline, clusterer: AverageLinkageClusterer(),
                                reclusterEvery: 10, allowNetwork: false) { done, total in await seen2.record(done, total) }
        let total = await seen2.values.first?.1
        XCTAssertEqual(total, 2, "새 사진 2장만 본다")
        indexed = await store.indexedAssetIDs()
        XCTAssertEqual(indexed, Set(changed))
    }

    func testCancelledIndexingResumesWhereItStopped() async throws {
        let (store, _) = try makeStore()
        let pipeline = FacePipeline(detector: FakeDetector(), aligner: FakeAligner(), embedder: FakeEmbedder())
        let ids = (0..<60).map { "photo-\($0)" }
        let task = Task {
            await PeopleIndexer.run(store: store, source: FakeSource(ids: ids), pipeline: pipeline, clusterer: AverageLinkageClusterer(),
                                    reclusterEvery: 1000, allowNetwork: false, batch: 10) { done, _ in
                if done >= 20 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        _ = await task.value
        let partial = await store.indexedAssetIDs().count
        XCTAssertGreaterThanOrEqual(partial, 20)
        XCTAssertLessThan(partial, 60, "멈춘 곳까지만 기록한다")

        let seen = ProgressBox()
        await PeopleIndexer.run(store: store, source: FakeSource(ids: ids), pipeline: pipeline, clusterer: AverageLinkageClusterer(),
                                reclusterEvery: 1000, allowNetwork: false) { done, total in await seen.record(done, total) }
        let total = await seen.values.first?.1
        XCTAssertEqual(total, 60 - partial, "남은 사진만 이어서 본다")
        let all = await store.indexedAssetIDs().count
        XCTAssertEqual(all, 60)
    }

    /// 사진마다 다른 사람(번호 = 사람). 재묶음 뒤에도 사람에 붙지 않는 "한 번만 나온 얼굴"만 쌓인다.
    private struct LoneEmbedder: FaceEmbedder {
        func embeddings(for chips: [RGBImage]) throws -> [[Float]] {
            chips.map { chip in PeopleTests.embedding(person: Int(chip.pixels[0]), jitter: 0) }
        }
    }

    /// 한 번만 나온 얼굴이 많아도 배치마다 전체를 다시 묶지 않는다. 새로 생긴 미배정 얼굴이 기준만큼 쌓일 때만 묶는다.
    func testLoneFacesDoNotTriggerReclusterEveryBatch() async throws {
        let (store, _) = try makeStore()
        let pipeline = FacePipeline(detector: FakeDetector(), aligner: FakeAligner(), embedder: LoneEmbedder())
        let ids = (0..<120).map { "photo-\($0)" }
        let complete = await PeopleIndexer.run(store: store, source: FakeSource(ids: ids), pipeline: pipeline,
                                               clusterer: AverageLinkageClusterer(), reclusterEvery: 30, allowNetwork: false,
                                               batch: 10) { _, _ in }
        XCTAssertTrue(complete)
        let count = await store.reclusterCount
        // 30개마다 한 번(4번) + 끝날 때 한 번. 남은 수를 세던 때는 세 번째 배치부터 배치마다 묶어 11번이었다.
        XCTAssertLessThanOrEqual(count, 5, "재묶음 \(count)번")
    }

    /// 멈춘 작업은 무거운 마지막 재묶음 없이 바로 끝나고, 끝나지 않았다고 알린다.
    func testCancelledIndexingSkipsFinalRecluster() async throws {
        let (store, _) = try makeStore()
        let pipeline = FacePipeline(detector: FakeDetector(), aligner: FakeAligner(), embedder: FakeEmbedder())
        let ids = (0..<40).map { "photo-\($0)" }
        let task = Task {
            await PeopleIndexer.run(store: store, source: FakeSource(ids: ids), pipeline: pipeline, clusterer: AverageLinkageClusterer(),
                                    reclusterEvery: 1000, allowNetwork: false, batch: 10) { done, _ in
                if done >= 10 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }
        let complete = await task.value
        XCTAssertFalse(complete)
        let count = await store.reclusterCount
        XCTAssertEqual(count, 0, "멈추면 재묶음을 건너뛴다")
    }

    /// 같은 사진을 두 번 넣으려 하면(멈춘 작업과 새 작업이 겹칠 때) 얼굴이 두 번 들어가지 않는다.
    func testSamePhotoIsNotAddedTwice() async throws {
        let (store, container) = try makeStore()
        let face = (CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.2), Self.embedding(person: 0, jitter: 0), Float(0.5))
        let first = await store.add(assetID: "a", faces: [face], clusterer: AverageLinkageClusterer())
        await store.save()
        let second = await store.add(assetID: "a", faces: [face, face], clusterer: AverageLinkageClusterer())
        await store.save()
        XCTAssertEqual(first, 0)
        XCTAssertEqual(second, 0)
        let faces = try ModelContext(container).fetchCount(FetchDescriptor<Face>())
        XCTAssertEqual(faces, 1)
    }

    /// 사진을 하나씩 천천히 내주는 보관함. 작업을 멈췄다 다시 시작하는 사이를 재현한다.
    private struct SlowSource: FacePhotoSource {
        let ids: [String]
        func assetIDs() -> [String] { ids }
        func image(for assetID: String, allowNetwork: Bool) -> CGImage? {
            Thread.sleep(forTimeInterval: 0.03)
            return FakeSource(ids: ids).image(for: assetID, allowNetwork: allowNetwork)
        }
    }

    /// 멈춘 작업이 늦게 끝나도 새로 시작한 작업의 핸들을 지우지 않고, 얼굴이 두 번 들어가지 않는다.
    @MainActor
    func testRestartDoesNotLetOldTaskClobberNewOne() async throws {
        let (_, container) = try makeStore()
        let ids = (0..<30).map { "photo-\($0)" }
        let indexer = PeopleIndexer.shared
        indexer.configure(container: container, source: SlowSource(ids: ids),
                          pipeline: FacePipeline(detector: FakeDetector(), aligner: FakeAligner(), embedder: FakeEmbedder()))
        defer { indexer.stop() }
        indexer.start()
        try await Task.sleep(for: .milliseconds(400))
        indexer.stop()
        indexer.start()
        // 앞 작업은 보던 사진 한 장을 마치고 끝난다. 그 뒤에도 새 작업은 돌고 있어야 한다.
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(indexer.isIndexing, "앞 작업이 끝나며 새 작업의 핸들을 지우면 안 된다")
        await indexer.wait()
        let context = ModelContext(container)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<IndexedAsset>()), 30)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Face>()), 30, "사진마다 얼굴 하나씩만")
        XCTAssertTrue(indexer.lastRunComplete)
    }

    /// 백그라운드 작업 ID는 번들 ID에서 만들고, Info.plist에 허락된 ID와 같아야 한다(다르면 등록할 때 앱이 죽는다).
    func testBackgroundTaskIDIsPermittedInInfoPlist() throws {
        let permitted = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String])
        XCTAssertTrue(permitted.contains(PeopleIndexer.backgroundTaskID), "\(permitted) / \(PeopleIndexer.backgroundTaskID)")
        XCTAssertEqual(PeopleIndexer.backgroundTaskID, (Bundle.main.bundleIdentifier ?? "") + ".people-index")
    }

    /// 얼굴 저장소 폴더는 iCloud·컴퓨터 백업에서 빠진다(얼굴 특징값을 기기 밖으로 내보내지 않는다).
    func testFaceStoreFolderIsExcludedFromBackup() throws {
        try FaceStoreContainer.prepareFolder()
        let values = try FaceStoreContainer.folder.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true)
        XCTAssertEqual(FaceStoreContainer.url.deletingLastPathComponent().standardizedFileURL, FaceStoreContainer.folder.standardizedFileURL)
    }

    /// 일부 사진은 못 불러오고(iCloud에만 있음) 일부는 임베딩이 망가지는(백그라운드 GPU) 경우.
    private struct FlakySource: FacePhotoSource {
        let ids: [String]
        let missing: Set<String>
        func assetIDs() -> [String] { ids }
        func image(for assetID: String, allowNetwork: Bool) -> CGImage? {
            missing.contains(assetID) ? nil : FakeSource(ids: ids).image(for: assetID, allowNetwork: allowNetwork)
        }
    }

    private struct BrokenEmbedder: FaceEmbedder {
        func embeddings(for chips: [RGBImage]) throws -> [[Float]] { throw CoreMLFaceEmbedder.EmbedderError.invalidOutput }
    }

    func testPhotosThatFailAreRetriedNextTime() async throws {
        let (store, _) = try makeStore()
        let good = FacePipeline(detector: FakeDetector(), aligner: FakeAligner(), embedder: FakeEmbedder())
        let ids = (0..<10).map { "photo-\($0)" }

        await PeopleIndexer.run(store: store, source: FlakySource(ids: ids, missing: ["photo-1", "photo-2"]), pipeline: good,
                                clusterer: AverageLinkageClusterer(), reclusterEvery: 10, allowNetwork: false) { _, _ in }
        var indexed = await store.indexedAssetIDs()
        XCTAssertEqual(indexed, Set(ids).subtracting(["photo-1", "photo-2"]), "못 불러온 사진은 본 사진으로 남기지 않는다")

        let broken = FacePipeline(detector: FakeDetector(), aligner: FakeAligner(), embedder: BrokenEmbedder())
        await PeopleIndexer.run(store: store, source: FakeSource(ids: ids), pipeline: broken,
                                clusterer: AverageLinkageClusterer(), reclusterEvery: 10, allowNetwork: false) { _, _ in }
        indexed = await store.indexedAssetIDs()
        XCTAssertEqual(indexed.count, 8, "분석이 실패한 사진도 남기지 않는다")

        await PeopleIndexer.run(store: store, source: FakeSource(ids: ids), pipeline: good,
                                clusterer: AverageLinkageClusterer(), reclusterEvery: 10, allowNetwork: false) { _, _ in }
        indexed = await store.indexedAssetIDs()
        XCTAssertEqual(indexed, Set(ids))
    }

    /// 일부 사진이 iCloud에만 있는 보관함. `allowNetwork`면 받아 온다.
    private struct CloudSource: FacePhotoSource {
        let ids: [String]
        let cloud: Set<String>
        func assetIDs() -> [String] { ids }
        func image(for assetID: String, allowNetwork: Bool) -> CGImage? {
            FakeSource(ids: ids).image(for: assetID, allowNetwork: allowNetwork)
        }
        func load(_ assetID: String, allowNetwork: Bool) -> FaceImageLoad {
            if cloud.contains(assetID), !allowNetwork { return .inCloud }
            return image(for: assetID, allowNetwork: allowNetwork).map(FaceImageLoad.image) ?? .failed
        }
    }

    func testICloudPhotosAreAnalyzedOnWiFiUnlessTurnedOff() {
        let defaults = UserDefaults.standard
        let saved = defaults.object(forKey: PeopleSettings.iCloudOnWiFiKey)
        defer { defaults.set(saved, forKey: PeopleSettings.iCloudOnWiFiKey) }
        defaults.removeObject(forKey: PeopleSettings.iCloudOnWiFiKey)
        XCTAssertTrue(PeopleSettings.downloadsOnWiFi, "처음에는 켜져 있다")
        PeopleSettings.downloadsOnWiFi = false
        XCTAssertFalse(PeopleSettings.downloadsOnWiFi, "끈 사람은 끈 채로 둔다")
    }

    func testCloudOnlyPhotosAreSkippedUntilDownloadsAreAllowed() async throws {
        let (store, _) = try makeStore()
        let pipeline = FacePipeline(detector: FakeDetector(), aligner: FakeAligner(), embedder: FakeEmbedder())
        let ids = (0..<10).map { "photo-\($0)" }
        let source = CloudSource(ids: ids, cloud: ["photo-3", "photo-4", "photo-5"])

        await PeopleIndexer.run(store: store, source: source, pipeline: pipeline, clusterer: AverageLinkageClusterer(),
                                reclusterEvery: 10, allowNetwork: false) { _, _ in }
        var cloudOnly = await store.cloudOnlyAssetIDs()
        XCTAssertEqual(cloudOnly, ["photo-3", "photo-4", "photo-5"])

        // 다시 돌려도 iCloud 사진을 다시 시도하지 않는다.
        let seen = ProgressBox()
        await PeopleIndexer.run(store: store, source: source, pipeline: pipeline, clusterer: AverageLinkageClusterer(),
                                reclusterEvery: 10, allowNetwork: false) { done, total in await seen.record(done, total) }
        let total = await seen.values.first?.1
        XCTAssertEqual(total, 0)

        // iCloud 사진 받기를 켜면 그 사진만 보고 기록을 지운다.
        let seen2 = ProgressBox()
        await PeopleIndexer.run(store: store, source: source, pipeline: pipeline, clusterer: AverageLinkageClusterer(),
                                reclusterEvery: 10, allowNetwork: true) { done, total in await seen2.record(done, total) }
        let total2 = await seen2.values.first?.1
        XCTAssertEqual(total2, 3)
        cloudOnly = await store.cloudOnlyAssetIDs()
        XCTAssertTrue(cloudOnly.isEmpty)
        let indexed = await store.indexedAssetIDs()
        XCTAssertEqual(indexed, Set(ids))
    }

    func testCloudOnlyRecordsDropWhenPhotoIsDeleted() async throws {
        let (store, _) = try makeStore()
        let pipeline = FacePipeline(detector: FakeDetector(), aligner: FakeAligner(), embedder: FakeEmbedder())
        let ids = (0..<4).map { "photo-\($0)" }
        await PeopleIndexer.run(store: store, source: CloudSource(ids: ids, cloud: ["photo-1"]), pipeline: pipeline,
                                clusterer: AverageLinkageClusterer(), reclusterEvery: 10, allowNetwork: false) { _, _ in }
        await PeopleIndexer.run(store: store, source: CloudSource(ids: ids.filter { $0 != "photo-1" }, cloud: []), pipeline: pipeline,
                                clusterer: AverageLinkageClusterer(), reclusterEvery: 10, allowNetwork: false) { _, _ in }
        let cloudOnly = await store.cloudOnlyAssetIDs()
        XCTAssertTrue(cloudOnly.isEmpty)
    }

    func testEmbeddingValidityCheck() {
        let good = [Float](repeating: 0.12, count: 128) // 길이 1.36
        XCTAssertTrue(CoreMLFaceEmbedder.isValid(good))
        XCTAssertFalse(CoreMLFaceEmbedder.isValid([Float](repeating: 0, count: 128)))
        XCTAssertFalse(CoreMLFaceEmbedder.isValid([Float](repeating: .nan, count: 128)))
        XCTAssertFalse(CoreMLFaceEmbedder.isValid(Array(good.prefix(64))))
    }

    private actor ProgressBox {
        var values: [(Int, Int)] = []
        func record(_ done: Int, _ total: Int) { values.append((done, total)) }
    }
}

/// 자동 분류의 인물 앨범 제안.
final class PersonSuggestionTests: XCTestCase {
    private func photos(_ n: Int) -> [LibraryPhoto] {
        (0..<n).map { LibraryPhoto(id: "p\($0)", takenAt: Date(timeIntervalSince1970: Double(1_700_000_000 - $0 * 3600))) }
    }

    func testPersonWithEnoughPhotosIsSuggestedAsNewPersonAlbumInTakenOrder() {
        let ids = (0..<12).map { "p\($0)" }
        let person = PersonSnapshot(id: UUID(), name: nil, isHidden: false, assetIDs: ids)
        let found = AutoClassifier.people([person], photos: photos(12), albums: [], thresholds: .init())
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found[0].title, "", "이름 없는 사람은 비워 두고 누구예요?로 묻는다")
        XCTAssertTrue(found[0].asksWho)
        XCTAssertEqual(found[0].assetIDs.first, "p11", "찍은 순서(오래된 사진부터)")
        XCTAssertNil(found[0].targetAlbumID)
    }

    func testFewPhotosHiddenPeopleAndFullAlbumsAreNotSuggested() {
        let few = PersonSnapshot(id: UUID(), name: nil, isHidden: false, assetIDs: ["p0", "p1"])
        let hidden = PersonSnapshot(id: UUID(), name: nil, isHidden: true, assetIDs: (0..<12).map { "p\($0)" })
        XCTAssertTrue(AutoClassifier.people([few, hidden], photos: photos(12), albums: [], thresholds: .init()).isEmpty)

        // 같은 이름의 인물 앨범이 있으면 빠진 사진만 채운다. 다 들어 있으면 제안하지 않는다.
        let named = PersonSnapshot(id: UUID(), name: "서윤", isHidden: false, assetIDs: ["p0", "p1", "p2"])
        let album = AlbumSnapshot(id: UUID(), title: "서윤", kind: .person, assetIDs: ["p0"])
        let fill = AutoClassifier.people([named], photos: photos(3), albums: [album], thresholds: .init())
        XCTAssertEqual(fill.first?.targetAlbumID, album.id)
        XCTAssertEqual(Set(fill.first?.assetIDs ?? []), ["p1", "p2"])
        let full = AlbumSnapshot(id: UUID(), title: "서윤", kind: .person, assetIDs: ["p0", "p1", "p2"])
        XCTAssertTrue(AutoClassifier.people([named], photos: photos(3), albums: [full], thresholds: .init()).isEmpty)
    }

    // MARK: 이어진 인물 앨범 채우기

    func testLinkedAlbumIsFilledEvenAfterItIsRenamed() {
        let album = AlbumSnapshot(id: UUID(), title: "우리 딸 성장 앨범", kind: .custom, assetIDs: ["p0"])
        let person = PersonSnapshot(id: UUID(), name: "서윤", isHidden: false, assetIDs: ["p0", "p1", "p2"], albumID: album.id)
        let fill = AutoClassifier.people([person], photos: photos(3), albums: [album], thresholds: .init())
        XCTAssertEqual(fill.first?.targetAlbumID, album.id)
        XCTAssertEqual(fill.first?.id, "person-fill-\(person.id.uuidString)")
        XCTAssertEqual(Set(fill.first?.assetIDs ?? []), ["p1", "p2"])
    }

    func testSkippedPhotosStayHiddenButNewPhotosAreSuggestedAgain() {
        let album = AlbumSnapshot(id: UUID(), title: "서윤", kind: .person, assetIDs: ["p0"])
        var person = PersonSnapshot(id: UUID(), name: "서윤", isHidden: false, assetIDs: ["p0", "p1", "p2"], albumID: album.id)
        let skipped: [UUID: Set<String>] = [person.id: ["p1", "p2"]]
        XCTAssertTrue(AutoClassifier.people([person], photos: photos(4), albums: [album], dismissedPhotos: skipped, thresholds: .init()).isEmpty)

        person = PersonSnapshot(id: person.id, name: "서윤", isHidden: false, assetIDs: ["p0", "p1", "p2", "p3"], albumID: album.id)
        let fill = AutoClassifier.people([person], photos: photos(4), albums: [album], dismissedPhotos: skipped, thresholds: .init())
        XCTAssertEqual(fill.first?.assetIDs, ["p3"], "넘긴 뒤 새로 찾은 사진만 묻는다")
    }

    func testPhotosRemovedFromAlbumAreNotSuggestedForThatAlbumOnly() {
        var album = AlbumSnapshot(id: UUID(), title: "서윤", kind: .person, assetIDs: ["p0"])
        album.rejectedIDs = ["p1"]
        let person = PersonSnapshot(id: UUID(), name: "서윤", isHidden: false, assetIDs: ["p0", "p1", "p2"], albumID: album.id)
        XCTAssertEqual(AutoClassifier.people([person], photos: photos(3), albums: [album], thresholds: .init()).first?.assetIDs, ["p2"])

        let other = AlbumSnapshot(id: UUID(), title: "서윤 둘", kind: .person, assetIDs: ["p0"])
        let moved = PersonSnapshot(id: UUID(), name: "서윤", isHidden: false, assetIDs: ["p0", "p1", "p2"], albumID: other.id)
        XCTAssertEqual(Set(AutoClassifier.people([moved], photos: photos(3), albums: [album, other], thresholds: .init()).first?.assetIDs ?? []),
                       ["p1", "p2"], "다른 앨범에는 제안한다")
    }

    // MARK: 같은 사람인가요?

    func testSamePersonLeavesOutPhotosRemovedFromThatAlbum() {
        var album = AlbumSnapshot(id: UUID(), title: "서윤", kind: .person, assetIDs: ["p0"])
        album.rejectedIDs = ["p1"]
        let target = PersonSnapshot(id: UUID(), name: "서윤", isHidden: false, assetIDs: ["p0"], albumID: album.id, samples: samples(0))
        let split = PersonSnapshot(id: UUID(), name: nil, isHidden: false, assetIDs: ["p1", "p2"], samples: samples(0))
        XCTAssertEqual(AutoClassifier.samePerson([target, split], albums: [album], thresholds: .init()).map(\.assetIDs), [["p2"]])
        album.rejectedIDs = ["p1", "p2"]
        XCTAssertTrue(AutoClassifier.samePerson([target, split], albums: [album], thresholds: .init()).isEmpty)
    }

    private func samples(_ person: Int, count: Int = 4) -> [[Float]] {
        (0..<count).map { PeopleTests.embedding(person: person, jitter: $0) }
    }

    func testUnlinkedPersonAlbumIsMatchedByOverlappingPhotos() {
        let haon = PersonSnapshot(id: UUID(), name: nil, isHidden: false, assetIDs: (0..<10).map { "p\($0)" })
        let other = PersonSnapshot(id: UUID(), name: nil, isHidden: false, assetIDs: ["p0", "p1", "x1", "x2", "x3", "x4", "x5"])
        let album = AlbumSnapshot(id: UUID(), title: "Haon", kind: .person, assetIDs: Set((0..<8).map { "p\($0)" }))
        let links = AutoClassifier.inferredLinks([other, haon], albums: [album])
        XCTAssertEqual(links.count, 1, "한 앨범에는 한 사람")
        XCTAssertEqual(links[0].personID, haon.id, "겹치는 사진이 많은 사람")
        XCTAssertEqual(links[0].albumID, album.id)
        XCTAssertTrue(links[0].needsName)
        XCTAssertEqual(Set(links[0].missing), ["p8", "p9"])
    }

    func testInferredLinkNeedsMostOfThePersonsPhotosInAPersonAlbum() {
        let person = PersonSnapshot(id: UUID(), name: nil, isHidden: false, assetIDs: (0..<10).map { "p\($0)" })
        let few = AlbumSnapshot(id: UUID(), title: "Haon", kind: .person, assetIDs: ["p0", "p1", "p2", "p3"])
        let year = AlbumSnapshot(id: UUID(), title: "2024년", kind: .year, assetIDs: Set(person.assetIDs))
        XCTAssertTrue(AutoClassifier.inferredLinks([person], albums: [few, year]).isEmpty)
        var linked = person
        linked.albumID = few.id
        let full = AlbumSnapshot(id: few.id, title: "Haon", kind: .person, assetIDs: Set(person.assetIDs))
        XCTAssertTrue(AutoClassifier.inferredLinks([linked], albums: [full]).isEmpty, "이미 이어진 사람은 그대로")
    }

    func testSamePersonIsAskedOnlyForCloseUnlinkedPeople() {
        let album = AlbumSnapshot(id: UUID(), title: "서윤", kind: .person, assetIDs: ["p0"])
        let linked = PersonSnapshot(id: UUID(), name: "서윤", isHidden: false, assetIDs: ["p0"], albumID: album.id, samples: samples(0))
        let twin = PersonSnapshot(id: UUID(), name: nil, isHidden: false, assetIDs: ["p5", "p6"], samples: samples(0, count: 2))
        let stranger = PersonSnapshot(id: UUID(), name: nil, isHidden: false, assetIDs: ["p7", "p8"], samples: samples(1))
        let found = AutoClassifier.samePerson([linked, twin, stranger], albums: [album], thresholds: .init())
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.source, .samePerson(source: twin.id, target: linked.id))
        XCTAssertEqual(found.first?.targetAlbumID, album.id)
        XCTAssertEqual(found.first?.assetIDs, ["p5", "p6"])
    }

    /// 여러 사진에 함께 나온 두 사람은 닮아도 묻지 않는다. 한 장은 거울일 수 있어 묻는다.
    func testSamePersonSkipsPeopleSeenTogether() {
        let album = AlbumSnapshot(id: UUID(), title: "서윤", kind: .person, assetIDs: ["p0"])
        let linked = PersonSnapshot(id: UUID(), name: "서윤", isHidden: false, assetIDs: ["p0", "p1", "p2"], albumID: album.id, samples: samples(0))
        let sibling = PersonSnapshot(id: UUID(), name: nil, isHidden: false, assetIDs: ["p1", "p2", "p3"], samples: samples(0))
        let mirrored = PersonSnapshot(id: UUID(), name: nil, isHidden: false, assetIDs: ["p2", "p4"], samples: samples(0))
        let found = AutoClassifier.samePerson([linked, sibling, mirrored], albums: [album], thresholds: .init())
        XCTAssertEqual(found.map(\.source), [.samePerson(source: mirrored.id, target: linked.id)])
    }

    func testSamePersonSkipsRejectedHiddenAndPeopleWithoutAlbums() {
        let album = AlbumSnapshot(id: UUID(), title: "서윤", kind: .person, assetIDs: ["p0"])
        let linked = PersonSnapshot(id: UUID(), name: "서윤", isHidden: false, assetIDs: ["p0"], albumID: album.id, samples: samples(0))
        let rejected = PersonSnapshot(id: UUID(), name: nil, isHidden: false, assetIDs: ["p5"], samples: samples(0), excluded: [linked.id])
        let hidden = PersonSnapshot(id: UUID(), name: nil, isHidden: true, assetIDs: ["p6"], samples: samples(0))
        XCTAssertTrue(AutoClassifier.samePerson([linked, rejected, hidden], albums: [album], thresholds: .init()).isEmpty)

        // 앨범이 지워졌으면(이름도 다르면) 견줄 사람이 없다.
        let orphan = PersonSnapshot(id: UUID(), name: "민준", isHidden: false, assetIDs: ["p0"], albumID: UUID(), samples: samples(0))
        let other = PersonSnapshot(id: UUID(), name: nil, isHidden: false, assetIDs: ["p5"], samples: samples(0))
        XCTAssertTrue(AutoClassifier.samePerson([orphan, other], albums: [album], thresholds: .init()).isEmpty)
    }

    func testSamePersonAsksAtMostTheLimit() {
        let album = AlbumSnapshot(id: UUID(), title: "서윤", kind: .person, assetIDs: ["p0"])
        let linked = PersonSnapshot(id: UUID(), name: "서윤", isHidden: false, assetIDs: ["p0"], albumID: album.id, samples: samples(0))
        let others = (0..<8).map { _ in PersonSnapshot(id: UUID(), name: nil, isHidden: false, assetIDs: ["p1"], samples: samples(0)) }
        var thresholds = AutoClassifier.Thresholds()
        thresholds.samePersonLimit = 3
        XCTAssertEqual(AutoClassifier.samePerson([linked] + others, albums: [album], thresholds: thresholds).count, 3)
    }

    /// 이어진 사람과 닮은 묶음은 "누구예요?" 대신 "같은 사람인가요?"로만 묻는다(무료 사용자가 결제 화면을 보지 않게).
    func testSamePersonCandidateIsNotAskedWho() {
        let album = AlbumSnapshot(id: UUID(), title: "서윤", kind: .person, assetIDs: ["p0"])
        let linked = PersonSnapshot(id: UUID(), name: "서윤", isHidden: false, assetIDs: ["p0"], albumID: album.id, samples: samples(0))
        let twin = PersonSnapshot(id: UUID(), name: nil, isHidden: false, assetIDs: (1...11).map { "p\($0)" }, samples: samples(0, count: 3))
        let stranger = PersonSnapshot(id: UUID(), name: nil, isHidden: false, assetIDs: (20...31).map { "p\($0)" }, samples: samples(1))
        let found = AutoClassifier.suggestions(photos: photos(32), albums: [album], people: [linked, twin, stranger])
        XCTAssertTrue(found.contains { $0.source == .samePerson(source: twin.id, target: linked.id) })
        XCTAssertFalse(found.contains { $0.asksWho && $0.source == .person(twin.id) }, "닮은 묶음에는 누구예요?를 띄우지 않는다")
        XCTAssertTrue(found.contains { $0.asksWho && $0.source == .person(stranger.id) }, "다른 사람은 그대로 묻는다")

        // "다른 사람이에요"라고 답했으면 다시 새 사람으로 묻는다.
        var rejected = twin
        rejected.excluded = [linked.id]
        let again = AutoClassifier.suggestions(photos: photos(32), albums: [album], people: [linked, rejected])
        XCTAssertTrue(again.contains { $0.asksWho && $0.source == .person(twin.id) })
    }

    // MARK: 목록 나누기

    private func summary(photos: Int, name: String? = nil, confirmed: Bool = false) -> PersonSummary {
        PersonSummary(id: UUID(), name: name, isHidden: false, isConfirmed: confirmed,
                      assetIDs: (0..<photos).map { "p\($0)" }, faceAssetID: nil, faceBox: nil)
    }

    func testSplitByFrequencyFoldsPeopleWithFewPhotos() {
        let many = summary(photos: 5), few = summary(photos: 2)
        let named = summary(photos: 2, name: "서윤"), confirmed = summary(photos: 3, confirmed: true)
        let groups = [many, few, named, confirmed].splitByFrequency
        XCTAssertEqual(groups.main.map(\.id), [many.id, named.id, confirmed.id])
        XCTAssertEqual(groups.others.map(\.id), [few.id])
    }

    func testSplitByFrequencyShowsEveryoneWhenNobodyIsFrequent() {
        let people = [summary(photos: 2), summary(photos: 3)]
        let groups = people.splitByFrequency
        XCTAssertEqual(groups.main.map(\.id), people.map(\.id))
        XCTAssertTrue(groups.others.isEmpty)
    }
}

/// 정리 탭에서 고른 사진의 사람으로 걸러 보기.
final class PeopleIndexTests: XCTestCase {
    private func person(_ name: String, _ photos: [String], hidden: Bool = false) -> PersonSummary {
        PersonSummary(id: UUID(), name: name, isHidden: hidden, isConfirmed: false, assetIDs: photos, faceAssetID: nil, faceBox: nil)
    }

    func testPeopleInSelectedPhotosComeMostSeenFirst() {
        let haon = person("하온", ["a", "b", "c", "d"])
        let zion = person("지온", ["b", "e"])
        let stranger = person("모름", ["x"], hidden: true)
        let index = PeopleIndex(people: [haon, zion, stranger])
        XCTAssertEqual(index.people(in: ["a", "b"]).map(\.name), ["하온", "지온"], "고른 두 장에 다 나온 하온이 먼저")
        XCTAssertEqual(index.people(in: ["e"]).map(\.name), ["지온"])
        XCTAssertTrue(index.people(in: ["x", "zz"]).isEmpty, "숨긴 사람과 사람 없는 사진은 없다")
    }
}
