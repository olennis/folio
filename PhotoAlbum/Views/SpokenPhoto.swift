import Foundation

/// VoiceOver가 사진을 읽는 말. "사진 3"만으로는 어떤 사진인지 알 수 없으니 이름과 찍은 날을 붙인다.
enum SpokenPhoto {
    static func label(_ prefix: String, title: String? = nil, date: Date?) -> String {
        var parts = [prefix]
        if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { parts.append(title) }
        if let date { parts.append(date.formatted(date: .long, time: .omitted)) }
        return parts.joined(separator: ", ")
    }

    static func label(_ prefix: String, photo: Photo?) -> String {
        label(prefix, title: photo?.displayTitle, date: photo?.takenAt)
    }
}
