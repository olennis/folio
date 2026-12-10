import Foundation

/// 이름 뒤에 붙는 조사. 받침이 있으면 앞의 것, 없으면 뒤의 것("서윤이를", "하온을").
/// 받침을 알 수 없는 글자(영문 등)는 "을(를)"처럼 둘 다 적는다.
enum Josa {
    static func 을를(_ word: String) -> String { pick(word, "을", "를") }
    static func 이가(_ word: String) -> String { pick(word, "이", "가") }
    static func 은는(_ word: String) -> String { pick(word, "은", "는") }
    static func 과와(_ word: String) -> String { pick(word, "과", "와") }
    /// "으로/로". ㄹ 받침 뒤에는 "로"(서울로).
    static func 으로로(_ word: String) -> String {
        switch final(of: word) {
        case .none: "(으)로"
        case .some(0), .some(8): "로"
        case .some: "으로"
        }
    }

    private static func pick(_ word: String, _ withFinal: String, _ withoutFinal: String) -> String {
        switch final(of: word) {
        case .none: "\(withFinal)(\(withoutFinal))"
        case .some(0): withoutFinal
        case .some: withFinal
        }
    }

    /// 마지막 글자의 받침 번호(0이면 받침 없음, 8은 ㄹ). 알 수 없으면 nil.
    static func final(of word: String) -> Int? {
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        guard let scalar = trimmed.unicodeScalars.last else { return nil }
        let value = Int(scalar.value)
        if (0xAC00...0xD7A3).contains(value) { return (value - 0xAC00) % 28 }
        // 숫자는 읽는 소리로: 영·일·삼·육·칠·팔은 받침, 이·사·오·구는 없음.
        let digits: [Character: Int] = ["0": 21, "1": 8, "2": 0, "3": 16, "4": 0, "5": 0, "6": 1, "7": 8, "8": 8, "9": 0]
        if let ch = trimmed.last, let final = digits[ch] { return final }
        return nil
    }
}
