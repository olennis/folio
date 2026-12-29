import Photos
import SwiftData
import SwiftUI

/// 찾은 사람 전체. 얼굴 격자에 이름과 사진 수를 붙인다.
struct PeopleView: View {
    @ObservedObject private var indexer = PeopleIndexer.shared
    @ObservedObject private var access = PhotoAccess.shared
    @State private var people: [PersonSummary] = []
    @State private var showHidden = false
    @State private var renaming: PersonSummary?
    @State private var merging: MergeRequest?
    @State private var settings = false
    @State private var selecting = false
    @State private var selected: Set<UUID> = []
    /// 사진이 적은 사람("그 밖의 사람")을 펼쳤는지.
    @State private var showOthers = false

    private let columns = [GridItem(.adaptive(minimum: 96), spacing: 16)]

    var body: some View {
        let groups = people.splitByFrequency
        ScrollView {
            AccessBanner()
            grid(groups.main)
            if !groups.others.isEmpty {
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.9)) { showOthers.toggle() }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("그 밖의 사람 \(groups.others.count.formatted())명")
                                .font(.headline)
                            Text("사진이 \(PersonSummary.frequentMinimum)장보다 적은 사람이에요. 같은 사람이면 합쳐 주세요.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.down")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(showOthers ? 180 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 20)
                .accessibilityIdentifier("people-others")
                if showOthers { grid(groups.others) }
            }
            if people.isEmpty {
                ContentUnavailableView("찾은 사람이 없어요", systemImage: "person.2", description: Text(showHidden ? "숨긴 사람도 없어요." : "사진을 살펴보면 여기에 사람이 모여요."))
            }
        }
        .navigationTitle(selecting ? (selected.isEmpty ? "사람 선택" : "\(selected.count)명 선택됨") : "인물")
        .navigationBarTitleDisplayMode(selecting ? .inline : .automatic)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(selecting ? "완료" : "선택") {
                    selecting.toggle()
                    selected = []
                }
                .disabled(people.isEmpty && !selecting)
                .accessibilityIdentifier("people-select")
            }
            if !selecting {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Toggle("숨긴 사람 보기", systemImage: "eye.slash", isOn: $showHidden)
                        Button("인물 설정", systemImage: "gearshape") { settings = true }
                        #if DEBUG
                        NavigationLink { FaceAlignmentDebugView() } label: { Label("정렬 디버그", systemImage: "ladybug") }
                        #endif
                    } label: {
                        Label("더 보기", systemImage: "ellipsis.circle")
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if selecting { selectionBar }
        }
        // 선택 막대와 겹치지 않게 고르는 동안 iOS 18 미니 바를 숨긴다(정리 탭과 같은 규칙).
        .hidesLegacyMiniBar(selecting)
        .sheet(isPresented: $settings) { PeopleSettingsView() }
        .sheet(item: $merging) { request in
            MergePeopleSheet(sources: request.sources, candidates: request.candidates) {
                selecting = false
                selected = []
            }
        }
        .modifier(RenamePersonAlert(person: $renaming))
        .task(id: "\(indexer.revision)#\(showHidden)") { reload() }
    }

    private func grid(_ list: [PersonSummary]) -> some View {
        LazyVGrid(columns: columns, spacing: 20) {
            ForEach(list) { person in
                if selecting {
                    Button { toggle(person.id) } label: { cell(person) }
                        .buttonStyle(PressableStyle())
                        .accessibilityAddTraits(selected.contains(person.id) ? .isSelected : [])
                        .accessibilityIdentifier("person-cell")
                } else {
                    NavigationLink { PersonDetailView(personID: person.id) } label: { cell(person) }
                        .buttonStyle(PressableStyle())
                        .contextMenu { menu(person) }
                        .accessibilityIdentifier("person-cell")
                }
            }
        }
        .padding(20)
    }

    private var chosen: [PersonSummary] { people.filter { selected.contains($0.id) } }

    /// 고른 사람을 한 번에 합치거나 숨긴다.
    private var selectionBar: some View {
        HStack(spacing: 12) {
            Button {
                merging = MergeRequest(sources: chosen, candidates: chosen)
            } label: {
                Label(selected.count >= 2 ? "\(selected.count)명 합치기" : "합치기", systemImage: "person.2.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 28)
            }
            .buttonStyle(.prominent)
            .disabled(selected.count < 2)
            .accessibilityIdentifier("people-merge-selected")
            let hide = chosen.contains { !$0.isHidden }
            Button {
                let ids = selected
                Task {
                    for id in ids { await indexer.setHidden(id, hide) }
                    selected = []
                }
            } label: {
                Label(hide ? "숨기기" : "숨김 해제", systemImage: hide ? "eye.slash" : "eye")
                    .frame(minHeight: 28)
            }
            .buttonStyle(.bordered)
            .disabled(selected.isEmpty)
            .accessibilityIdentifier("people-hide-selected")
        }
        .buttonBorderShape(.capsule)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func toggle(_ id: UUID) {
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
    }

    private func cell(_ person: PersonSummary) -> some View {
        let isOn = selected.contains(person.id)
        return VStack(spacing: 6) {
            FaceThumbnail(assetID: person.faceAssetID, box: person.faceBox, size: 88)
                .opacity(person.isHidden ? 0.45 : 1)
                .overlay {
                    if isOn { Circle().strokeBorder(Color.accentColor, lineWidth: 3) }
                }
                .overlay(alignment: .bottomTrailing) {
                    if selecting {
                        Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                            .font(.title2)
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, isOn ? Color.accentColor : Color.black.opacity(0.25))
                            .shadow(color: .black.opacity(0.3), radius: 2)
                    }
                }
                .scaleEffect(isOn ? 0.94 : 1)
                .animation(.spring(response: 0.25, dampingFraction: 0.8), value: isOn)
            Text(person.displayName)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(person.name == nil ? .secondary : .primary)
                .lineLimit(1)
            Text("사진 \(person.photoCount.formatted())장")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func menu(_ person: PersonSummary) -> some View {
        Button("이름 지정", systemImage: "pencil") { renaming = person }
        Button("다른 사람과 합치기", systemImage: "person.2") {
            merging = MergeRequest(sources: [person], candidates: people.filter { $0.id != person.id })
        }
        Button("여러 사람 선택", systemImage: "checkmark.circle") {
            selecting = true
            selected = [person.id]
        }
        Button(person.isHidden ? "숨김 해제" : "숨기기", systemImage: person.isHidden ? "eye" : "eye.slash") {
            Task { await indexer.setHidden(person.id, !person.isHidden) }
        }
    }

    private func reload() {
        guard let container = indexer.container else { return }
        people = PeopleQuery.people(in: container, includeHidden: showHidden)
        // 합치거나 숨겨서 사라진 사람은 선택에서 뺀다.
        selected.formIntersection(people.map(\.id))
    }
}

/// 합치기 시트에 넘기는 값: 합칠 사람들과, 남길 사람 후보.
struct MergeRequest: Identifiable {
    let id = UUID()
    let sources: [PersonSummary]
    let candidates: [PersonSummary]
}

/// 한 사람이 나온 사진. 고르면 "이 사람 아님"으로 뺄 수 있고, 앨범으로 만들 수 있다.
struct PersonDetailView: View {
    let personID: UUID
    @Environment(\.modelContext) private var albums
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var indexer = PeopleIndexer.shared
    @State private var person: PersonSummary?
    @State private var faces: [FaceSummary] = []
    @State private var selecting = false
    @State private var selected: Set<String> = []
    @State private var viewing: String?
    @State private var renaming: PersonSummary?
    @State private var naming = false
    @State private var merging: PersonSummary?
    @State private var addingToAlbums = false
    @State private var notice: String?
    @State private var paywall: ProPaywall.Reason?
    /// 방금 한 "이 사람 아님". 배너가 떠 있는 동안 되돌릴 수 있다.
    @State private var excluded: Exclusion?
    /// 뺀 사진이 이 사람의 앨범에도 들어 있을 때 묻는 것.
    @State private var albumQuestion: AlbumQuestion?
    @State private var excludedToken = 0
    /// 크게 보는 사진. 닫을 때 이 칸으로 줄어든다(앨범 화면과 같은 줌 전환).
    @State private var zoomID: String?
    @Namespace private var zoom

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 3)

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                if let person {
                    header(person)
                    LazyVGrid(columns: columns, spacing: 2) {
                        ForEach(person.assetIDs, id: \.self) { cell($0).id($0) }
                    }
                }
            }
            // 크게 보며 넘긴 사진의 칸을 화면에 둔다. 닫을 때 그 칸으로 줄어든다.
            .onChange(of: zoomID) { _, id in
                if viewing != nil, let id { proxy.scrollTo(id, anchor: .center) }
            }
        }
        .navigationTitle(person?.displayName ?? "인물")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .safeAreaInset(edge: .bottom) {
            if let excluded, !selecting {
                UndoBanner(message: excluded.message) { undoExclude() }
                    .padding(.bottom, 8)
                    .accessibilityIdentifier("person-exclude-undo")
            } else if selecting, !selected.isEmpty {
                Button(role: .destructive) { excludeSelected() } label: {
                    Text("이 사람 아님 (\(selected.count)장)").font(.headline).frame(maxWidth: .infinity, minHeight: 28)
                }
                .buttonStyle(.prominent)
                .buttonBorderShape(.capsule)
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
                .accessibilityIdentifier("person-not-this")
            }
        }
        .fullScreenCover(item: Binding(get: { viewing.map(ViewingID.init) }, set: { viewing = $0?.id })) { item in
            OrganizePhotoViewer(
                items: person?.assetIDs ?? [], albumNames: [:], selected: .constant([]), currentID: item.id,
                onCurrentChange: { zoomID = $0 }
            )
            .zoomDestination(id: zoomID, in: zoom)
        }
        .sheet(item: $merging, onDismiss: reload) { MergePeopleSheet(source: $0) }
        .sheet(isPresented: $addingToAlbums) {
            AddToAlbumsSheet(assetIDs: person?.assetIDs ?? [], linkPerson: personID) { count in
                if count > 0 { notice = "사진 \(person?.photoCount ?? 0)장을 앨범 \(count)개에 넣었어요" }
            }
        }
        .sheet(item: $paywall) { ProPaywall(reason: $0) }
        .modifier(RenamePersonAlert(person: $renaming))
        .modifier(RenamePersonAlert(person: Binding(get: { naming ? person : nil }, set: { if $0 == nil { naming = false } }),
                                    then: { name in makeAlbum(named: name) }))
        .alert(notice ?? "", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("확인", role: .cancel) {}
        }
        .modifier(AlbumQuestionAlert(question: $albumQuestion, answer: answer))
        .task(id: indexer.revision) { reload() }
        // iOS 26.1 미만의 미니 바가 아래 "이 사람 아님"·실행 취소 배너를 가리지 않게 이 화면에서는 숨긴다.
        .hidesLegacyMiniBar()
        .animation(Motion.settle, value: excludedToken)
        // 실행 취소 배너는 몇 초 뒤 사라진다. 사람이 비었으면 그때 목록으로 돌아간다.
        .task(id: excludedToken) {
            // 앨범에서도 뺄지 묻는 동안에는 세지 않는다. 답하면 그때부터 센다.
            guard let excluded, albumQuestion == nil else { return }
            AccessibilityNotification.Announcement(excluded.message).post()
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            self.excluded = nil
            reload()
        }
    }

    private struct ViewingID: Identifiable { let id: String }

    /// "이 사람 아님"을 되돌리는 데 필요한 것. 앨범에서도 뺐으면 그 사진까지.
    private struct Exclusion {
        let backup: FaceStore.ExclusionBackup
        let count: Int
        var removed: [RemovedPhoto] = []

        var message: String { removed.isEmpty ? "\(count)장을 뺐어요" : "\(count)장을 빼고, 앨범에서도 \(removed.count)장을 뺐어요" }
    }

    private func header(_ person: PersonSummary) -> some View {
        VStack(spacing: 8) {
            FaceThumbnail(assetID: person.faceAssetID, box: person.faceBox, size: 96)
            Text("사진 \(person.photoCount.formatted())장")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if person.isHidden {
                Label("숨긴 사람", systemImage: "eye.slash").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
    }

    private func cell(_ id: String) -> some View {
        let isOn = selected.contains(id)
        return Button {
            if selecting {
                if isOn { selected.remove(id) } else { selected.insert(id) }
            } else {
                zoomID = id
                viewing = id
            }
        } label: {
            AssetImage(id: id, pixels: 320)
                .aspectRatio(1, contentMode: .fit)
                .overlay { if isOn { Color.white.opacity(0.28) } }
                .overlay(alignment: .bottomTrailing) {
                    if selecting {
                        Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, isOn ? Color.accentColor : Color.clear)
                            .shadow(color: .black.opacity(0.35), radius: 2)
                            .padding(6)
                    }
                }
        }
        .buttonStyle(PressableStyle(scale: 0.96))
        .accessibilityLabel(Text("\(person?.displayName ?? "") 사진"))
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("person-photo")
        .zoomSource(id: Optional(id), in: zoom, cornerRadius: 0)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button(selecting ? "완료" : "선택") {
                selecting.toggle()
                selected = []
            }
            .accessibilityIdentifier("person-select")
        }
        ToolbarItem(placement: .topBarTrailing) {
            if let person, !selecting {
                Menu {
                    Button("앨범으로 만들기", systemImage: "rectangle.stack.badge.plus") {
                        guard indexer.canLink(person.id) else { paywall = .morePeople; return }
                        if let name = person.name { makeAlbum(named: name) } else { naming = true }
                    }
                    Button("기존 앨범에 넣기", systemImage: "rectangle.stack") {
                        guard indexer.canLink(person.id) else { paywall = .morePeople; return }
                        addingToAlbums = true
                    }
                    Button("이름 지정", systemImage: "pencil") { renaming = person }
                    Button("다른 사람과 합치기", systemImage: "person.2") { merging = person }
                    Button(person.isHidden ? "숨김 해제" : "숨기기", systemImage: person.isHidden ? "eye" : "eye.slash") {
                        Task { await indexer.setHidden(person.id, !person.isHidden) }
                    }
                } label: {
                    Label("더 보기", systemImage: "ellipsis.circle")
                }
                .accessibilityIdentifier("person-menu")
            }
        }
    }

    private func reload() {
        guard let container = indexer.container else { return }
        person = PeopleQuery.people(in: container, includeHidden: true, minimumPhotos: 0).first { $0.id == personID }
        faces = PeopleQuery.faces(of: personID, in: container)
        // 합쳐져 사라진 사람이면 목록으로 돌아간다. 합치기 시트가 앨범 단계에 있으면 닫힌 뒤에.
        // 마지막 사진까지 "이 사람 아님"으로 뺐으면 실행 취소 배너가 사라질 때까지 기다린다.
        if person == nil, merging == nil, excluded == nil { dismiss() }
    }

    private func excludeSelected() {
        let ids = Set(faces.filter { selected.contains($0.assetID) }.map(\.id))
        selected = []
        selecting = false
        let photos = Set(faces.filter { ids.contains($0.id) }.map(\.assetID))
        let (albumID, name) = (person?.albumID, person?.name)
        Task {
            guard let backup = await indexer.excludeUndoably(faces: ids, from: personID) else { return }
            excluded = Exclusion(backup: backup, count: photos.count)
            let store = AlbumStore(context: albums)
            if let album = store.personAlbum(id: albumID, name: name) {
                let inside = Set(store.links(to: photos, in: album).compactMap { $0.photo?.assetIdentifier })
                if !inside.isEmpty {
                    albumQuestion = AlbumQuestion(albumID: album.id, albumName: album.isLocked ? nil : album.title, assetIDs: inside)
                }
            }
            excludedToken += 1
        }
    }

    private func answer(_ question: AlbumQuestion, remove: Bool) {
        albumQuestion = nil
        if remove {
            let store = AlbumStore(context: albums)
            if let album = store.album(question.albumID) {
                let removed = store.remove(assetIDs: question.assetIDs, from: album)
                excluded?.removed = removed
            }
        }
        excludedToken += 1
    }

    private func undoExclude() {
        guard let undone = excluded else { return }
        excluded = nil
        excludedToken += 1
        if let albumID = undone.removed.first?.albumID {
            let store = AlbumStore(context: albums)
            if let album = store.album(albumID) { store.restore(undone.removed, to: album) }
        }
        Task { await indexer.restore(undone.backup) }
    }

    /// 이 사람의 사진으로 인물 앨범을 만든다. 같은 이름의 인물 앨범이 있으면 빠진 사진만 채운다(사용자가 뺀 사진은 빼고).
    private func makeAlbum(named name: String) {
        guard let person else { return }
        let store = AlbumStore(context: albums)
        let existing = (try? albums.fetch(FetchDescriptor<Album>()))?.first { $0.kind == .person && $0.title == name }
        let album = existing ?? store.createAlbum(title: name, kind: .person)
        let dates = PhotoLibrary.creationDates(for: person.assetIDs)
        let added = store.add(person.assetIDs.map { (id: $0, takenAt: dates[$0]) }, to: album, skippingRejected: true)
        let albumID = album.id, personID = person.id
        Task { await indexer.link(personID, toAlbum: albumID) }
        Task { await PhotoMetadata.refresh(context: albums) }
        notice = existing == nil ? "‘\(name)’ 앨범을 만들었어요" : "‘\(name)’ 앨범에 사진 \(added.count)장을 채웠어요"
    }
}

/// "이 사람 아님"으로 뺀 사진 가운데 앨범에 든 것을 앨범에서도 뺄지.
fileprivate struct AlbumQuestion {
    let albumID: UUID
    /// 비밀 앨범이면 이름을 드러내지 않는다.
    let albumName: String?
    let assetIDs: Set<String>

    var title: String { albumName.map { "‘\($0)’ 앨범에서도 뺄까요?" } ?? "이 사람의 앨범에서도 뺄까요?" }
    var message: String { "방금 뺀 사진 가운데 \(assetIDs.count.formatted())장이 앨범에 들어 있어요. 사진 원본은 지워지지 않아요." }
}

private struct AlbumQuestionAlert: ViewModifier {
    @Binding var question: AlbumQuestion?
    /// 앨범에서도 빼면 true.
    let answer: @MainActor (AlbumQuestion, Bool) -> Void

    func body(content: Content) -> some View {
        content.alert(question?.title ?? "", isPresented: Binding(get: { question != nil }, set: { if !$0 { question = nil } }),
                      presenting: question) { asked in
            Button("앨범에서도 빼기", role: .destructive) { answer(asked, true) }
            Button("앨범에는 두기", role: .cancel) { answer(asked, false) }
        } message: { asked in
            Text(asked.message)
        }
    }
}

/// 사람 이름 붙이기. `then`이 있으면 이름을 붙인 뒤 이어서 부른다(앨범 만들기).
struct RenamePersonAlert: ViewModifier {
    @Binding var person: PersonSummary?
    var then: ((String) -> Void)?
    @State private var text = ""

    func body(content: Content) -> some View {
        content.alert(then == nil ? "이름 지정" : "앨범 이름", isPresented: Binding(get: { person != nil }, set: { if !$0 { person = nil } })) {
            TextField("이름", text: $text)
            Button("취소", role: .cancel) { person = nil }
            Button(then == nil ? "저장" : "만들기") {
                let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if let id = person?.id, !name.isEmpty {
                    Task {
                        await PeopleIndexer.shared.rename(id, to: name)
                        then?(name)
                    }
                }
                person = nil
            }
        } message: {
            Text(then == nil ? "이름을 붙이면 다시 묶어도 이 사람으로 남아요." : "이름을 붙이고 이 사람의 사진으로 앨범을 만들어요.")
        }
        .onChange(of: person?.id) { _, _ in text = person?.name ?? "" }
    }
}

/// 다른 사람과 합치기. 고른 사람 쪽으로 얼굴을 모두 옮긴다.
struct MergePeopleSheet: View {
    /// 합칠 사람. 한 명이면 다른 사람 가운데 고르고, 여럿이면 그 가운데 남길 사람을 고른다.
    let sources: [PersonSummary]
    /// 남길 사람 후보. nil이면 sources를 뺀 모든 사람.
    var candidates: [PersonSummary]?
    var onMerged: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var albums
    @ObservedObject private var indexer = PeopleIndexer.shared
    @State private var people: [PersonSummary] = []
    @State private var target: PersonSummary?
    /// 합친 뒤 앨범에 넣을 사진. 값이 생기면 앨범 고르기로 넘어간다.
    @State private var merged: MergedPhotos?

    struct MergedPhotos: Hashable {
        let assetIDs: [String]
        /// 합친 사람들 이름과 같은 인물 앨범(미리 골라 둔다).
        let albums: Set<UUID>
        /// 합쳐서 남은 사람. 고른 인물 앨범과 잇는다.
        let person: UUID
    }

    init(source: PersonSummary) {
        sources = [source]
        candidates = nil
    }

    init(sources: [PersonSummary], candidates: [PersonSummary], onMerged: @escaping () -> Void = {}) {
        self.sources = sources
        self.candidates = candidates
        self.onMerged = onMerged
    }

    /// 여러 사람 가운데 남길 사람을 고르는 경우.
    private var choosingKeeper: Bool { sources.count > 1 }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(people) { person in
                        Button { target = person } label: {
                            HStack(spacing: 12) {
                                FaceThumbnail(assetID: person.faceAssetID, box: person.faceBox, size: 44)
                                VStack(alignment: .leading) {
                                    Text(person.displayName).foregroundStyle(.primary)
                                    Text("사진 \(person.photoCount.formatted())장").font(.footnote).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if choosingKeeper, person.id == suggested?.id {
                                    Text("추천").font(.caption.weight(.semibold)).foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                        .accessibilityIdentifier("merge-target")
                    }
                } footer: {
                    if choosingKeeper {
                        Text("고른 사람의 이름이 남고, 나머지 \(sources.count - 1)명의 사진이 모두 이 사람으로 모여요.")
                    }
                }
            }
            .navigationTitle(choosingKeeper ? "누구로 합칠까요?" : "누구와 합칠까요?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } } }
            .confirmationDialog(question, isPresented: Binding(get: { target != nil }, set: { if !$0 { target = nil } }),
                                titleVisibility: .visible) {
                Button("합치기") {
                    guard let target else { return }
                    let ids = sources.map(\.id).filter { $0 != target.id }
                    Task {
                        await indexer.merge(ids, into: target.id)
                        onMerged()
                        showAlbumStep(for: target)
                    }
                }
            } message: {
                Text("사진이 한 사람으로 모여요. 이 사람은 확인한 사람으로 고정돼요.")
            }
            .navigationDestination(item: $merged) { photos in
                AddToAlbumsForm(assetIDs: photos.assetIDs, preselected: photos.albums, linkPerson: photos.person,
                                title: "앨범에도 넣을까요?", cancelTitle: "건너뛰기") { _ in dismiss() }
            }
        }
        .presentationDetents([.medium, .large])
        .task {
            if let candidates {
                // 이름 있는 사람, 사진 많은 사람 순(남길 사람으로 알맞은 순).
                people = candidates.sorted { ($0.name == nil ? 1 : 0, -$0.photoCount) < ($1.name == nil ? 1 : 0, -$1.photoCount) }
            } else if let container = indexer.container {
                let ids = Set(sources.map(\.id))
                people = PeopleQuery.people(in: container, includeHidden: true).filter { !ids.contains($0.id) }
            }
        }
    }

    private var suggested: PersonSummary? { people.first }

    /// 합친 사람의 사진을 기존 앨범에도 넣을 수 있게 다음 단계로 넘어간다.
    private func showAlbumStep(for target: PersonSummary) {
        guard let container = indexer.container,
              let person = PeopleQuery.people(in: container, includeHidden: true, minimumPhotos: 0).first(where: { $0.id == target.id }),
              !person.assetIDs.isEmpty
        else { dismiss(); return }
        let names = Set((sources + [target]).compactMap(\.name))
        let matching = ((try? albums.fetch(FetchDescriptor<Album>())) ?? []).filter { $0.kind == .person && names.contains($0.title) }
        merged = MergedPhotos(assetIDs: person.assetIDs, albums: Set(matching.map(\.id)), person: person.id)
    }

    private var question: String {
        guard let target else { return "" }
        if choosingKeeper { return "\(sources.count)명을 ‘\(target.displayName)’\(Josa.으로로(target.displayName)) 합칠까요?" }
        guard let source = sources.first else { return "" }
        return "‘\(source.displayName)’\(Josa.을를(source.displayName)) ‘\(target.displayName)’에 합칠까요?"
    }
}
