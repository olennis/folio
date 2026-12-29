import SwiftData
import XCTest
@testable import PhotoAlbum

/// 앨범별 "새 사진 자동으로 넣기": 확실한 사진만 고르는지.
final class AutoFillTests: XCTestCase {
    private let since = Date(timeIntervalSince1970: 1_700_000_000)
    private let album = UUID()
    private let me = UUID()

    /// 사람 0 방향의 얼굴. `away`만큼 다른 축으로 벗어난다. 기준 얼굴(벗어남 0)과의 거리가 `away`가 된다.
    private func vector(_ away: Float = 0, axis: Int = 1) -> [Float] {
        var v = [Float](repeating: 0, count: 128)
        v[0] = 1
        v[axis] += away
        return v
    }

    /// 앨범에 든 사진 `known`장(기준 얼굴)과 새 사진 "new" 한 장.
    private struct Setup {
        var known = 10
        var away: Float = 0.2
        var quality: Float = 0.8
        var facesInNew = 1
        var takenAfter: TimeInterval = 60
        var hasDate = true
        var linked = true
        var rule = true
        var added: Set<String> = []
        /// 다른 사람의 얼굴. 기준 얼굴에서 같은 방향으로 이만큼 벗어나 있다.
        var rivalAway: Float?
        var skipped: Set<String> = []
    }

    private func fills(_ s: Setup) -> (fills: [AutoFill], suggestions: [AutoSuggestion]) {
        let knownIDs = (0..<s.known).map { "k\($0)" }
        var faces = knownIDs.map { FaceSnapshot(assetID: $0, vector: vector(), quality: 0.8) }
        faces += (0..<s.facesInNew).map { _ in FaceSnapshot(assetID: "new", vector: vector(s.away), quality: s.quality) }
        let person = PersonSnapshot(id: me, name: "하온", isHidden: false, assetIDs: knownIDs + ["new"],
                                    albumID: s.linked ? album : nil, faces: faces)
        var people = [person]
        if let away = s.rivalAway {
            people.append(PersonSnapshot(id: UUID(), name: nil, isHidden: true, assetIDs: ["r"], samples: [vector(away)]))
        }
        let albums = [AlbumSnapshot(id: album, title: "하온", kind: .person, assetIDs: Set(knownIDs))]
        let photos = knownIDs.map { LibraryPhoto(id: $0, takenAt: since.addingTimeInterval(-60)) }
            + [LibraryPhoto(id: "new", takenAt: s.hasDate ? since.addingTimeInterval(s.takenAfter) : nil)]
        let suggestions = AutoClassifier.suggestions(photos: photos, albums: albums, people: people,
                                                     dismissedPersonPhotos: [me: s.skipped])
        let rules = s.rule ? [album: AutoFillRule(since: since, added: s.added)] : [:]
        return (AutoClassifier.autoFills(from: suggestions, people: people, albums: albums, photos: photos, rules: rules), suggestions)
    }

    func testCertainNewPhotoIsAdded() {
        XCTAssertEqual(fills(Setup()).fills, [AutoFill(personID: me, albumID: album, assetIDs: ["new"])])
    }

    /// 확실하지 않은 사진은 자동으로 넣지 않고, 채우기 제안에는 그대로 남는다.
    func testUncertainPhotosAreStillAsked() {
        let cases: [(String, Setup)] = [
            ("설정이 꺼져 있다", Setup(rule: false)),
            ("거리가 기준을 넘는다", Setup(away: 0.41)),
            ("다른 사람도 비슷하게 가깝다", Setup(away: 0.2, rivalAway: 0.42)),
            ("품질이 낮다", Setup(quality: 0.3)),
            ("한 사진에 같은 얼굴이 둘이다", Setup(facesInNew: 2)),
            ("견줄 얼굴이 모자란다", Setup(known: 9)),
            ("켜기 전에 찍었다", Setup(takenAfter: -1)),
            ("찍은 날을 모른다", Setup(hasDate: false)),
            ("이름만 같은 앨범이다", Setup(linked: false)),
            ("자동으로 넣은 적이 있다", Setup(added: ["new"])),
        ]
        for (reason, setup) in cases {
            let result = fills(setup)
            XCTAssertTrue(result.fills.isEmpty, reason)
            XCTAssertEqual(result.suggestions.first?.assetIDs, ["new"], reason)
        }
    }

    func testFartherRivalDoesNotBlock() {
        XCTAssertEqual(fills(Setup(away: 0.2, rivalAway: 0.5)).fills.count, 1)
    }

    /// 제안에서 빠진 사진(넘긴 사진, 앨범에서 뺀 사진)은 확실해도 자동으로 넣지 않는다.
    func testPhotosLeftOutOfSuggestionsAreNeverAdded() {
        XCTAssertTrue(fills(Setup(skipped: ["new"])).fills.isEmpty)
    }

    /// 자동으로 넣은 얼굴은 기준으로 쓰지 않는다. 잘못 넣은 한 장이 다음 사진을 끌어오지 않게 한다.
    func testAutoAddedFacesAreNotReferences() {
        XCTAssertTrue(fills(Setup(known: 10, added: ["k0"])).fills.isEmpty, "확인된 얼굴이 9개만 남는다")
        XCTAssertEqual(fills(Setup(known: 11, added: ["k0"])).fills.count, 1)
    }

    func testAddedPhotosLeaveTheSuggestion() {
        let fill = AutoFill(personID: me, albumID: album, assetIDs: ["a", "b"])
        func suggestion(_ ids: [String], to target: UUID?) -> AutoSuggestion {
            AutoSuggestion(id: "s", source: .person(me), title: "하온", assetIDs: ids, targetAlbumID: target)
        }
        let result = AutoClassifier.removing([fill], from: [
            suggestion(["a", "b"], to: album), suggestion(["a", "c"], to: album), suggestion(["a"], to: UUID()), suggestion(["a"], to: nil),
        ])
        XCTAssertEqual(result.map(\.assetIDs), [["c"], ["a"], ["a"]])
    }
}

/// 설정 저장, 앨범에 넣기, 되돌리기.
@MainActor
final class AutoFillModelTests: XCTestCase {
    private var container: ModelContainer!
    private var defaults: UserDefaults!
    /// `applyAutoFills`가 띄운 사진 정보 새로 고침이 테스트가 끝난 뒤 저장소를 만지므로 살려 둔다.
    private static var keepAlive: [ModelContainer] = []

    override func setUp() async throws {
        container = try ModelContainer(for: Album.self, Photo.self, AlbumPhoto.self,
                                       configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        Self.keepAlive.append(container)
        defaults = UserDefaults(suiteName: "auto-fill-\(UUID())")!
    }

    private var context: ModelContext { container.mainContext }
    private var store: AlbumStore { AlbumStore(context: context, rejections: AlbumRejections(defaults: defaults)) }

    private func ids(_ album: Album) -> [String] { album.orderedLinks.compactMap { $0.photo?.assetIdentifier } }

    func testOffByDefaultPerAlbumAndRemembered() {
        let model = AutoClassifyModel(defaults: defaults)
        let (a, b) = (UUID(), UUID())
        XCTAssertFalse(model.isAutoFillOn(a), "기본은 꺼짐")
        let first = Date(timeIntervalSince1970: 1_000)
        model.setAutoFill(true, for: a, now: first)
        XCTAssertTrue(AutoClassifyModel(defaults: defaults).isAutoFillOn(a), "앱을 다시 켜도 남는다")
        XCTAssertFalse(model.isAutoFillOn(b), "다른 앨범은 그대로")

        let settings = AutoFillSettings(defaults: defaults)
        model.setAutoFill(true, for: a, now: Date(timeIntervalSince1970: 2_000))
        XCTAssertEqual(settings.rules[a]?.since, first, "이미 켜져 있으면 켠 때를 바꾸지 않는다")
        model.setAutoFill(false, for: a)
        XCTAssertNil(settings.rules[a])
        model.setAutoFill(true, for: a, now: Date(timeIntervalSince1970: 3_000))
        XCTAssertEqual(settings.rules[a]?.since, Date(timeIntervalSince1970: 3_000), "다시 켜면 그때부터")
    }

    func testAddsAndUndoesInOneStepWithoutTouchingOtherPhotos() {
        let model = AutoClassifyModel(defaults: defaults)
        let album = store.createAlbum(title: "하온", kind: .person)
        store.add(ids: ["old", "both"], to: album)
        model.setAutoFill(true, for: album.id)
        let person = UUID()

        let first = model.applyAutoFills([AutoFill(personID: person, albumID: album.id, assetIDs: ["both", "a", "b"])], context: context)
        XCTAssertEqual(first.first?.assetIDs, ["a", "b"], "이미 있던 사진은 자동으로 넣은 것으로 세지 않는다")
        model.applyAutoFills([AutoFill(personID: person, albumID: album.id, assetIDs: ["c"])], context: context)
        XCTAssertEqual(ids(album), ["old", "both", "a", "b", "c"])
        XCTAssertEqual(model.autoFillNotices.count, 1, "같은 앨범의 알림은 하나로 모은다")

        // 앱을 다시 켜도 알림이 남아 되돌릴 수 있다.
        let reopened = AutoClassifyModel(defaults: defaults)
        guard let notice = reopened.autoFillNotices.first else { return XCTFail("알림이 없다") }
        reopened.undoAutoFill(notice, context: context)
        XCTAssertEqual(ids(album), ["old", "both"], "자동으로 넣은 사진만 뺀다")
        XCTAssertTrue(reopened.autoFillNotices.isEmpty)
        XCTAssertTrue(reopened.applyAutoFills([AutoFill(personID: person, albumID: album.id, assetIDs: ["a"])], context: context).isEmpty,
                      "되돌린 사진은 다시 넣지 않는다")
        XCTAssertTrue(reopened.isAutoFillOn(album.id), "되돌려도 설정은 그대로")
    }

    func testPhotoRemovedByHandIsNotAddedAgain() {
        let model = AutoClassifyModel(defaults: defaults)
        let album = store.createAlbum(title: "하온", kind: .person)
        model.setAutoFill(true, for: album.id)
        let fill = AutoFill(personID: UUID(), albumID: album.id, assetIDs: ["a", "b"])
        model.applyAutoFills([fill], context: context)
        model.acknowledgeAutoFill(model.autoFillNotices[0])
        store.remove(album.orderedLinks[0])

        XCTAssertTrue(model.applyAutoFills([fill], context: context).isEmpty)
        XCTAssertEqual(ids(album), ["b"], "확인한 사진은 남고, 뺀 사진은 돌아오지 않는다")
    }

    /// 직접 넣었다가 뺀 사진도 자동으로 되살리지 않는다. 제안을 구한 뒤에 뺐어도 마찬가지다.
    func testPhotoTheUserAddedThenRemovedIsNotAdded() {
        let model = AutoClassifyModel(defaults: defaults)
        let album = store.createAlbum(title: "하온", kind: .person)
        model.setAutoFill(true, for: album.id)
        store.add(ids: ["mine"], to: album)
        store.remove(album.orderedLinks[0])

        XCTAssertTrue(model.applyAutoFills([AutoFill(personID: UUID(), albumID: album.id, assetIDs: ["mine"])], context: context).isEmpty)
        XCTAssertTrue(ids(album).isEmpty)
        XCTAssertTrue(model.autoFillNotices.isEmpty)
    }

    func testNothingIsAddedWhenTurnedOffOrAlbumIsDeleted() {
        let model = AutoClassifyModel(defaults: defaults)
        let off = store.createAlbum(title: "꺼짐", kind: .person)
        XCTAssertTrue(model.applyAutoFills([AutoFill(personID: UUID(), albumID: off.id, assetIDs: ["a"])], context: context).isEmpty)
        XCTAssertTrue(ids(off).isEmpty)

        let deleted = store.createAlbum(title: "지움", kind: .person)
        let id = deleted.id
        model.setAutoFill(true, for: id)
        model.applyAutoFills([AutoFill(personID: UUID(), albumID: id, assetIDs: ["a"])], context: context)
        store.delete(deleted)
        XCTAssertTrue(model.applyAutoFills([AutoFill(personID: UUID(), albumID: id, assetIDs: ["b"])], context: context).isEmpty)
        XCTAssertFalse(model.isAutoFillOn(id), "지운 앨범의 설정과 알림은 치운다")
        XCTAssertTrue(model.autoFillNotices.isEmpty)
    }
}

/// 실제 얼굴(LFW 10명 × 20장 + 낯선 얼굴)로 "확실함" 기준을 잰다. 잘못 넣는 사진이 없어야 한다.
final class AutoFillAccuracyTests: XCTestCase {
    private struct Face: Decodable {
        let person: Int
        let embedding: [Float]
    }

    func testNoWrongPhotoIsCertainOnRealFaces() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "cluster-set", withExtension: "json"))
        let faces = try JSONDecoder().decode([Face].self, from: Data(contentsOf: url))
        let byPerson = Dictionary(grouping: faces, by: \.person).mapValues { $0.map(\.embedding) }
        // 사람마다 앞 10장은 앨범에 든 얼굴, 나머지와 낯선 얼굴은 새 사진.
        let known = byPerson.filter { $0.value.count >= 15 }.mapValues { Array($0.prefix(10)) }
        XCTAssertEqual(known.count, 10)
        var right = 0, wrong = 0, own = 0
        for (truth, vectors) in byPerson {
            let isKnown = known[truth] != nil
            for vector in vectors.dropFirst(isKnown ? 10 : 0) {
                if isKnown { own += 1 }
                for (person, references) in known {
                    let rivals = known.filter { $0.key != person }.map(\.value)
                    let face = FaceSnapshot(assetID: "x", vector: vector, quality: 1)
                    guard AutoClassifier.isCertain(face, references: references, rivals: rivals) else { continue }
                    if person == truth { right += 1 } else { wrong += 1 }
                }
            }
        }
        print("자동 넣기 기준: 맞게 \(right)/\(own)장, 잘못 \(wrong)장")
        XCTAssertEqual(wrong, 0)
        XCTAssertGreaterThan(right, 0, "아무것도 넣지 않는 기준이면 쓸모가 없다")
    }
}
