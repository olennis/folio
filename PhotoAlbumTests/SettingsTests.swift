import XCTest
@testable import PhotoAlbum

/// 앱 설정과 개인정보 처리방침.
final class SettingsTests: XCTestCase {
    /// 처리방침은 앱에 들어 있고, 심사(5.1.1·5.1.2)가 보는 내용을 모두 적는다.
    func testPrivacyPolicyIsBundledAndCoversFaceData() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: PolicyDocument.resource, withExtension: "md"))
        let text = try String(contentsOf: url, encoding: .utf8)
        for phrase in ["얼굴", "특징값", "iPhone 안에서만", "백업에서 제외", "지우는 방법", "Apple 지도", "결제", "문의"] {
            XCTAssertTrue(text.contains(phrase), "처리방침에 ‘\(phrase)’이 있어야 한다")
        }
        let blocks = PolicyDocument.load()
        XCTAssertGreaterThan(blocks.count, 10)
        guard case .title = blocks.first else { return XCTFail("첫 줄은 제목") }
    }

    func testPolicyParserReadsHeadingsBulletsAndParagraphs() {
        let blocks = PolicyDocument.parse("# 제목\n\n## 소제목\n- 글머리\n문단")
        XCTAssertEqual(blocks.count, 4)
        if case .title(let t) = blocks[0] { XCTAssertEqual(t, "제목") } else { XCTFail() }
        if case .heading(let t) = blocks[1] { XCTAssertEqual(t, "소제목") } else { XCTFail() }
        if case .bullet(let t) = blocks[2] { XCTAssertEqual(t, "글머리") } else { XCTFail() }
        if case .paragraph(let t) = blocks[3] { XCTAssertEqual(t, "문단") } else { XCTFail() }
    }

    /// 설정의 "문의하기"는 이 주소가 있을 때만 보인다.
    func testSupportLinkOpensMailToContactEmail() throws {
        let url = try XCTUnwrap(AppLinks.support)
        XCTAssertEqual(url.scheme, "mailto")
        XCTAssertEqual(url.absoluteString, "mailto:olennis0217@gmail.com")
    }

    func testVersionShowsMarketingAndBuildNumber() {
        XCTAssertTrue(SettingsView.version.contains("("), SettingsView.version)
    }
}

/// 캡처용 "일부만 허용" 안내 숨기기. 실행 인자 `-hideLimitedAccessNotice YES`가 이 값을 켠다(DEBUG 전용).
final class LimitedNoticeCaptureTests: XCTestCase {
    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: AccessBanner.hideLimitedNoticeKey)
    }

    func testNoticeShowsUnlessCaptureOptionIsOn() {
        UserDefaults.standard.removeObject(forKey: AccessBanner.hideLimitedNoticeKey)
        XCTAssertFalse(AccessBanner.hidesLimitedNotice, "기본은 안내를 보인다")
        UserDefaults.standard.set(true, forKey: AccessBanner.hideLimitedNoticeKey)
        XCTAssertTrue(AccessBanner.hidesLimitedNotice, "캡처 옵션을 켜면 숨긴다")
    }
}

/// 얼굴 찾기 진행 문구(첫 가치까지 걸리는 시간 알리기).
final class PeopleProgressTests: XCTestCase {
    func testRemainingTimeIsRoundedForPeople() {
        XCTAssertEqual(PeopleProgress.remaining(300), "곧 끝나요", "30초")
        XCTAssertEqual(PeopleProgress.remaining(7_060), "약 12분 남음", "706초 → 12분(올림)")
        XCTAssertTrue(PeopleProgress.remaining(30_000).hasPrefix("약 50분"), PeopleProgress.remaining(30_000))
        XCTAssertTrue(PeopleProgress.remaining(90_000).contains("시간"), PeopleProgress.remaining(90_000))
        XCTAssertEqual(PeopleProgress.remaining(-5), "곧 끝나요")
    }

    func testProgressTextShowsCountsAndEstimate() {
        let text = PeopleProgress.text(done: 1_240, total: 8_300)
        XCTAssertTrue(text.contains("1,240/8,300장"), text)
        XCTAssertTrue(text.contains("약 12분 남음"), text)
    }
}

final class JosaTests: XCTestCase {
    func testParticleFollowsFinalConsonant() {
        XCTAssertEqual("서윤" + Josa.과와("서윤"), "서윤과")
        XCTAssertEqual("하온" + Josa.과와("하온"), "하온과")
        XCTAssertEqual("지아" + Josa.과와("지아"), "지아와")
        XCTAssertEqual(Josa.을를("엄마"), "를")
        XCTAssertEqual(Josa.이가("민준"), "이")
        XCTAssertEqual(Josa.은는("아빠"), "는")
        XCTAssertEqual(Josa.으로로("서울"), "로", "ㄹ 받침 뒤에는 로")
        XCTAssertEqual(Josa.으로로("부산"), "으로")
        XCTAssertEqual(Josa.으로로("제주"), "로")
    }

    func testUnknownEndingShowsBothForms() {
        XCTAssertEqual(Josa.과와("Mia"), "과(와)")
        XCTAssertEqual(Josa.을를(""), "을(를)")
        XCTAssertEqual(Josa.과와("2반"), "과")
        XCTAssertEqual(Josa.과와("3"), "과", "삼: 받침 있음")
        XCTAssertEqual(Josa.과와("2"), "와", "이: 받침 없음")
    }
}
