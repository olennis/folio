import XCTest
@testable import PhotoAlbum

/// 카드 더미를 놓을 때 손가락 속도를 이어받는 값.
final class MotionTests: XCTestCase {
    func testRelativeVelocityIsFingerSpeedOverRemainingDistance() {
        // 100pt 끌고 260pt까지 가야 하는데 초당 800pt로 내려가고 있으면 남은 거리의 5배/초.
        XCTAssertEqual(Motion.relativeVelocity(800, from: 100, to: 260), 5, accuracy: 0.001)
        // 제자리(0)로 돌아갈 때 위로(−) 움직이고 있으면 목표 쪽이라 양수.
        XCTAssertEqual(Motion.relativeVelocity(-200, from: 40, to: 0), 5, accuracy: 0.001)
    }

    func testRelativeVelocityGuardsAgainstTinyDistanceAndSpikes() {
        XCTAssertEqual(Motion.relativeVelocity(5_000, from: 259.5, to: 260), 0, "남은 거리가 거의 없으면 0")
        XCTAssertEqual(Motion.relativeVelocity(100_000, from: 0, to: 260), 30, "아주 빠르게 던져도 한 번에 튀어 나가지 않게 자른다")
        XCTAssertEqual(Motion.relativeVelocity(-100_000, from: 0, to: 260), -10)
    }
}
