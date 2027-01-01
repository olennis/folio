import Foundation

/// 아이폰 사진 앱의 앨범 하나. 원본은 사진 앱에 있고, Pholio는 읽어서 보여 주기만 한다.
struct PhotosAlbum: Hashable, Identifiable {
    enum Kind: Hashable {
        /// 사용자가 만든 앨범
        case user
        /// iCloud 공유 앨범
        case shared
        /// 사진 앱이 알아서 채우는 앨범(즐겨찾기, 스크린샷 등)
        case smart
    }

    let id: String
    let title: String
    let kind: Kind
    /// 지금 볼 수 있는 항목 수. "일부만 허용"이면 허용한 것만 센다.
    var count: Int
    /// 표지로 쓰는 가장 최근 사진.
    var coverID: String?
    /// 가장 최근 항목의 날짜.
    var latest: Date?
    var isFavorites = false
}

/// 사진 앱의 폴더. 폴더 안에 폴더가 또 있을 수 있다.
struct PhotosFolder: Hashable, Identifiable {
    let id: String
    let title: String
    let items: [PhotosNode]

    /// 안에 든 앨범 전부(하위 폴더 포함).
    var albums: [PhotosAlbum] { items.flatMap(\.albums) }
}

enum PhotosNode: Hashable, Identifiable {
    case album(PhotosAlbum)
    case folder(PhotosFolder)

    var id: String {
        switch self {
        case .album(let album): album.id
        case .folder(let folder): folder.id
        }
    }

    var title: String {
        switch self {
        case .album(let album): album.title
        case .folder(let folder): folder.title
        }
    }

    var albums: [PhotosAlbum] {
        switch self {
        case .album(let album): [album]
        case .folder(let folder): folder.albums
        }
    }

    var latest: Date? { albums.compactMap(\.latest).max() }
}

/// 보관함에서 앨범을 늘어놓는 순서.
enum PhotosAlbumOrder: String, CaseIterable, Identifiable {
    case photosApp, recent, title

    var id: String { rawValue }

    var label: String {
        switch self {
        case .photosApp: "사진 앱 순서"
        case .recent: "최근 사진순"
        case .title: "이름순"
        }
    }

    func sorted(_ nodes: [PhotosNode]) -> [PhotosNode] {
        switch self {
        case .photosApp: nodes
        case .recent: nodes.sorted { ($0.latest ?? .distantPast) > ($1.latest ?? .distantPast) }
        case .title: nodes.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
    }
}

/// 보관함 화면에 보여 줄 사진 앱 앨범 전부.
struct PhotosAlbumCatalog: Equatable {
    var mine: [PhotosNode] = []
    var shared: [PhotosAlbum] = []
    var smart: [PhotosAlbum] = []
    /// "일부만 허용"이라 볼 수 있는 사진이 없어 숨긴 앨범 수. 앨범이 사라졌다고 오해하지 않게 알린다.
    var hiddenCount = 0

    /// - Parameter isLimited: 일부만 허용이면 0장인 앨범이 정말 빈 것인지 알 수 없어 숨기고 수만 센다.
    init(mine: [PhotosNode] = [], shared: [PhotosAlbum] = [], smart: [PhotosAlbum] = [], isLimited: Bool = false) {
        // 빈 자동 앨범은 사용자가 만든 것이 아니라 보여 줄 이유가 없다.
        self.smart = smart.filter { $0.count > 0 }
        guard isLimited else {
            self.mine = mine
            self.shared = shared
            return
        }
        self.mine = mine.compactMap(Self.visible)
        self.shared = shared.filter { $0.count > 0 }
        hiddenCount = (mine.flatMap(\.albums) + shared).filter { $0.count == 0 }.count
    }

    var favorites: PhotosAlbum? { smart.first(where: \.isFavorites) }
    /// 이름으로 찾을 때 쓰는 앨범 전부.
    var all: [PhotosAlbum] { mine.flatMap(\.albums) + shared + smart }

    func folder(_ id: String) -> PhotosFolder? { Self.folder(id, in: mine) }

    private static func folder(_ id: String, in nodes: [PhotosNode]) -> PhotosFolder? {
        for case .folder(let folder) in nodes {
            if folder.id == id { return folder }
            if let found = self.folder(id, in: folder.items) { return found }
        }
        return nil
    }

    private static func visible(_ node: PhotosNode) -> PhotosNode? {
        switch node {
        case .album(let album):
            return album.count > 0 ? node : nil
        case .folder(let folder):
            let items = folder.items.compactMap(visible)
            return items.isEmpty ? nil : .folder(PhotosFolder(id: folder.id, title: folder.title, items: items))
        }
    }
}

/// 앨범에 든 사진이나 동영상 하나.
struct PhotosAlbumItem: Hashable, Identifiable {
    let id: String
    let takenAt: Date?
    /// 동영상이면 길이(초).
    var videoDuration: TimeInterval?

    var isVideo: Bool { videoDuration != nil }
}

/// 앨범 화면에서 사진을 늘어놓는 순서. 보는 방식일 뿐 사진 앱의 순서는 바꾸지 않는다.
enum PhotosItemOrder: String, CaseIterable, Identifiable {
    case oldest, newest, photosApp

    var id: String { rawValue }

    var label: String {
        switch self {
        case .oldest: "오래된 순"
        case .newest: "최신순"
        case .photosApp: "사진 앱 순서"
        }
    }

    /// 날짜가 없는 사진은 어느 쪽이든 맨 뒤에 두고, 날짜가 같으면 사진 앱 순서를 따른다.
    func sorted(_ items: [PhotosAlbumItem]) -> [PhotosAlbumItem] {
        guard self != .photosApp else { return items }
        let last: Date = self == .oldest ? .distantFuture : .distantPast
        return items.enumerated().sorted { a, b in
            let (x, y) = (a.element.takenAt ?? last, b.element.takenAt ?? last)
            if x != y { return self == .oldest ? x < y : x > y }
            return a.offset < b.offset
        }.map(\.element)
    }
}

enum PhotosAlbumSummary {
    /// "사진 312장 · 동영상 4개"
    static func count(_ items: [PhotosAlbumItem]) -> String {
        let videos = items.lazy.filter(\.isVideo).count
        let photos = items.count - videos
        var parts: [String] = []
        if photos > 0 || videos == 0 { parts.append("사진 \(photos.formatted())장") }
        if videos > 0 { parts.append("동영상 \(videos.formatted())개") }
        return parts.joined(separator: " · ")
    }

    /// "2023년 – 2025년". 날짜를 모르면 nil.
    static func years(_ items: [PhotosAlbumItem], calendar: Calendar = .current) -> String? {
        let dates = items.compactMap(\.takenAt)
        guard let first = dates.min(), let last = dates.max() else { return nil }
        let (from, to) = (calendar.component(.year, from: first), calendar.component(.year, from: last))
        return from == to ? "\(from)년" : "\(from)년 – \(to)년"
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        let (hours, minutes, rest) = (total / 3600, total / 60 % 60, total % 60)
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }
}
