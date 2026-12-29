import XCTest
@testable import PhotoAlbum

/// 실제 얼굴(LFW 10명 × 20장 + 낯선 얼굴 50명)로 묶기 정밀도·재현율을 잰다. Chinese Whispers는 비교용.
/// 임베딩은 tools/model-conversion/cluster_set.py가 변환한 Core ML 모델로 만들었다.
final class PeopleClusterAccuracyTests: XCTestCase {
    private struct Face: Decodable {
        let person: Int
        let embedding: [Float]
    }

    func testPrecisionAndRecallOnRealFaces() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "cluster-set", withExtension: "json"))
        let faces = try JSONDecoder().decode([Face].self, from: Data(contentsOf: url))
        let vectors = faces.map(\.embedding), truth = faces.map(\.person)

        var lines: [String] = []
        for threshold: Float in [0.5, 0.55, 0.6] {
            let labels = ChineseWhispersClusterer(threshold: threshold).cluster(vectors)
            let m = ClusterMetrics.pairwise(predicted: labels, truth: truth)
            // 2장 이상 묶인 사람(앱에 보이는 사람) 수.
            let shown = Dictionary(grouping: labels, by: { $0 }).values.filter { $0.count >= 2 }.count
            lines.append(String(format: "임계값 %.2f: 정밀도 %.3f, 재현율 %.3f, 보이는 사람 %d명", threshold, m.precision, m.recall, shown))
            // 측정값보다 조금 낮게 잡은 바닥. 0.6에서는 Chinese Whispers가 닮은 두 사람을 이어 붙이는 일이 있어
            // 정밀도가 떨어진다(dlib 원본도 같다: LFW 표본 5개 평균 0.80). 0.5에서는 거의 섞이지 않는다.
            switch threshold {
            case 0.5:
                XCTAssertGreaterThan(m.precision, 0.97)
                XCTAssertGreaterThan(m.recall, 0.95)
            case 0.6:
                XCTAssertGreaterThan(m.precision, 0.7)
                XCTAssertGreaterThan(m.recall, 0.95)
            default:
                break
            }
        }
        // 앱이 쓰는 평균 연결. LFW는 같은 사람 사진도 조명·나이가 제각각이라 0.45에서는 한 사람이 둘쯤으로 나뉜다
        // (재현율 0.5). 실제 보관함에서 닮은 가족이 섞이지 않게 정밀도를 우선한 값이다.
        for threshold: Float in [0.45, 0.5, 0.55] {
            let labels = AverageLinkageClusterer(threshold: threshold).cluster(vectors)
            let m = ClusterMetrics.pairwise(predicted: labels, truth: truth)
            lines.append(String(format: "평균 연결 %.2f: 정밀도 %.3f, 재현율 %.3f", threshold, m.precision, m.recall))
            XCTAssertGreaterThan(m.precision, 0.99)
            if threshold == AverageLinkageClusterer().threshold { XCTAssertGreaterThan(m.recall, 0.45) }
        }
        print("인물 묶기 정확도 (얼굴 \(faces.count)개)\n" + lines.joined(separator: "\n"))
    }

    /// 닮은 두 사람이 있는 가족 사진에서 "같은 사진 속 두 얼굴은 다른 사람" 규칙의 전후를 잰다.
    ///
    /// LFW에는 형제도 단체 사진도 없어 만들어 쓴다. 네 사람을 가족으로 뽑아 한 사람의 임베딩을 다른 사람 쪽으로 평행 이동해
    /// 평균 거리를 0.47(실제 보관함의 두 아이가 합쳐지기 시작한 값)로 맞추고, 얼굴의 일부를 가족 사진으로 묶는다.
    /// 실제 아이 얼굴이 아니므로 절대값이 아니라 규칙 전후의 차이만 본다.
    func testSamePhotoRuleKeepsLookalikesApart() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "cluster-set", withExtension: "json"))
        let faces = try JSONDecoder().decode([Face].self, from: Data(contentsOf: url))
        let truth = faces.map(\.person)
        let plain = AverageLinkageClusterer().cluster(faces.map(\.embedding))

        var lines: [String] = []
        for share in [0.1, 0.3, 0.6] {
            var before = (precision: 0.0, recall: 0.0, worst: 1.0), after = before
            let rounds = 12
            for seed in 0..<rounds {
                var rng = SplitMix64(seed: UInt64(seed))
                let family = Array(Array(0..<10).shuffled(using: &rng).prefix(4))
                let vectors = Self.lookalikes(faces, family[0], family[1], distance: 0.47)
                let photos = Self.familyPhotos(truth, family: family, share: share, rng: &rng)
                let old = ClusterMetrics.pairwise(predicted: AverageLinkageClusterer().cluster(vectors), truth: truth)
                let new = ClusterMetrics.pairwise(predicted: AverageLinkageClusterer().cluster(vectors, photos: photos), truth: truth)
                before = (before.precision + old.precision, before.recall + old.recall, min(before.worst, old.precision))
                after = (after.precision + new.precision, after.recall + new.recall, min(after.worst, new.precision))
                // 닮은 사람이 없으면 규칙이 결과를 바꾸지 않는다.
                XCTAssertEqual(ClusterMetrics.pairwise(predicted: AverageLinkageClusterer().cluster(faces.map(\.embedding), photos: photos), truth: truth).recall,
                               ClusterMetrics.pairwise(predicted: plain, truth: truth).recall, accuracy: 0.01)
            }
            let n = Double(rounds)
            lines.append(String(format: "가족 사진 비율 %.1f: 정밀도 %.3f(최저 %.3f) → %.3f(최저 %.3f), 재현율 %.3f → %.3f", share,
                                before.precision / n, before.worst, after.precision / n, after.worst, before.recall / n, after.recall / n))
            // 합치는 순서가 바뀌어 한 회차에서는 조금 낮아질 수 있어 평균으로 본다.
            XCTAssertGreaterThan(after.precision, before.precision)
            XCTAssertGreaterThan(after.recall / n, before.recall / n - 0.01)
        }
        print("닮은 두 사람(평균 거리 0.47), 규칙 전 → 후\n" + lines.joined(separator: "\n"))
    }

    /// `b`의 얼굴을 `a` 쪽으로 옮겨 두 사람의 평균 거리를 `distance`로 맞춘다. 한 사람 안의 흩어짐은 그대로다.
    private static func lookalikes(_ faces: [Face], _ a: Int, _ b: Int, distance: Float) -> [[Float]] {
        var vectors = faces.map(\.embedding)
        let ofA = faces.filter { $0.person == a }.map(\.embedding)
        let indexB = faces.indices.filter { faces[$0].person == b }
        let shift = zip(FaceVector.mean(ofA), FaceVector.mean(indexB.map { vectors[$0] })).map { $0 - $1 }
        func moved(_ t: Float) -> [[Float]] { indexB.map { zip(vectors[$0], shift).map { $0 + t * $1 } } }
        var low: Float = 0, high: Float = 1
        for _ in 0..<12 {
            let t = (low + high) / 2
            if AutoClassifier.averageDistance(ofA, moved(t)) > distance { low = t } else { high = t }
        }
        for (i, v) in zip(indexB, moved(low)) { vectors[i] = v }
        return vectors
    }

    /// 얼굴마다의 사진 번호. 가족 얼굴의 `share`만큼을 서로 다른 2~4명이 함께 나온 사진으로 묶고, 나머지는 한 장에 한 명.
    private static func familyPhotos(_ truth: [Int], family: [Int], share: Double, rng: inout SplitMix64) -> [Int] {
        var photos = Array(truth.indices)
        var pool = family.map { person in
            let own = truth.indices.filter { truth[$0] == person }.shuffled(using: &rng)
            return Array(own.prefix(Int((Double(own.count) * share).rounded())))
        }
        while true {
            let present = pool.indices.filter { !pool[$0].isEmpty }
            guard present.count >= 2 else { return photos }
            let group = present.shuffled(using: &rng).prefix(Int.random(in: 2...present.count, using: &rng))
            let picked = group.map { pool[$0].removeLast() }
            for i in picked { photos[i] = picked[0] }
        }
    }
}
