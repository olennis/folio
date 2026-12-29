import os

/// 기기 로그(Console 앱에서 볼 수 있음). 사진 ID나 이름처럼 사용자를 알 수 있는 값은 남기지 않는다.
enum Log {
    static let store = Logger(subsystem: "pholio", category: "store")
    static let people = Logger(subsystem: "pholio", category: "people")
    static let pro = Logger(subsystem: "pholio", category: "pro")
}
