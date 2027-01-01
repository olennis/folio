import SwiftData
import SwiftUI

/// 검색: 사진 앱 앨범과 Pholio 앨범을 이름으로 찾는다. 검색어가 없으면 모든 앨범을 목록으로 보여 준다.
struct SearchView: View {
    @Query(sort: [SortDescriptor(\Album.sortIndex), SortDescriptor(\Album.createdAt, order: .reverse)])
    private var albums: [Album]
    @State private var query = ""

    @ObservedObject private var photos = PhotosAlbumLibrary.shared
    @ObservedObject private var access = PhotoAccess.shared

    private func matches(_ title: String) -> Bool {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty || title.localizedCaseInsensitiveContains(text)
    }

    var body: some View {
        let photosAlbums = photos.catalog?.all ?? []
        let foundPhotos = photosAlbums.filter { matches($0.title) }
        let found = albums.filter { matches($0.title) }
        NavigationStack {
            List {
                ForEach(foundPhotos) { album in
                    NavigationLink(value: album) { PhotosAlbumRow(album: album) }
                }
                ForEach(found, id: \.id) { album in
                    NavigationLink(value: album) { AlbumRow(album: album) }
                }
            }
            .listStyle(.plain)
            .overlay {
                if albums.isEmpty, photosAlbums.isEmpty {
                    ContentUnavailableView {
                        Label("앨범이 없어요", systemImage: "rectangle.stack")
                    } description: {
                        Text("앨범을 만들면 여기서 이름으로 찾을 수 있어요. 사진 앱의 앨범도 함께 찾아요.")
                    }
                } else if found.isEmpty, foundPhotos.isEmpty {
                    ContentUnavailableView.search(text: query)
                }
            }
            .navigationTitle("검색")
            .searchable(text: $query, prompt: "앨범 이름")
            .navigationDestination(for: Album.self) { AlbumDetailView(album: $0) }
            .navigationDestination(for: PhotosAlbum.self) { PhotosAlbumDetailView(album: $0) }
            .task(id: access.status) { photos.refresh() }
        }
    }
}
