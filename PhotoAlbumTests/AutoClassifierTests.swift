import XCTest
@testable import PhotoAlbum

/// 자동 분류의 계산을 사진 보관함 없이 만든 데이터로 확인한다. 인물 제안 자체는 `PersonSuggestionTests`.
final class AutoClassifierTests: XCTestCase {
    private func photos(_ n: Int) -> [LibraryPhoto] {
        (0..<n).map { LibraryPhoto(id: "p\($0)", takenAt: Date(timeIntervalSince1970: Double(1_700_000_000 + $0 * 3600))) }
    }

    func testOnlyPeopleAreSuggested() {
        XCTAssertTrue(AutoClassifier.suggestions(photos: photos(50), albums: []).isEmpty,
                      "사람이 없으면 연도·여행·장면으로 묶자고 하지 않는다")
    }

    func testDismissedSuggestionsStayHidden() {
        let person = PersonSnapshot(id: UUID(), name: nil, isHidden: false, assetIDs: photos(12).map(\.id))
        let found = AutoClassifier.suggestions(photos: photos(12), albums: [], people: [person])
        XCTAssertEqual(found.count, 1)
        XCTAssertTrue(AutoClassifier.suggestions(photos: photos(12), albums: [], people: [person], dismissed: [found[0].id]).isEmpty)
    }

    // MARK: 정리 탭 연도 막대

    func testYearMarksStartWhereEachYearBeginsAndSkipUndatedPhotos() {
        let items = ["a", "b", "nodate", "c", "d", "e"]
        let years = ["a": 2025, "b": 2025, "c": 2024, "d": 2021, "e": 2021]
        let marks = YearMark.marks(for: items, years: years)
        XCTAssertEqual(marks, [YearMark(year: 2025, index: 0), YearMark(year: 2024, index: 3), YearMark(year: 2021, index: 4)])
        XCTAssertEqual(YearMark.year(at: 2, in: marks), 2025)
        XCTAssertEqual(YearMark.year(at: 3, in: marks), 2024)
        XCTAssertEqual(YearMark.year(at: 5, in: marks), 2021)
    }
}
