import SwiftUI

/// 애플뮤직 보관함처럼 정사각 표지 아래에 이름과 설명을 둔 칸.
struct AlbumTile<Cover: View>: View {
    let title: String
    let detail: String
    @ViewBuilder let cover: Cover

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay { cover }
                .clipShape(shape)
                .overlay { shape.strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5) }
                .padding(.bottom, 5)
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.primary)
                .lineLimit(1)
            Text(detail)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .contentShape(Rectangle())
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 10, style: .continuous) }
}

enum AlbumGridLayout {
    /// 두 칸씩. 접근성 큰 글자에서는 이름이 잘리지 않게 한 칸씩 둔다.
    static func columns(_ size: DynamicTypeSize) -> [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: size.isAccessibilitySize ? 1 : 2)
    }
}

/// 사진 앱 앨범과 폴더를 두 칸 격자로.
struct PhotosNodeGrid: View {
    let nodes: [PhotosNode]
    let zoom: Namespace.ID
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        LazyVGrid(columns: AlbumGridLayout.columns(typeSize), spacing: 20) {
            ForEach(nodes) { node in
                switch node {
                case .album(let album): albumTile(album)
                case .folder(let folder): folderTile(folder)
                }
            }
        }
        .padding(.horizontal, 20)
    }

    private func albumTile(_ album: PhotosAlbum) -> some View {
        let detail = "\(album.count.formatted())장"
        return NavigationLink(value: album) {
            AlbumTile(title: album.title, detail: detail) { AlbumCover(identifier: album.coverID) }
        }
        .buttonStyle(PressableStyle())
        .zoomSource(id: album.id, in: zoom, cornerRadius: 10)
        .accessibilityLabel(Text("\(album.title), \(album.kind == .shared ? "공유 앨범" : "사진 앱 앨범"), \(detail)"))
        .accessibilityIdentifier("photos-album")
    }

    private func folderTile(_ folder: PhotosFolder) -> some View {
        let albums = folder.albums
        let detail = "앨범 \(albums.count)개"
        return NavigationLink(value: folder) {
            AlbumTile(title: folder.title, detail: detail) { FolderCover(albums: albums) }
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(Text("\(folder.title), 폴더, \(detail)"))
        .accessibilityIdentifier("photos-folder")
    }
}

/// 폴더 표지: 안에 든 앨범 표지 네 장.
private struct FolderCover: View {
    let albums: [PhotosAlbum]

    var body: some View {
        let covers = Array(albums.compactMap(\.coverID).prefix(4))
        if covers.isEmpty {
            Color(.tertiarySystemFill)
                .overlay { Image(systemName: "folder").font(.title).foregroundStyle(.secondary) }
        } else {
            VStack(spacing: 6) {
                ForEach(0..<2, id: \.self) { row in
                    HStack(spacing: 6) {
                        ForEach(0..<2, id: \.self) { column in
                            let index = row * 2 + column
                            Group {
                                if covers.indices.contains(index) {
                                    AssetImage(id: covers[index], pixels: 300)
                                } else {
                                    Color(.quaternarySystemFill)
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        }
                    }
                }
            }
            .padding(10)
            .background(Color(.secondarySystemBackground))
        }
    }
}

/// 폴더 안.
struct PhotosFolderView: View {
    let folder: PhotosFolder
    let zoom: Namespace.ID
    @ObservedObject private var library = PhotosAlbumLibrary.shared
    @AppStorage("photosAlbumOrder") private var order = PhotosAlbumOrder.photosApp

    var body: some View {
        // 열어 둔 사이 사진 앱에서 바뀌었으면 새 내용으로 그린다.
        let current = library.catalog?.folder(folder.id) ?? folder
        ScrollView {
            if current.items.isEmpty {
                ContentUnavailableView("폴더가 비어 있어요", systemImage: "folder", description: Text("사진 앱에서 이 폴더에 앨범을 만들면 여기에도 보여요."))
                    .padding(.top, 80)
            } else {
                PhotosNodeGrid(nodes: order.sorted(current.items), zoom: zoom).padding(.vertical, 12)
            }
        }
        .navigationTitle(current.title)
    }
}

/// 앨범 한 줄. 자동 앨범 목록과 검색 결과에 쓴다.
struct PhotosAlbumRow: View {
    let album: PhotosAlbum

    var body: some View {
        HStack(spacing: 12) {
            AlbumCover(identifier: album.coverID, pixels: 200)
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(album.title).foregroundStyle(.primary)
                Text("사진 앱 · \(album.count.formatted())장").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// 사진 앱이 알아서 채우는 앨범 목록으로 가는 길.
struct SmartAlbumsRoute: Hashable {}

struct SmartAlbumsView: View {
    @ObservedObject private var library = PhotosAlbumLibrary.shared

    var body: some View {
        List(library.catalog?.smart ?? []) { album in
            NavigationLink(value: album) { PhotosAlbumRow(album: album) }
        }
        .listStyle(.plain)
        .navigationTitle("자동 앨범")
    }
}
