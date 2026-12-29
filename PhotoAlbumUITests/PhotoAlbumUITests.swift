import XCTest

/// 손으로 하는 조작(누르기, 끌기)이 기대대로 동작하는지 시뮬레이터에서 확인한다.
/// 예시 앨범(`-seedDemo`)이 들어 있는 상태를 전제로 한다.
final class PhotoAlbumUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
        // 실기기용으로 기억해 둔 Pro 강제 값이 테스트 사이에 남지 않게 지우고 시작한다.
        app.launchArguments = ["-seedDemo", "-onboarded", "YES", "-forcePro", "CLEAR"]
        // 사진 권한을 시뮬레이터에 남은 값(허용 안 함·추가만 허용)에 맡기지 않는다. 매번 처음부터 묻게 하고 전체 접근을 준다.
        app.resetAuthorizationStatus(for: .photos)
        app.launch()
        allowFullPhotoAccess()
        // 앱은 홈에서 시작한다. 대부분의 테스트는 보관함에서 출발한다.
        let library = app.tabBars.firstMatch.buttons["보관함"]
        XCTAssertTrue(library.waitForExistence(timeout: 15))
        library.tap()
        // 켜진 직후의 탭이 가끔 먹히지 않는다. 보관함이 안 뜨면 한 번 더 누른다.
        if !app.navigationBars["보관함"].waitForExistence(timeout: 5) { library.tap() }
        XCTAssertTrue(app.navigationBars["보관함"].waitForExistence(timeout: 15))
        XCTAssertTrue(frontCard.waitForExistence(timeout: 15), "예시 앨범이 보여야 한다")
    }

    private var frontCard: XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "제주 가족여행")).firstMatch
    }

    private func allowFullPhotoAccess() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons.matching(NSPredicate(format: "label IN %@", ["전체 접근 허용", "Allow Full Access"])).firstMatch
        XCTAssertTrue(allow.waitForExistence(timeout: 10), "사진 권한을 묻는 창이 떠야 한다")
        // 창이 올라오는 도중에 누르면 아래 "허용 안 함"이 눌려 권한이 거부로 남는다. 다 올라온 뒤 누른다.
        let ready = expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: allow)
        wait(for: [ready], timeout: 5)
        sleep(1)
        allow.tap()
        XCTAssertTrue(allow.waitForNonExistence(timeout: 5), "권한 창이 닫혀야 한다")
    }

    private func shot(_ name: String) {
        let folder = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("mockup/screenshots")
        try? XCUIScreen.main.screenshot().pngRepresentation
            .write(to: folder.appendingPathComponent("ui-\(name).png"))
    }

    private func openFrontAlbum() {
        frontCard.tap()
        let opened = app.navigationBars["제주 가족여행"].waitForExistence(timeout: 5)
        if !opened { shot("fail-open-album") }
        XCTAssertTrue(opened, "앞 카드를 누르면 앨범이 열려야 한다")
    }

    func testTappingFrontCardOpensAlbumAndBackStaysInLibrary() {
        shot("01-library")
        openFrontAlbum()
        XCTAssertTrue(app.staticTexts["album-position"].waitForExistence(timeout: 5))
        shot("02-album")

        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["보관함"].waitForExistence(timeout: 5))
        // 돌아온 뒤 아무것도 하지 않으면 보관함에 그대로 있어야 한다.
        sleep(3)
        XCTAssertTrue(app.navigationBars["보관함"].exists)
        XCTAssertFalse(app.navigationBars["제주 가족여행"].exists)
    }

    func testDraggingDeckDownFlipsToNextAlbumWithoutOpeningIt() {
        let position = app.staticTexts["deck-position"]
        XCTAssertTrue(position.label.hasPrefix("1 /"), position.label)

        let start = frontCard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
        let end = frontCard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
        start.press(forDuration: 0.05, thenDragTo: end)

        sleep(1)
        XCTAssertTrue(app.navigationBars["보관함"].exists, "끌었을 때 앨범이 열리면 안 된다")
        XCTAssertTrue(position.label.hasPrefix("2 /"), position.label)
        shot("03-deck-flipped")
    }

    func testSmallDragSnapsBackWithoutFlipping() {
        let position = app.staticTexts["deck-position"]
        let start = frontCard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
        let end = frontCard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.44))
        start.press(forDuration: 0.3, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)

        sleep(1)
        XCTAssertTrue(app.navigationBars["보관함"].exists)
        XCTAssertTrue(position.label.hasPrefix("1 /"), position.label)
    }

    func testViewerOpensAndRemovalCanBeUndone() {
        openFrontAlbum()
        let before = app.staticTexts["album-position"].label

        app.buttons["carousel-photo-1"].tap()
        let close = app.buttons["닫기"]
        let viewerOpened = close.waitForExistence(timeout: 5)
        if !viewerOpened {
            shot("fail-open-viewer")
            print("UI-TREE-BEGIN\n\(app.debugDescription)\nUI-TREE-END")
        }
        XCTAssertTrue(viewerOpened, "사진을 누르면 뷰어가 열려야 한다")
        let viewerPosition = app.staticTexts["viewer-position"]
        XCTAssertTrue(viewerPosition.waitForExistence(timeout: 5))
        let total = viewerPosition.label
        shot("04-viewer")

        app.buttons["이 앨범에서 빼기"].tap()
        let undo = app.buttons["실행 취소"]
        XCTAssertTrue(undo.waitForExistence(timeout: 3), "빼면 실행 취소가 떠야 한다")
        XCTAssertNotEqual(viewerPosition.label, total)
        shot("05-viewer-undo")

        undo.tap()
        XCTAssertTrue(viewerPosition.waitForExistence(timeout: 3))
        XCTAssertEqual(viewerPosition.label, total, "실행 취소하면 같은 자리로 돌아온다")

        close.tap()
        XCTAssertTrue(app.navigationBars["제주 가족여행"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["album-position"].label, before)
    }

    func testAlbumSwitchesToGridAndOpensPhoto() {
        openFrontAlbum()
        let layout = app.buttons["album-layout"]
        XCTAssertTrue(layout.waitForExistence(timeout: 5))
        // 보기 방식은 앱이 기억한다. 앞선 실행이 남긴 값이 있으면 캐러셀에서 시작하게 맞춘다.
        if !app.staticTexts["album-position"].waitForExistence(timeout: 3) { layout.tap() }
        layout.tap()
        let cell = app.buttons["grid-photo-2"]
        XCTAssertTrue(cell.waitForExistence(timeout: 5), "그리드에 사진이 보여야 한다")
        XCTAssertFalse(app.staticTexts["album-position"].exists)
        shot("31-album-grid")

        cell.tap()
        let position = app.staticTexts["viewer-position"]
        XCTAssertTrue(position.waitForExistence(timeout: 5))
        XCTAssertTrue(position.label.hasPrefix("2 /"), "누른 사진에서 시작한다: \(position.label)")
        app.buttons["닫기"].tap()

        // 캐러셀로 돌려 다른 테스트에 남기지 않는다. 보던 사진 자리에서 이어진다.
        XCTAssertTrue(cell.waitForExistence(timeout: 5))
        layout.tap()
        let caption = app.staticTexts["album-position"]
        XCTAssertTrue(caption.waitForExistence(timeout: 5))
        XCTAssertTrue(caption.label.hasPrefix("2 /"), caption.label)
    }

    func testTabBarSwitchesBetweenLibraryOrganizeAndSearch() {
        let tabs = app.tabBars.firstMatch
        XCTAssertTrue(tabs.buttons["보관함"].exists)

        tabs.buttons["정리"].tap()
        XCTAssertTrue(app.navigationBars["정리"].waitForExistence(timeout: 5))
        let unsorted = app.staticTexts["unsorted-count"]
        let allDone = app.staticTexts["모두 정리했어요"]
        XCTAssertTrue(unsorted.waitForExistence(timeout: 5) || allDone.exists, "미정리 사진이나 완료 안내가 보여야 한다")
        shot("06-organize")

        tabs.buttons["검색"].tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("제주")
        shot("07-search")
        // 미니 바도 앨범 이름을 담고 있으므로 이름으로 시작하는 줄만 찾는다.
        let row = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "제주 가족여행, 사진")).firstMatch
        let found = row.waitForExistence(timeout: 8)
        if !found { print("UI-TREE-BEGIN\n\(app.debugDescription)\nUI-TREE-END") }
        XCTAssertTrue(found, "검색어에 맞는 앨범이 보여야 한다")
        row.tap()
        XCTAssertTrue(app.navigationBars["제주 가족여행"].waitForExistence(timeout: 5))
    }

    /// 보관함 맨 위에 인물 앨범이 먼저 보이고, 누르면 열린다. 카드 더미는 모든 앨범 그대로.
    func testLibraryShowsPersonAlbumsOnTop() {
        let position = app.staticTexts["deck-position"]
        XCTAssertTrue(position.label.hasSuffix("/ 4"), position.label)
        let person = app.buttons.matching(identifier: "library-person").firstMatch
        XCTAssertTrue(person.waitForExistence(timeout: 5), "인물 앨범이 맨 위 줄에 보인다")
        XCTAssertTrue(person.label.hasPrefix("서윤이 성장 앨범"), person.label)
        XCTAssertEqual(app.buttons.matching(identifier: "library-person").count, 1, "인물 앨범만 줄에 오른다")
        shot("08-library-people")
        person.tap()
        XCTAssertTrue(app.navigationBars["서윤이 성장 앨범"].waitForExistence(timeout: 5))
    }

    func testViewerStepsWithButtonsAndMiniBarReturnsToThatPhoto() {
        openFrontAlbum()
        XCTAssertTrue(app.staticTexts["album-summary"].exists)
        app.buttons["carousel-photo-1"].tap()
        let viewerPosition = app.staticTexts["viewer-position"]
        XCTAssertTrue(viewerPosition.waitForExistence(timeout: 5))
        XCTAssertTrue(viewerPosition.label.hasPrefix("1 /"), viewerPosition.label)
        XCTAssertFalse(app.buttons["이전 사진"].isEnabled)

        app.buttons["다음 사진"].tap()
        sleep(1)
        XCTAssertTrue(viewerPosition.label.hasPrefix("2 /"), viewerPosition.label)

        // 슬라이드쇼: 막대가 숨고 혼자 넘어간다. 화면을 누르면 멈춘다.
        app.buttons["슬라이드쇼"].tap()
        sleep(4)
        shot("09-slideshow")
        XCTAssertFalse(app.buttons["닫기"].exists, "슬라이드쇼 중에는 막대가 숨는다")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["닫기"].waitForExistence(timeout: 5))
        XCTAssertTrue(viewerPosition.label.hasPrefix("3 /"), viewerPosition.label)
        let seen = viewerPosition.label

        app.buttons["닫기"].tap()
        XCTAssertTrue(app.navigationBars["제주 가족여행"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()

        // 다른 탭에 가서도 미니 바로 보던 사진에 돌아온다.
        app.tabBars.firstMatch.buttons["정리"].tap()
        let bar = app.buttons["mini-bar"]
        XCTAssertTrue(bar.waitForExistence(timeout: 5), "보던 사진이 있으면 미니 바가 보여야 한다")
        shot("10-mini-bar")
        bar.tap()
        XCTAssertTrue(viewerPosition.waitForExistence(timeout: 5))
        XCTAssertEqual(viewerPosition.label, seen)
        app.buttons["닫기"].tap()
        XCTAssertTrue(app.navigationBars["정리"].waitForExistence(timeout: 5))
    }

    func testHomeShowsRecentlyOpenedAlbum() {
        openFrontAlbum()
        app.navigationBars.buttons.firstMatch.tap()
        app.tabBars.firstMatch.buttons["홈"].tap()
        XCTAssertTrue(app.navigationBars["홈"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["최근 본 앨범"].waitForExistence(timeout: 5))
        shot("11-home")
        let recent = app.buttons.matching(identifier: "recent-album").firstMatch
        XCTAssertTrue(recent.label.contains("제주 가족여행"), recent.label)
        recent.tap()
        XCTAssertTrue(app.navigationBars["제주 가족여행"].waitForExistence(timeout: 5))
    }

    func testPhotoCanBeNamedAndSheetOffersSearch() {
        openFrontAlbum()
        app.buttons["더 보기"].tap()
        let name = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "사진 이름")).firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        if let old = field.value as? String, !old.isEmpty, old != field.placeholderValue {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count))
        }
        field.typeText("Morning")
        app.alerts.buttons["저장"].tap()
        let title = app.staticTexts["photo-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.label, "Morning")
        shot("12-photo-title")

        // 붙인 이름을 지워 예시 데이터를 원래대로 돌려놓는다. 비우면 다시 날짜가 보인다.
        app.buttons["더 보기"].tap()
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 7))
        app.alerts.buttons["저장"].tap()
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertNotEqual(title.label, "Morning")

        // 앨범 선택 시트: 검색 필드가 있고, 이름으로 좁혀진다.
        app.buttons["더 보기"].tap()
        app.buttons["다른 앨범에도 넣기…"].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        shot("13-album-sheet")
        search.tap()
        search.typeText("2015")
        XCTAssertTrue(app.staticTexts["검색 결과"].waitForExistence(timeout: 5)
            || app.staticTexts["검색 결과".uppercased()].exists)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "캠핑 모음")).firstMatch.exists)
    }

    // MARK: Pholio Pro

    /// 앱을 주어진 실행 인자로 다시 켜고 보관함으로 간다.
    private func relaunch(_ arguments: [String]) {
        app.terminate()
        app.launchArguments = ["-seedDemo", "-onboarded", "YES"] + arguments
        app.launch()
        let library = app.tabBars.firstMatch.buttons["보관함"]
        XCTAssertTrue(library.waitForExistence(timeout: 15))
        library.tap()
        XCTAssertTrue(app.navigationBars["보관함"].waitForExistence(timeout: 10))
    }

    private var albumCount: Int {
        let position = app.staticTexts["deck-position"]
        guard position.waitForExistence(timeout: 5) else { return 1 }
        return Int(position.label.split(separator: "/").last?.trimmingCharacters(in: .whitespaces) ?? "") ?? 0
    }

    private func tapNewAlbum() {
        app.navigationBars["보관함"].buttons["새로운 앨범"].tap()
    }

    /// 무료 한도(5개)까지 앨범을 채운다. 만든 앨범 이름을 돌려준다.
    private func fillToFreeLimit() -> [String] {
        var created: [String] = []
        while albumCount < 5 {
            let name = "Pro 테스트 \(created.count + 1)"
            tapNewAlbum()
            let field = app.alerts.textFields.firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 5), "한도 전에는 앨범 만들기 창이 떠야 한다")
            field.typeText(name)
            app.alerts.buttons["만들기"].tap()
            created.append(name)
            sleep(1)
        }
        return created
    }

    private func albumCard(_ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "\(name), 사진")).firstMatch
    }

    /// 테스트가 만든 앨범을 지워 예시 데이터를 원래대로 돌려놓는다. 새 앨범은 늘 맨 앞에 온다.
    /// 지우지 못하면 실패한다. 남은 앨범이 다음 테스트를 망가뜨리기 때문이다.
    private func deleteAlbums(_ names: [String]) {
        for name in names.reversed() {
            // 앨범 카드의 라벨은 "이름, 사진 N장"이다. 미니 바처럼 이름으로 시작하는 다른 버튼과 헷갈리지 않게 한다.
            let card = albumCard(name)
            XCTAssertTrue(card.waitForExistence(timeout: 5), "지울 앨범 '\(name)'이 보여야 한다")
            card.press(forDuration: 1.0)
            let menuItem = app.buttons["앨범 삭제"].firstMatch
            if !menuItem.waitForExistence(timeout: 5) {
                shot("fail-delete-menu")
                for element in app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).allElementsBoundByIndex {
                    print("DELETE candidate:", element.label, element.frame, element.isHittable)
                }
            }
            XCTAssertTrue(menuItem.exists, "길게 누르면 앨범 메뉴가 떠야 한다")
            menuItem.tap()
            // 메뉴 항목과 이름이 같으므로, 확인 창 안의 버튼만 찾는다.
            let dialog = app.sheets.firstMatch.exists ? app.sheets.firstMatch : app.alerts.firstMatch
            let confirm = dialog.buttons["앨범 삭제"]
            if confirm.waitForExistence(timeout: 5) {
                confirm.tap()
            } else {
                app.buttons.matching(NSPredicate(format: "label == %@", "앨범 삭제")).allElementsBoundByIndex.last?.tap()
            }
            let gone = NSPredicate(format: "exists == false")
            expectation(for: gone, evaluatedWith: card)
            waitForExpectations(timeout: 5)
        }
    }

    func testFreeUserHitsAlbumLimitAndSeesPaywall() {
        relaunch(["-forcePro", "NO"])
        let created = fillToFreeLimit()
        tapNewAlbum()
        let headline = app.staticTexts["paywall-headline"]
        XCTAssertTrue(headline.waitForExistence(timeout: 5), "무료 한도를 넘기면 결제 화면이 떠야 한다")
        XCTAssertTrue(headline.label.contains("5개까지"), headline.label)
        XCTAssertTrue(app.buttons["구매 복원"].exists, "구매 복원은 늘 있어야 한다")
        let buy = app.buttons["paywall-buy"]
        XCTAssertTrue(buy.waitForExistence(timeout: 5))
        print("PAYWALL buy button:", buy.label)
        shot("14-paywall")
        app.buttons["닫기"].tap()
        XCTAssertFalse(app.alerts.firstMatch.exists, "결제 화면을 닫으면 앨범 만들기 창이 뜨면 안 된다")
        deleteAlbums(created)
    }

    // MARK: 비밀 앨범

    /// 카드를 길게 눌러 메뉴 항목을 누른다.
    private func cardMenu(_ card: XCUIElement, _ item: String) {
        card.press(forDuration: 1.0)
        let button = app.buttons[item]
        XCTAssertTrue(button.waitForExistence(timeout: 5), "카드 메뉴에 ‘\(item)’이 있어야 한다")
        button.tap()
    }

    func testProUserLocksAlbumThatHidesCoverAndHomeAndOpensAfterCheck() {
        // 시뮬레이터에는 Face ID가 없어서 본인 확인은 통과한 것으로 친다.
        relaunch(["-forcePro", "YES", "-secretAutoUnlock", "YES"])
        cardMenu(frontCard, "앨범 잠그기")
        let locked = app.buttons["제주 가족여행, 잠긴 앨범"]
        XCTAssertTrue(locked.waitForExistence(timeout: 5), "잠근 카드는 사진 수 대신 잠김을 알린다")
        shot("21-secret-card")

        locked.tap()
        XCTAssertTrue(app.navigationBars["제주 가족여행"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["album-position"].waitForExistence(timeout: 5), "확인하면 사진이 보인다")
        app.navigationBars.buttons.firstMatch.tap()

        // 방금 열었어도 홈의 최근 본 앨범에는 나오지 않는다.
        app.tabBars.firstMatch.buttons["홈"].tap()
        XCTAssertTrue(app.navigationBars["홈"].waitForExistence(timeout: 5))
        sleep(1)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "제주 가족여행")).firstMatch.exists)

        app.tabBars.firstMatch.buttons["보관함"].tap()
        cardMenu(locked, "잠금 해제")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "제주 가족여행, 사진")).firstMatch
            .waitForExistence(timeout: 5), "잠금을 풀면 원래 카드로 돌아온다")
    }

    func testFreeUserSeesPaywallWhenLockingAlbum() {
        relaunch(["-forcePro", "NO", "-secretAutoUnlock", "YES"])
        cardMenu(frontCard, "앨범 잠그기")
        let headline = app.staticTexts["paywall-headline"]
        XCTAssertTrue(headline.waitForExistence(timeout: 5), "무료로 잠그려 하면 결제 화면이 뜬다")
        XCTAssertTrue(headline.label.contains("Face ID"), headline.label)
        app.buttons["닫기"].tap()
        XCTAssertFalse(app.buttons["제주 가족여행, 잠긴 앨범"].exists, "무료로는 잠기지 않는다")
    }

    // MARK: 꾹 눌러 끌어 고르기

    func testLongPressAndDragSelectsManyPhotosAndDragFromSelectedDeselects() {
        // 앨범이 없는 빈 저장소로 켜서 보관함의 사진이 모두 정리 탭에 나오게 한다.
        app.terminate()
        app.launchArguments = ["-inMemoryStore", "YES"]
        app.launch()
        app.tabBars.firstMatch.buttons["정리"].tap()
        let cells = app.buttons.matching(identifier: "unsorted-photo")
        XCTAssertTrue(cells.firstMatch.waitForExistence(timeout: 15))
        XCTAssertGreaterThanOrEqual(cells.count, 6, "시뮬레이터 보관함에 사진이 6장 이상 있어야 한다")

        // 첫 칸을 꾹 누른 채 둘째 줄 둘째 칸(다섯째)까지 끈다.
        cells.element(boundBy: 0).press(forDuration: 0.6, thenDragTo: cells.element(boundBy: 4))
        XCTAssertTrue(app.navigationBars["5장 선택됨"].waitForExistence(timeout: 5), "지나간 다섯 장이 골라져야 한다")
        shot("22-drag-select")

        // 골라 둔 둘째 칸에서 시작해 셋째 칸까지 끌면 그 두 장이 풀린다.
        cells.element(boundBy: 1).press(forDuration: 0.6, thenDragTo: cells.element(boundBy: 2))
        XCTAssertTrue(app.navigationBars["3장 선택됨"].waitForExistence(timeout: 5), "고른 칸에서 시작하면 푼다")

        // 짧게 누르면 예전처럼 한 장만 바뀐다.
        cells.element(boundBy: 5).tap()
        XCTAssertTrue(app.navigationBars["4장 선택됨"].waitForExistence(timeout: 5))
    }

    func testTappingOrganizePhotoOpensViewerWhereItCanBeSelected() {
        app.terminate()
        app.launchArguments = ["-inMemoryStore", "YES"]
        app.launch()
        app.tabBars.firstMatch.buttons["정리"].tap()
        let cells = app.buttons.matching(identifier: "unsorted-photo")
        XCTAssertTrue(cells.firstMatch.waitForExistence(timeout: 15))

        // 고르는 중이 아니면 사진을 눌러 크게 본다.
        cells.element(boundBy: 1).tap()
        let position = app.staticTexts["organize-viewer-position"]
        XCTAssertTrue(position.waitForExistence(timeout: 5), "사진을 누르면 크게 보여야 한다")
        XCTAssertTrue(position.label.hasPrefix("2 /"), "누른 사진에서 시작한다: \(position.label)")
        shot("23-organize-viewer")
        // 지우기 버튼은 있기만 확인한다. 누르면 시뮬레이터 예시 사진이 지워져 다른 테스트가 깨진다.
        XCTAssertEqual(app.buttons["organize-viewer-delete"].label, "1장 삭제")

        // 크게 보면서 고르고 닫으면 정리 탭에 그대로 골라져 있다.
        app.buttons["organize-viewer-select"].tap()
        app.buttons["닫기"].tap()
        XCTAssertTrue(app.navigationBars["1장 선택됨"].waitForExistence(timeout: 5))

        // 고르는 중에는 사진을 누르면 고른다. 동그라미는 언제나 고른다.
        cells.element(boundBy: 2).tap()
        XCTAssertTrue(app.navigationBars["2장 선택됨"].waitForExistence(timeout: 5))
        let delete = app.buttons["organize-delete"]
        XCTAssertTrue(delete.exists, "고르면 아래 바에 지우기 버튼이 보인다")
        XCTAssertEqual(delete.label, "2장 삭제")
        XCTAssertTrue(app.buttons["2장 앨범에 넣기"].exists, "앨범에 넣기는 그대로 주 동작")
        app.buttons.matching(identifier: "unsorted-select").element(boundBy: 2).tap()
        XCTAssertTrue(app.navigationBars["1장 선택됨"].waitForExistence(timeout: 5))
    }

    func testOrganizeSortsOldestFirst() {
        app.terminate()
        app.launchArguments = ["-inMemoryStore", "YES"]
        app.launch()
        app.tabBars.firstMatch.buttons["정리"].tap()
        XCTAssertTrue(app.buttons.matching(identifier: "unsorted-photo").firstMatch.waitForExistence(timeout: 15))
        let count = app.staticTexts["unsorted-count"].label
        let sort = app.buttons["organize-sort"]
        XCTAssertTrue(sort.waitForExistence(timeout: 5))

        // 고른 순서가 메뉴에 보이고, 사진 수는 그대로다. 끝에 최신순으로 돌려 다른 테스트에 남기지 않는다.
        for order in ["오래된 순", "최신순"] {
            // 메뉴가 닫히는 동안에는 눌리지 않는다.
            wait(for: [expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: sort)], timeout: 5)
            sort.tap()
            // 정렬 버튼도 같은 이름을 달 수 있어 메뉴 항목만 누른다.
            app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != %@", order, "organize-sort")).firstMatch.tap()
            let shown = expectation(for: NSPredicate(format: "label CONTAINS %@", order), evaluatedWith: sort)
            wait(for: [shown], timeout: 5)
            XCTAssertEqual(app.staticTexts["unsorted-count"].label, count, "순서만 바뀌고 사진 수는 같다")
            if order == "오래된 순" { shot("30-organize-sort") }
        }
    }

    // MARK: 인물

    private func openOrganize() {
        app.tabBars.firstMatch.buttons["정리"].tap()
        XCTAssertTrue(app.navigationBars["정리"].waitForExistence(timeout: 10))
    }

    /// 처음 켜면 안내를 보고, "시작하기"로 사진 권한과 인물 찾기를 한 번에 켠다.
    func testFirstLaunchTurnsOnPeopleFromOnboarding() {
        app.terminate()
        app.resetAuthorizationStatus(for: .photos)
        app.launchArguments = ["-seedDemo", "-onboarded", "NO", "-forcePro", "NO", "-peopleReset", "YES"]
        app.launch()
        XCTAssertTrue(app.staticTexts["onboarding-title"].waitForExistence(timeout: 10), "처음 켜면 안내가 뜬다")
        shot("30-onboarding")
        app.buttons["onboarding-start"].tap()
        allowFullPhotoAccess()
        XCTAssertTrue(app.staticTexts["onboarding-title"].waitForNonExistence(timeout: 5))
        openOrganize()
        XCTAssertTrue(app.staticTexts["인물"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["people-enable"].exists, "안내에서 시작하면 인물 찾기가 켜져 있다")
    }

    /// 홈 맨 위 "내 사람들": 인물 앨범과 이어진 사람의 얼굴을 누르면 그 사람의 앨범이 열린다.
    func testHomeShowsMyPeopleAndOpensTheirAlbum() {
        relaunch(["-forcePro", "NO", "-peopleDemo", "YES", "-people.enabled", "YES"])
        app.tabBars.firstMatch.buttons["홈"].tap()
        // 예시 인물 하나가 예시 인물 앨범("서윤이 성장 앨범")과 사진이 겹쳐 저절로 이어진다.
        let person = app.buttons.matching(identifier: "home-person").firstMatch
        XCTAssertTrue(person.waitForExistence(timeout: 20), "이어진 사람이 홈 맨 위에 보인다")
        XCTAssertTrue(person.label.contains("서윤이 성장 앨범"), person.label)
        shot("31-home-people")
        person.tap()
        XCTAssertTrue(app.navigationBars["서윤이 성장 앨범"].waitForExistence(timeout: 5), "그 사람의 앨범이 열린다")
    }

    /// 인물 찾기를 켰지만 아직 아무도 못 찾았을 때도 얼굴 데이터를 끄고 지우는 길이 있어야 한다(처음 켤 때 안내의 약속).
    /// 홈에는 빈 화면 대신 인물 진행과 안내가 보인다.
    func testPeopleSettingsAreReachableBeforeAnyoneIsFound() {
        relaunch(["-forcePro", "NO", "-peopleReset", "YES", "-people.enabled", "YES"])
        app.tabBars.firstMatch.buttons["홈"].tap()
        XCTAssertTrue(app.staticTexts["people-hint"].waitForExistence(timeout: 15), "홈 맨 위에 인물 안내가 보인다")
        shot("32-home-people-setup")

        // 홈 설정 → 인물 찾기
        app.buttons["settings-button"].tap()
        let people = app.buttons["settings-people"]
        XCTAssertTrue(people.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["settings-privacy"].exists, "앱 안에서 개인정보 처리방침을 볼 수 있다")
        XCTAssertTrue(app.buttons["settings-support"].exists, "설정에 문의하기가 보인다")
        shot("33-settings")
        people.tap()
        XCTAssertTrue(app.switches["people-toggle"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["settings-privacy"].tap()
        XCTAssertTrue(app.staticTexts["Pholio 개인정보 처리방침"].waitForExistence(timeout: 5))
        shot("34-privacy")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["완료"].tap()

        // 정리 탭 인물 섹션의 설정
        openOrganize()
        let gear = app.buttons["people-settings"]
        XCTAssertTrue(gear.waitForExistence(timeout: 10), "켜져 있으면 찾은 사람이 없어도 인물 설정이 보인다")
        gear.tap()
        XCTAssertTrue(app.switches["people-toggle"].waitForExistence(timeout: 5))
        app.buttons["완료"].tap()
    }

    /// 인물 찾기는 무료로도 켠다.
    func testFreeUserTurnsOnPeopleAfterConsent() {
        relaunch(["-forcePro", "NO", "-peopleReset", "YES"])
        openOrganize()
        let enable = app.buttons["people-enable"]
        XCTAssertTrue(enable.waitForExistence(timeout: 10), "켜기 전에는 켜는 카드가 보인다")
        enable.tap()
        let agree = app.buttons["people-consent"]
        XCTAssertTrue(agree.waitForExistence(timeout: 5), "처음 켤 때 동의 화면을 띄운다")
        XCTAssertTrue(app.staticTexts["기기 안에서만 분석해요"].exists)
        shot("24-people-consent")
        agree.tap()
        XCTAssertTrue(enable.waitForNonExistence(timeout: 5), "동의하면 켜진다")
    }

    /// 뺀 사진이 예시 인물 앨범에도 들어 있으면 앨범에서도 뺄지 묻는다. 예시 앨범과 이어졌는지에 따라 안 뜰 수도 있다.
    private func answerAlbumQuestion(_ answer: String) {
        let button = app.alerts.buttons[answer]
        if button.waitForExistence(timeout: 2) { button.tap() }
    }

    func testPeopleCanBeNamedCorrectedAndMerged() {
        relaunch(["-forcePro", "YES", "-peopleDemo", "YES", "-people.enabled", "YES"])
        openOrganize()
        let all = app.buttons["people-all"]
        XCTAssertTrue(all.waitForExistence(timeout: 15), "찾은 사람이 있으면 자동 분류에 인물 입구가 보인다")
        all.tap()
        let cells = app.buttons.matching(identifier: "person-cell")
        XCTAssertTrue(cells.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(cells.count, 2)
        shot("25-people-list")

        // 사진이 많은 사람(6장)을 열어 이름을 붙인다. 순서는 이름(예시 인물 앨범과 이어지며 붙음)에 따라 바뀌므로 사진 수로 찾는다.
        cells.matching(NSPredicate(format: "label CONTAINS %@", "사진 6장")).firstMatch.tap()
        let photos = app.buttons.matching(identifier: "person-photo")
        XCTAssertTrue(photos.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(photos.count, 6)
        app.buttons["person-menu"].tap()
        app.buttons["이름 지정"].tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        // 예시 인물 앨범과 이어지며 앨범 이름이 먼저 붙어 있을 수 있다. 지우고 새로 적는다.
        let current = (field.value as? String) ?? ""
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count) + "서윤")
        app.alerts.buttons["저장"].tap()
        XCTAssertTrue(app.navigationBars["서윤"].waitForExistence(timeout: 5), "이름이 붙는다")

        // 두 장을 골라 "이 사람 아님"으로 뺀다.
        app.buttons["person-select"].tap()
        photos.element(boundBy: 0).tap()
        photos.element(boundBy: 1).tap()
        shot("26-person-detail")
        app.buttons["person-not-this"].tap()
        answerAlbumQuestion("앨범에서도 빼기")
        let fewer = NSPredicate(format: "count == 4")
        expectation(for: fewer, evaluatedWith: photos)
        waitForExpectations(timeout: 5)

        // 실행 취소하면 두 장이 돌아온다. 다시 빼고 이어 간다.
        let undo = app.buttons["실행 취소"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "\"이 사람 아님\" 뒤에 실행 취소 배너가 뜬다")
        undo.tap()
        expectation(for: NSPredicate(format: "count == 6"), evaluatedWith: photos)
        waitForExpectations(timeout: 5)
        app.buttons["person-select"].tap()
        photos.element(boundBy: 0).tap()
        photos.element(boundBy: 1).tap()
        app.buttons["person-not-this"].tap()
        answerAlbumQuestion("앨범에는 두기")
        expectation(for: fewer, evaluatedWith: photos)
        waitForExpectations(timeout: 5)

        // 인물 전체에서 다른 사람을 서윤에게 합친다.
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(cells.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(cells.count, 2)
        // 선택 모드에서 두 사람을 골라 한 번에 합친다.
        app.buttons["people-select"].tap()
        let merge = app.buttons["people-merge-selected"]
        XCTAssertTrue(merge.waitForExistence(timeout: 5))
        XCTAssertFalse(merge.isEnabled, "한 명 이하로는 합칠 수 없다")
        cells.element(boundBy: 0).tap()
        cells.element(boundBy: 1).tap()
        XCTAssertTrue(merge.isEnabled)
        shot("28-people-multiselect")
        merge.tap()
        let targets = app.buttons.matching(identifier: "merge-target")
        XCTAssertTrue(targets.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(targets.count, 2, "고른 두 사람 가운데 남길 사람을 고른다")
        XCTAssertTrue(targets.firstMatch.label.contains("서윤"), "이름 있는 사람이 맨 위(추천)")
        // 다른 사람도 예시 인물 앨범("서윤이 성장 앨범")과 이어져 이름이 있을 수 있다. 직접 이름 붙인 서윤을 남긴다.
        targets.matching(NSPredicate(format: "label CONTAINS %@ AND NOT (label CONTAINS %@)", "서윤", "성장 앨범")).firstMatch.tap()
        app.buttons["합치기"].tap()
        // 합친 뒤 같은 시트에서 기존 앨범에도 넣을지 묻는다.
        XCTAssertTrue(app.navigationBars["앨범에도 넣을까요?"].waitForExistence(timeout: 5), "합친 뒤 앨범 고르기로 넘어간다")
        XCTAssertTrue(app.buttons["새로운 앨범…"].exists)
        shot("29-people-merge-albums")
        app.buttons["albums-skip"].tap()
        let one = NSPredicate(format: "count == 1")
        expectation(for: one, evaluatedWith: cells)
        waitForExpectations(timeout: 5)
        XCTAssertTrue(app.staticTexts["서윤"].exists, "남긴 사람의 이름이 남는다")
    }

    func testProUserHasNoAlbumLimit() {
        relaunch(["-forcePro", "YES"])
        let created = fillToFreeLimit()
        tapNewAlbum()
        XCTAssertTrue(app.alerts["새로운 앨범"].waitForExistence(timeout: 5), "Pro는 한도 없이 앨범을 만든다")
        XCTAssertFalse(app.staticTexts["paywall-headline"].exists)
        app.alerts.buttons["취소"].tap()

        app.tabBars.firstMatch.buttons["홈"].tap()
        XCTAssertTrue(app.buttons["pro-button"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["pro-button"].label, "Pholio Pro 사용 중")
        app.tabBars.firstMatch.buttons["보관함"].tap()
        deleteAlbums(created)
    }

    func testHomeTeasesMemoriesForFreeUsers() {
        // 예시 사진 가운데 2012년 8월 9일 사진이 있어, 이날로 맞추면 "N년 전 오늘"이 생긴다.
        relaunch(["-forcePro", "NO", "-today", "2018-08-09"])
        app.tabBars.firstMatch.buttons["홈"].tap()
        let locked = app.buttons["locked-feature"]
        XCTAssertTrue(locked.waitForExistence(timeout: 10), "무료 사용자에게는 추천이 잠긴 카드로 보여야 한다")
        XCTAssertTrue(locked.label.contains("년 전"), locked.label)
        shot("15-home-locked")
        locked.tap()
        let headline = app.staticTexts["paywall-headline"]
        XCTAssertTrue(headline.waitForExistence(timeout: 5))
        XCTAssertTrue(headline.label.contains("몇 년 전 오늘"), headline.label)
        app.buttons["닫기"].tap()
    }

    /// 아래 사진 줄을 끌면 가운데 온 사진이 고른 사진이 된다. 캐러셀을 넘기면 줄이 따라온다.
    func testFilmstripScrubSelectsPhoto() {
        openFrontAlbum()
        let position = app.staticTexts["album-position"]
        XCTAssertTrue(position.waitForExistence(timeout: 5))
        XCTAssertTrue(position.label.hasPrefix("1 / 3"), position.label)

        // 줄을 왼쪽으로 끝까지 끌면 마지막(세 번째) 사진이 가운데 온다.
        let strip = app.scrollViews["filmstrip"]
        XCTAssertTrue(strip.exists)
        let start = strip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: -160, dy: 0)),
                    withVelocity: .slow, thenHoldForDuration: 0.2)
        sleep(1)
        XCTAssertTrue(position.label.hasPrefix("3 / 3"), "끌어서 고른 사진이 지금 사진이 되어야 한다: \(position.label)")
        XCTAssertTrue(app.buttons["strip-photo-3"].isSelected)
        // 글자만이 아니라 위 캐러셀도 세 번째 사진을 가운데에 보여야 한다.
        let screenMid = app.windows.firstMatch.frame.midX
        XCTAssertEqual(app.buttons["carousel-photo-3"].frame.midX, screenMid, accuracy: 4, "캐러셀이 고른 사진으로 옮겨 가야 한다")
        shot("21-filmstrip-scrub")

        // 캐러셀을 오른쪽으로 넘기면(이전 사진) 줄의 선택도 따라온다.
        app.buttons["carousel-photo-3"].swipeRight()
        sleep(1)
        XCTAssertTrue(position.label.hasPrefix("2 / 3"), position.label)
        XCTAssertTrue(app.buttons["strip-photo-2"].isSelected, "캐러셀을 넘기면 줄의 선택도 바뀌어야 한다")
        XCTAssertEqual(app.buttons["carousel-photo-2"].frame.midX, screenMid, accuracy: 4)

        // 누르기도 그대로 된다.
        app.buttons["strip-photo-1"].tap()
        sleep(1)
        XCTAssertTrue(position.label.hasPrefix("1 / 3"), position.label)
    }

    // MARK: 자동 분류

    func testProAutoClassifySuggestionCreatesAlbum() {
        // 시뮬레이터는 얼굴을 찾지 못하므로 예시 사람으로 인물 앨범 제안을 만든다.
        relaunch(["-forcePro", "YES", "-autoMinimum", "1", "-peopleDemo", "YES", "-people.enabled", "YES"])
        app.tabBars.firstMatch.buttons["정리"].tap()
        // 새 앨범을 만드는 제안을 고른다(이미 있는 예시 앨범을 바꾸지 않도록).
        let card = app.buttons.matching(identifier: "auto-suggestion")
            .matching(NSPredicate(format: "label CONTAINS %@", "누구예요?")).firstMatch
        let appeared = card.waitForExistence(timeout: 15)
        if !appeared {
            shot("fail-auto")
            for element in app.buttons.matching(identifier: "auto-suggestion").allElementsBoundByIndex {
                print("AUTO card:", element.label)
            }
            print("UI-TREE-BEGIN\n\(app.debugDescription)\nUI-TREE-END")
        }
        XCTAssertTrue(appeared, "Pro는 정리 탭에서 자동 분류 제안을 본다")
        shot("19-auto-classify")
        card.tap()

        // 이름 칸에 바로 적을 수 있다. 이름을 적기 전에는 만들 수 없다.
        let title = app.textFields["auto-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        let apply = app.buttons["auto-apply"]
        XCTAssertFalse(apply.isEnabled, "이름을 적기 전에는 앨범을 만들 수 없다")
        let name = "하온"
        title.typeText(name)
        // 한글 입력은 글자를 조합한 뒤에 값이 넘어와 버튼 문구가 조금 늦게 바뀐다.
        let named = expectation(for: NSPredicate(format: "label CONTAINS %@", "‘하온’ 앨범 만들기"), evaluatedWith: apply)
        wait(for: [named], timeout: 5)
        XCTAssertTrue(apply.isEnabled, apply.label)
        shot("20-auto-review")
        apply.tap()

        app.tabBars.firstMatch.buttons["보관함"].tap()
        let created = albumCard(name)
        XCTAssertTrue(created.waitForExistence(timeout: 5), "제안대로 새 앨범 '\(name)'이 생겨야 한다")
        deleteAlbums([name])
    }

    /// 무료는 인물 앨범을 한 사람까지. 예시 인물 하나가 예시 인물 앨범과 이어지면, 다른 사람의 앨범을 만들려 할 때 결제 화면을 띄운다.
    func testFreeUserGetsOnePersonAlbumThenPaywall() {
        relaunch(["-forcePro", "NO", "-autoMinimum", "1", "-peopleDemo", "YES", "-people.enabled", "YES"])
        app.tabBars.firstMatch.buttons["정리"].tap()
        let ask = app.buttons.matching(identifier: "auto-suggestion")
            .matching(NSPredicate(format: "label CONTAINS %@", "누구예요?")).firstMatch
        XCTAssertTrue(ask.waitForExistence(timeout: 15), "무료도 인물 제안을 본다")
        XCTAssertTrue(app.buttons["people-all"].exists, "무료도 인물 화면을 연다")
        ask.tap()
        let headline = app.staticTexts["paywall-headline"]
        XCTAssertTrue(headline.waitForExistence(timeout: 5), "두 번째 사람의 앨범은 Pro")
        XCTAssertTrue(headline.label.contains("1명까지"), headline.label)
        app.buttons["닫기"].tap()
    }

    /// 앨범 메뉴의 "표지 바꾸기"로 표지를 고르고, 첫 사진으로 되돌린다.
    func testCoverCanBeChosenAndReset() {
        openFrontAlbum()
        app.buttons["더 보기"].tap()
        let change = app.buttons["표지 바꾸기…"]
        XCTAssertTrue(change.waitForExistence(timeout: 5))
        change.tap()

        let first = app.buttons["cover-photo-1"]
        let second = app.buttons["cover-photo-2"]
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        XCTAssertTrue(first.isSelected, "처음에는 첫 사진이 표지다")
        XCTAssertFalse(app.buttons["cover-reset"].exists, "직접 고른 표지가 없으면 되돌리기도 없다")
        shot("18-cover-picker")
        second.tap()

        // 고르면 닫힌다. 다시 열면 두 번째 사진이 표지로 표시된다.
        XCTAssertTrue(app.navigationBars["제주 가족여행"].waitForExistence(timeout: 5))
        openCoverPicker()
        XCTAssertTrue(app.buttons["cover-photo-2"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["cover-photo-2"].isSelected)
        XCTAssertFalse(app.buttons["cover-photo-1"].isSelected)

        // 되돌리기: 다시 첫 사진이 표지가 된다(예시 데이터도 원래대로).
        app.buttons["cover-reset"].tap()
        XCTAssertTrue(app.navigationBars["제주 가족여행"].waitForExistence(timeout: 5))
        openCoverPicker()
        XCTAssertTrue(app.buttons["cover-photo-1"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["cover-photo-1"].isSelected)
        XCTAssertFalse(app.buttons["cover-reset"].exists)
        app.buttons["닫기"].tap()
    }

    /// 앨범의 더 보기 메뉴에서 표지 고르기를 연다. 표지 시트가 막 닫힌 직후에는 메뉴가 늦게 뜰 수 있어 기다린다.
    private func openCoverPicker() {
        let more = app.buttons["더 보기"]
        XCTAssertTrue(more.waitForExistence(timeout: 5))
        more.tap()
        let change = app.buttons["표지 바꾸기…"]
        if !change.waitForExistence(timeout: 3) { more.tap() }
        XCTAssertTrue(change.waitForExistence(timeout: 5))
        change.tap()
    }

    /// 결제 화면의 버튼은 모두 같은 높이여야 한다(가격을 불러온 때와 못 불러온 때 모두).
    func testPaywallButtonsShareOneHeight() {
        for unavailable in [false, true] {
            relaunch(["-forcePro", "NO"] + (unavailable ? ["-storeUnavailable", "YES"] : []))
            app.tabBars.firstMatch.buttons["홈"].tap()
            app.buttons["pro-button"].tap()
            let primary = app.buttons[unavailable ? "paywall-reload" : "paywall-buy"]
            let restore = app.buttons["paywall-restore"]
            XCTAssertTrue(primary.waitForExistence(timeout: 5))
            XCTAssertTrue(restore.exists)
            print("PAYWALL heights:", primary.frame.height, restore.frame.height, "widths:", primary.frame.width, restore.frame.width)
            XCTAssertEqual(primary.frame.height, restore.frame.height, accuracy: 0.5)
            XCTAssertEqual(primary.frame.width, restore.frame.width, accuracy: 0.5)
            XCTAssertGreaterThanOrEqual(restore.frame.height, 44, "누르기 쉬운 크기(44pt 이상)")
            shot(unavailable ? "17-paywall-unavailable" : "16-paywall-buttons")
            app.buttons["닫기"].tap()
        }
    }
}

