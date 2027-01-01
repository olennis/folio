import XCTest

/// 사진 앱 앨범이 보관함에 보이고, 앨범 화면과 재생이 기대대로 움직이는지 확인한다.
/// 시뮬레이터 사진 앱에 예시 앨범이 없으면 `-seedPhotosAlbums`가 만든다.
final class PhotosAlbumUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
        app.launchArguments = ["-seedPhotosAlbums", "-onboarded", "YES", "-inMemoryStore", "YES",
                               "-photosAlbumOrder", "photosApp", "-photosItemOrder", "oldest"]
        app.resetAuthorizationStatus(for: .photos)
        app.launch()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons
            .matching(NSPredicate(format: "label IN %@", ["전체 접근 허용", "Allow Full Access"])).firstMatch
        XCTAssertTrue(allow.waitForExistence(timeout: 10))
        wait(for: [expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: allow)], timeout: 5)
        sleep(1)
        allow.tap()
        // 창이 막 올라왔을 때의 탭은 가끔 먹히지 않는다.
        if !allow.waitForNonExistence(timeout: 5) { allow.tap() }
        XCTAssertTrue(allow.waitForNonExistence(timeout: 5), "권한 창이 닫혀야 한다")
        XCTAssertTrue(album("바다 여행").waitForExistence(timeout: 20), "앱을 켜면 바로 사진 앱 앨범이 보인다")
    }

    private func album(_ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == 'photos-album' AND label BEGINSWITH %@", title)).firstMatch
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testAlbumOpensPhotoAndMiniBarReturns() {
        shot("library")
        album("바다 여행").tap()
        XCTAssertTrue(app.staticTexts["photos-album-title"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["photos-album-summary"].label.contains("사진"), app.staticTexts["photos-album-summary"].label)
        let cell = app.buttons["photos-item-2"]
        XCTAssertTrue(cell.waitForExistence(timeout: 5))
        sleep(1)
        shot("album")
        cell.tap()
        let position = app.staticTexts["photos-viewer-position"]
        XCTAssertTrue(position.waitForExistence(timeout: 5))
        XCTAssertTrue(position.label.hasPrefix("2 /"), position.label)
        app.buttons["다음 사진"].tap()
        sleep(1)
        XCTAssertTrue(position.label.hasPrefix("3 /"), position.label)
        let seen = position.label
        shot("viewer")
        let close = app.buttons["닫기"]
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5), "뷰어가 닫혀야 한다")
        sleep(1)

        let bar = app.buttons["mini-bar"]
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        XCTAssertTrue(bar.label.contains("바다 여행"), bar.label)
        shot("mini-bar")
        bar.tap()
        XCTAssertTrue(position.waitForExistence(timeout: 5))
        XCTAssertEqual(position.label, seen)
    }

    func testPlayAdvancesAndTapStops() {
        album("우리 집").tap()
        let play = app.buttons["photos-album-play"]
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        wait(for: [expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: play)], timeout: 5)
        play.tap()
        sleep(5)
        XCTAssertFalse(app.buttons["닫기"].exists, "재생 중에는 막대가 숨는다")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let position = app.staticTexts["photos-viewer-position"]
        XCTAssertTrue(position.waitForExistence(timeout: 5))
        XCTAssertFalse(position.label.hasPrefix("1 /"), position.label)
    }

    func testFolderSmartAlbumsAndSearch() {
        let folder = app.buttons["photos-folder"]
        XCTAssertTrue(folder.label.contains("앨범 2개"), folder.label)
        folder.tap()
        XCTAssertTrue(app.navigationBars["2025 여행"].waitForExistence(timeout: 5))
        XCTAssertTrue(album("부산").waitForExistence(timeout: 5))
        shot("folder")
        app.navigationBars.buttons.firstMatch.tap()

        app.tabBars.firstMatch.buttons["검색"].tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("강릉")
        let row = app.cells.containing(NSPredicate(format: "label BEGINSWITH %@", "강릉")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "폴더 안 앨범도 이름으로 찾는다")
        row.tap()
        XCTAssertTrue(app.staticTexts["photos-album-title"].waitForExistence(timeout: 5))
    }
}
