import Combine
import Photos
import SwiftData
import SwiftUI

/// 정리: 아직 어느 앨범에도 없는 사진을 모아 보여 주고, 골라서 앨범에 넣는다.
/// "모든 사진"으로 바꾸면 이미 앨범에 든 사진도 보여서 한 사진을 여러 앨범(2024년, 제주 여행)에 넣을 수 있다.
struct OrganizeView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    /// 사진이 앨범에 들어가거나 빠질 때 다시 구하려고 지켜본다. 이미 앨범에 든 사진을 다른 앨범에 넣어도 바뀐다.
    @Query private var links: [AlbumPhoto]
    @ObservedObject private var access = PhotoAccess.shared
    @ObservedObject private var pro = ProStore.shared

    @Environment(\.modelContext) private var context
    /// 미정리 사진. 보관함 전체를 훑어야 해서 백그라운드에서 구한다.
    @State private var libraryIDs: [String] = []
    /// 이미 앨범에 들어 있는 사진과 그 사진이 든 앨범 이름. 잠긴 앨범 이름은 넣지 않는다.
    @State private var albumNames: [String: [String]] = [:]
    /// 지금 격자에 보이는 사진. 그릴 때마다 수천 장을 거르지 않게 미리 구해 둔다.
    @State private var items: [String] = []
    /// 사람으로 거르기 전의 사진(미정리 또는 모든 사진). 사람 칩의 사진 수를 센다.
    @State private var baseIDs: Set<String> = []
    /// 사진마다 나온 사람. 인물 찾기를 켠 Pro 사용자만.
    @State private var peopleIndex = PeopleIndex.empty
    /// 이 사람이 나온 사진만 본다. 고른 사진의 사람 칩을 누르면 정해진다.
    @State private var personFilter: UUID?
    /// 사진마다 찍은 해. 격자 오른쪽 연도 막대에 쓴다.
    @State private var photoYears: [String: Int] = [:]
    @State private var yearMarks: [YearMark] = []
    /// 스크롤마다 바뀌므로 지켜보지 않고 들고만 있는다(막대만 지켜본다).
    @State private var yearScroll = YearScrollState()
    @AppStorage("organizeShowsAll") private var showsAll = false
    /// 오래된 사진부터 볼지. 기본은 사진 앱처럼 최신순.
    @AppStorage("organizeOldestFirst") private var oldestFirst = false
    @State private var reloadToken = 0
    @State private var loaded = false
    @State private var selected: Set<String> = []
    @State private var showAlbums = false
    /// 크게 보고 있는 사진.
    @State private var viewing: ViewingPhoto?
    /// 크게 보는 사진. 닫을 때 이 칸으로 줄어든다(앨범 화면과 같은 줌 전환).
    @State private var zoomID: String?
    @Namespace private var zoom
    @State private var addedCount = 0
    /// 지우기 요청이 도는 중. 두 번 눌러 확인 창이 겹치지 않게 한다.
    @State private var deleting = false
    /// 지운 뒤 아래에 잠깐 띄우는 안내.
    @State private var notice: String?
    @State private var deletedCount = 0

    // 꾹 눌러 끌어 고르기. 손가락이 있는 곳은 화면 전체 좌표로 받고, 격자 위치를 빼서 칸을 찾는다.
    @State private var isPressing = false
    @State private var drag: GridSelection.Drag?
    @State private var dragLocation: CGPoint?
    /// 격자와 화면의 위치. 스크롤하는 매 프레임 바뀌므로 화면을 다시 그리지 않는 상자에 둔다.
    @State private var geometry = GridGeometry()
    @State private var autoScroll: Task<Void, Never>?
    @State private var autoScrollDirection = 0
    @State private var dragTicks = 0
    /// 끌어서 고른 직후 손을 뗄 때 같은 칸의 탭이 한 번 더 눌리지 않게 막는다.
    @State private var ignoreTapsUntil = Date.distantPast
    private static let gridColumns = 3
    private static let gridSpacing: CGFloat = 2

    /// 다시 구해야 하는 때: 권한이 바뀌거나, 앨범에 든 사진 수가 바뀌거나, 탭에 다시 들어왔을 때.
    private struct LoadKey: Equatable {
        let status: Int
        let linkCount: Int
        let token: Int
    }

    var body: some View {
        NavigationStack {
            Group {
                if access.status == .denied || access.status == .restricted {
                    ContentUnavailableView {
                        Label("사진에 접근할 수 없어요", systemImage: "lock")
                    } description: {
                        Text("설정에서 Pholio의 사진 접근을 허용하면 정리할 사진이 여기에 보여요.")
                    } actions: {
                        Button("설정 열기") {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                    }
                } else if !loaded {
                    ProgressView("사진 불러오는 중")
                } else if items.isEmpty {
                    ScrollView {
                        AutoClassifySection()
                        scopePicker
                        if showsAll {
                            ContentUnavailableView("사진이 없어요", systemImage: "photo")
                        } else {
                            ContentUnavailableView {
                                Label("모두 정리했어요", systemImage: "checkmark.circle")
                            } description: {
                                Text("사진 보관함의 모든 사진이 앨범에 들어 있어요. 다른 앨범에도 넣으려면 ‘모든 사진’을 보세요.")
                            }
                        }
                    }
                } else {
                    grid(items)
                }
            }
            .navigationTitle(selected.isEmpty ? "정리" : "\(selected.count)장 선택됨")
            .toolbar {
                if !selected.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("취소") { selected = [] }
                    }
                }
                if !items.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(selected.count == items.count ? "선택 해제" : "전체 선택") {
                            selected = selected.count == items.count ? [] : Set(items)
                        }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    if let notice {
                        DeletionNotice(text: notice)
                            .padding(.horizontal, 20)
                            .transition(.opacity)
                    }
                    if !selected.isEmpty {
                        VStack(spacing: 8) {
                            personChips
                            // 접근성 글자 크기에서는 두 버튼을 위아래로 쌓아 글자를 줄이지 않는다.
                            let layout = typeSize.isAccessibilitySize
                                ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 12))
                            layout {
                                DeleteCircleButton(count: selected.count, disabled: deleting) {
                                    delete(items.filter { selected.contains($0) })
                                }
                                Button {
                                    showAlbums = true
                                } label: {
                                    Text("\(selected.count)장 앨범에 넣기")
                                        .font(.headline)
                                        .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                                        .multilineTextAlignment(.center)
                                        .frame(maxWidth: .infinity, minHeight: 28)
                                }
                                .buttonStyle(.prominent)
                                .buttonBorderShape(.capsule)
                            }
                            .padding(.horizontal, 20)
                        }
                        .transition(.opacity.combined(with: .offset(y: 16)))
                    }
                }
                .padding(.bottom, selected.isEmpty && notice == nil ? 0 : 8)
            }
            .animation(reduceMotion ? Motion.reduced : Motion.settle, value: notice)
            // 안내는 몇 초 뒤 스스로 사라진다. VoiceOver에는 바로 읽어 준다.
            .task(id: notice) {
                guard let notice else { return }
                AccessibilityNotification.Announcement(notice).post()
                try? await Task.sleep(for: .seconds(6))
                if self.notice == notice { self.notice = nil }
            }
            // 지우기는 "좋은 일"이 아니라 성공 진동 대신 가볍게 알린다.
            .sensoryFeedback(.impact(weight: .light), trigger: deletedCount)
            .animation(reduceMotion ? Motion.reduced : Motion.settle, value: selected.isEmpty)
            .fullScreenCover(item: $viewing) { photo in
                OrganizePhotoViewer(
                    items: items, albumNames: albumNames, selected: $selected, currentID: photo.id,
                    onDelete: { await performDelete($0) },
                    onCurrentChange: { zoomID = $0 }
                )
                .zoomDestination(id: zoomID, in: zoom)
            }
            .sheet(isPresented: $showAlbums) {
                AddToAlbumsSheet(assetIDs: items.filter { selected.contains($0) }) {
                    selected = []
                    addedCount += 1
                }
            }
            // 사진이 앨범에 들어간 그 순간에만 알린다.
            .sensoryFeedback(.success, trigger: addedCount)
            .task(id: LoadKey(status: access.status.rawValue, linkCount: links.count, token: reloadToken)) {
                await load()
                await loadPeople()
                refreshAuto()
            }
            .onChange(of: pro.isPro) { _, _ in refreshAuto() }
            // 보이지 않게 된 사진이 선택에 남아 같이 들어가지 않게 한다.
            .onChange(of: showsAll) { _, _ in updateItems() }
            .onChange(of: personFilter) { _, _ in updateItems() }
            .onChange(of: oldestFirst) { _, _ in updateItems() }
            // 얼굴 분석이 도는 동안에는 묶음마다 바뀌므로, 잠잠해지면 한 번 다시 읽는다.
            .onReceive(PeopleIndexer.shared.$revision.debounce(for: .seconds(2), scheduler: RunLoop.main)) { _ in
                Task { await loadPeople() }
            }
            // 사진 앱 등에서 사진을 지우거나 넣었으면 다시 읽는다(지운 사진이 빈 칸으로 남지 않게).
            .onReceive(NotificationCenter.default.publisher(for: .photoLibrarySettled)) { _ in
                if loaded { reloadToken += 1 }
            }
            // 다른 앱에서 사진이 늘었을 수 있으니 탭에 들어올 때마다 다시 본다.
            .onAppear { if loaded { reloadToken += 1 } }
        }
        // 고르는 중에는 아래 바가 자리를 쓰므로 iOS 26.1 미만의 미니 바를 숨긴다.
        .hidesLegacyMiniBar(!selected.isEmpty)
    }

    private func grid(_ items: [String]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                gridContent(items, proxy: proxy)
            }
            .overlay(alignment: .trailing) {
                // 해가 둘 이상일 때만. 한 해뿐이면 넘길 곳이 없다.
                if yearMarks.count > 1 {
                    YearScrubber(state: yearScroll, marks: yearMarks, count: items.count) { index in
                        guard items.indices.contains(index) else { return }
                        proxy.scrollTo(items[index], anchor: .top)
                    }
                }
            }
            // 끌어서 고르는 동안에는 손가락이 화면을 밀지 않는다. 끝으로 가면 대신 저절로 넘긴다.
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { geometry.viewport = $0 }
            .sensoryFeedback(.selection, trigger: dragTicks)
            // 크게 보며 넘긴 사진의 칸을 화면에 둔다. 닫을 때 그 칸으로 줄어든다.
            .onChange(of: zoomID) { _, id in
                if viewing != nil, let id { proxy.scrollTo(id, anchor: .center) }
            }
            // 순서를 바꾸면 새 순서의 처음부터 본다.
            .onChange(of: oldestFirst) { _, _ in
                if let first = self.items.first { proxy.scrollTo(first, anchor: .top) }
            }
        }
    }

    private func gridContent(_ items: [String], proxy: ScrollViewProxy) -> some View {
        // 스크롤 뷰가 원래 내용을 쌓던 기본 간격 그대로.
        VStack {
            AutoClassifySection()
            scopePicker
            if let person = personFilter.flatMap({ peopleIndex.people[$0] }) {
                filterBar(person)
            }
            HStack(alignment: .firstTextBaseline) {
            Text(personFilter.flatMap { peopleIndex.people[$0] }.map { "\($0.displayName) 사진 \(items.count.formatted())장 · 오른쪽 위 ‘전체 선택’으로 한 번에 고를 수 있어요" } ?? (showsAll
                 ? "사진 \(items.count.formatted())장 · 앨범에 든 사진도 다른 앨범에 넣을 수 있어요"
                 : "미정리 사진 \(items.count.formatted())장 · 아직 어느 앨범에도 없는 사진"))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("unsorted-count")
                sortMenu
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 8)
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: Self.gridSpacing), count: Self.gridColumns),
                spacing: Self.gridSpacing
            ) {
                ForEach(items, id: \.self) { id in
                    cell(id, isOn: selected.contains(id)).id(id)
                }
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                geometry.grid = frame
                // 화면 맨 위 줄의 첫 사진. 연도 막대가 지금 보는 해를 띄운다.
                let top = geometry.viewport.minY - frame.minY
                let row = top > 0 ? layout.row(at: top) : 0
                yearScroll.scrolled(to: min(row * Self.gridColumns, max(items.count - 1, 0)))
            }
            .background {
                ScrollLongPress(
                    quickStart: !selected.isEmpty,
                    shouldBegin: { [geometry] in geometry.grid.contains($0) },
                    onChange: { location in
                        isPressing = true
                        dragLocation = location
                        extend(items)
                        followEdge(items, proxy: proxy)
                    },
                    onEnd: endDrag
                )
            }
            .accessibilityIdentifier("unsorted-grid")
            .animation(reduceMotion ? Motion.reduced : Motion.settle, value: items.count)
        }
    }

    // MARK: 꾹 눌러 끌어 고르기

    private var layout: GridSelection.Layout {
        GridSelection.Layout(columns: Self.gridColumns, spacing: Self.gridSpacing, width: geometry.grid.width)
    }

    /// 손가락이 있는 칸까지 선택을 넓히거나 줄인다.
    private func extend(_ items: [String]) {
        guard let location = dragLocation, !items.isEmpty else { return }
        let point = CGPoint(x: location.x - geometry.grid.minX, y: location.y - geometry.grid.minY)
        guard let index = layout.index(at: point, count: items.count) else { return }
        if drag == nil { drag = GridSelection.Drag(anchor: index, items: items, selected: selected) }
        guard let drag else { return }
        let next = drag.selection(to: index, in: items)
        if next != selected {
            selected = next
            dragTicks += 1
        }
    }

    /// 손가락이 화면 위·아래 끝에 있으면 그쪽으로 한 줄씩 넘기며 계속 고른다.
    private func followEdge(_ items: [String], proxy: ScrollViewProxy) {
        guard let y = dragLocation?.y else { return }
        let edge: CGFloat = 80
        let direction = y > geometry.viewport.maxY - edge ? 1 : (y < geometry.viewport.minY + edge ? -1 : 0)
        guard direction != autoScrollDirection else { return }
        autoScroll?.cancel()
        autoScrollDirection = direction
        guard direction != 0 else {
            autoScroll = nil
            return
        }
        autoScroll = Task { @MainActor in
            while !Task.isCancelled, isPressing {
                // 지금 화면 끝에 걸친 줄의 한 줄 너머를 끝에 맞춘다.
                let edgeY = (direction > 0 ? geometry.viewport.maxY : geometry.viewport.minY) - geometry.grid.minY
                let row = layout.row(at: edgeY) + direction
                let target = min(max(row * Self.gridColumns, 0), items.count - 1)
                withAnimation(.linear(duration: 0.15)) {
                    proxy.scrollTo(items[target], anchor: direction > 0 ? .bottom : .top)
                }
                try? await Task.sleep(for: .milliseconds(150))
                extend(items)
            }
        }
    }

    private func endDrag() {
        isPressing = false
        autoScroll?.cancel()
        autoScroll = nil
        autoScrollDirection = 0
        if drag != nil { ignoreTapsUntil = .now.addingTimeInterval(0.4) }
        drag = nil
        dragLocation = nil
    }

    private var scopePicker: some View {
        Picker("보기", selection: $showsAll) {
            Text("미정리").tag(false)
            Text("모든 사진").tag(true)
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 20)
        .padding(.bottom, 4)
        .accessibilityIdentifier("organize-scope")
    }

    private var sortMenu: some View {
        Menu {
            Picker("정렬", selection: $oldestFirst) {
                Text("최신순").tag(false)
                Text("오래된 순").tag(true)
            }
        } label: {
            Label(oldestFirst ? "오래된 순" : "최신순", systemImage: "arrow.up.arrow.down")
                .font(.footnote.weight(.medium))
                .fixedSize()
        }
        .accessibilityIdentifier("organize-sort")
    }

    private func cell(_ id: String, isOn: Bool) -> some View {
        let names = albumNames[id]
        let traits: AccessibilityTraits = isOn ? .isSelected : []
        // 사진 앱처럼 고르는 중이 아니면 눌러서 크게 보고, 고르는 중이면 눌러서 고른다.
        // 오른쪽 아래 동그라미는 언제나 고르기다.
        return Button {
            guard Date.now >= ignoreTapsUntil else { return }
            if selected.isEmpty {
                zoomID = id
                viewing = ViewingPhoto(id: id)
            } else {
                toggle(id)
            }
        } label: {
            AssetImage(id: id, pixels: 320)
                .aspectRatio(1, contentMode: .fit)
                .overlay { if isOn { Color.white.opacity(0.28) } }
                .overlay(alignment: .topLeading) {
                    // 모든 사진에서 이미 앨범에 든 사진을 구분한다.
                    if showsAll, let names {
                        AlbumTag(names: names).padding(4)
                    }
                }
        }
        .buttonStyle(PressableStyle(scale: 0.96))
        .accessibilityLabel(Text(Self.label(names)))
        .accessibilityHint(Text(selected.isEmpty ? "크게 봅니다" : "고르거나 풉니다"))
        .accessibilityIdentifier("unsorted-photo")
        .accessibilityAddTraits(traits)
        .overlay(alignment: .bottomTrailing) {
            Button {
                guard Date.now >= ignoreTapsUntil else { return }
                toggle(id)
            } label: {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, isOn ? Color.accentColor : Color.clear)
                    .shadow(color: .black.opacity(0.35), radius: 2)
                    .padding(6)
                    // 작은 동그라미도 손끝으로 누르기 쉽게 칸 모서리를 넉넉히 잡는다.
                    .frame(width: 44, height: 44, alignment: .bottomTrailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(isOn ? "선택 해제" : "선택"))
            .accessibilityIdentifier("unsorted-select")
        }
        // 누른 칸에서 커지며 열리고, 아래로 끌어 닫으면 보던 사진의 칸으로 돌아간다.
        .zoomSource(id: Optional(id), in: zoom, cornerRadius: 0)
    }

    private func toggle(_ id: String) {
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
    }

    /// 자동 분류 제안을 다시 구한다.
    private func refreshAuto() {
        guard access.status == .authorized || access.status == .limited else { return }
        AutoClassifyModel.shared.refresh(container: context.container)
    }

    /// 사진마다 든 앨범 이름. 보관함 순서대로 놓되 연도 앨범은 맨 뒤로 보낸다.
    /// "2024년"보다 "24년 제주 여행"처럼 더 구체적인 앨범이 라벨에 먼저 보이게 한다.
    /// 잠긴 앨범은 이름을 숨기고, 그 앨범에만 든 사진은 빈 목록으로 둔다(앨범에 들었다는 것만 안다).
    nonisolated static func albumNames(in context: ModelContext) -> [String: [String]] {
        let sorted = (try? context.fetch(FetchDescriptor<Album>(sortBy: [SortDescriptor(\.sortIndex)]))) ?? []
        let albums = sorted.filter { $0.kind != .year } + sorted.filter { $0.kind == .year }
        var names: [String: [String]] = [:]
        for album in albums {
            for link in album.links {
                guard let id = link.photo?.assetIdentifier else { continue }
                names[id, default: []].append(contentsOf: album.isLocked ? [] : [album.title])
            }
        }
        return names
    }

    static func label(_ names: [String]?) -> String {
        guard let names else { return "미정리 사진" }
        return names.isEmpty ? "앨범에 든 사진" : "앨범 \(names.joined(separator: ", "))에 든 사진"
    }

    /// 고른 사진에 나온 사람. 누르면 그 사람이 나온 사진만 남는다.
    @ViewBuilder private var personChips: some View {
        let people = personFilter == nil ? peopleIndex.people(in: selected) : []
        if !people.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(people) { person in
                        let count = person.assetIDs.reduce(0) { $0 + (baseIDs.contains($1) ? 1 : 0) }
                        Button { personFilter = person.id } label: {
                            HStack(spacing: 6) {
                                FaceThumbnail(assetID: person.faceAssetID, box: person.faceBox, size: 26)
                                Text("\(person.displayName) 사진만 · \(count.formatted())장")
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                            }
                            .padding(.leading, 4)
                            .padding(.trailing, 12)
                            .padding(.vertical, 4)
                            .background(.regularMaterial, in: Capsule())
                        }
                        .buttonStyle(PressableStyle())
                        .accessibilityLabel("\(person.displayName) 사진 \(count)장만 보기")
                        .accessibilityIdentifier("person-filter-chip")
                    }
                }
            }
            .contentMargins(.horizontal, 20, for: .scrollContent)
            .scrollIndicators(.hidden)
        }
    }

    private func filterBar(_ person: PersonSummary) -> some View {
        HStack(spacing: 8) {
            FaceThumbnail(assetID: person.faceAssetID, box: person.faceBox, size: 28)
            Text("\(person.displayName) 사진만 보는 중")
                .font(.subheadline.weight(.semibold))
            Spacer()
            Button("모두 보기") { personFilter = nil }
                .font(.subheadline)
                .accessibilityIdentifier("person-filter-clear")
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 4)
    }

    /// 사진마다 나온 사람을 다시 읽는다. 인물 찾기를 켠 사람만.
    private func loadPeople() async {
        guard PeopleSettings.isEnabled, let container = PeopleIndexer.shared.container else {
            if peopleIndex != .empty { peopleIndex = .empty }
            return
        }
        let index = await Task.detached(priority: .userInitiated) { PeopleIndex(people: PeopleQuery.people(in: container)) }.value
        guard index != peopleIndex else { return }
        peopleIndex = index
        if personFilter != nil { updateItems() }
    }

    private func updateItems() {
        let base = showsAll ? libraryIDs : libraryIDs.filter { albumNames[$0] == nil }
        baseIDs = Set(base)
        var next = oldestFirst ? Array(base.reversed()) : base
        if let id = personFilter {
            let photos = Set(peopleIndex.people[id]?.assetIDs ?? [])
            let all = next
            next = all.filter(photos.contains)
            // 그 사람 사진을 다 넣었으면(또는 사람이 사라졌으면) 거르기를 푼다.
            if next.isEmpty {
                personFilter = nil
                next = all
            }
        }
        if next != items {
            items = next
            yearMarks = YearMark.marks(for: next, years: photoYears)
        }
        // 보이지 않게 된 사진이 선택에 남아 같이 들어가지 않게 한다.
        selected.formIntersection(next)
    }

    private func delete(_ ids: [String]) {
        Task { await performDelete(ids) }
    }

    /// 사진 보관함에서 지운다(iOS 확인 창). 지웠으면 목록과 선택에서 바로 빼고 안내를 띄운다.
    /// 취소면 아무것도 바꾸지 않는다(선택도 그대로).
    @discardableResult
    private func performDelete(_ ids: [String]) async -> PhotoDeletionOutcome {
        guard !deleting, !ids.isEmpty else { return .cancelled }
        deleting = true
        defer { deleting = false }
        let outcome = await PhotoDeleter().delete(ids, store: AlbumStore(context: context))
        if case let .deleted(gone, _) = outcome {
            let removed = Set(gone)
            libraryIDs.removeAll(where: removed.contains)
            for id in removed { albumNames[id] = nil }
            selected = Self.selection(selected, after: outcome)
            updateItems()
            deletedCount += 1
            reloadToken += 1
        }
        notice = outcome.message ?? notice
        return outcome
    }

    /// 지운 뒤 남길 선택. 지운 사진만 빼고, 잠겨서 뺀 사진과 취소한 선택은 그대로 둔다.
    static func selection(_ selected: Set<String>, after outcome: PhotoDeletionOutcome) -> Set<String> {
        guard case let .deleted(ids, _) = outcome else { return selected }
        return selected.subtracting(ids)
    }

    private func load() async {
        guard access.status == .authorized || access.status == .limited else {
            loaded = access.status != .notDetermined
            return
        }
        let container = context.container
        let (library, years, names) = await Task.detached(priority: .userInitiated) {
            () -> ([String], [String: Int], [String: [String]]) in
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            let calendar = Calendar.current
            var library: [String] = []
            var years: [String: Int] = [:]
            PHAsset.fetchAssets(with: .image, options: options).enumerateObjects { asset, _, _ in
                library.append(asset.localIdentifier)
                if let date = asset.creationDate { years[asset.localIdentifier] = calendar.component(.year, from: date) }
            }
            return (library, years, Self.albumNames(in: ModelContext(container)))
        }.value
        guard !Task.isCancelled else { return }
        libraryIDs = library
        photoYears = years
        albumNames = names
        // 사진은 같아도 날짜가 바뀌었을 수 있다.
        yearMarks = YearMark.marks(for: items, years: years)
        updateItems()
        loaded = true
    }
}

/// 정리 탭 아래 바의 지우기 버튼. "앨범에 넣기"가 주 동작이라 채우지 않은 빨간 테두리 원으로 둔다.
struct DeleteCircleButton: View {
    let count: Int
    var disabled = false
    let action: () -> Void
    /// 큰 글자에서 아이콘과 함께 원도 커진다.
    @ScaledMetric(relativeTo: .title3) private var diameter: CGFloat = 50

    var body: some View {
        Button(role: .destructive, action: action) {
            Image(systemName: "trash")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.red)
                .frame(width: diameter, height: diameter)
                .background(.regularMaterial, in: Circle())
                .overlay(Circle().strokeBorder(Color.red.opacity(0.7), lineWidth: 1.5))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.5 : 1)
        .accessibilityLabel("\(count)장 삭제")
        .accessibilityHint("사진 보관함에서 지우고 최근 삭제된 항목으로 옮겨요")
        .accessibilityIdentifier("organize-delete")
    }
}

/// 지운 뒤 잠깐 보이는 안내.
struct DeletionNotice: View {
    let text: String

    var body: some View {
        Label {
            Text(text).font(.footnote)
        } icon: {
            Image(systemName: "trash").foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("organize-delete-notice")
    }
}

/// 모든 사진 격자에서 사진이 든 앨범을 칸 위쪽에 작게 붙인다. 여러 앨범이면 첫 앨범 이름 뒤에 나머지 수를 단다.
private struct AlbumTag: View {
    let names: [String]

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "rectangle.stack.fill")
            if let first = names.first {
                Text(first).lineLimit(1)
                if names.count > 1 {
                    Text("+\(names.count - 1)").fontWeight(.semibold).fixedSize()
                }
            }
        }
        .font(.caption2)
        .foregroundStyle(.white)
        .padding(.horizontal, 5)
        .padding(.vertical, 3)
        .background(.black.opacity(0.45), in: Capsule())
        .accessibilityHidden(true)
    }
}

/// 크게 볼 사진. 전체 화면 표시에 쓴다.
private struct ViewingPhoto: Identifiable {
    let id: String
}

/// 격자 위치를 담아 두는 상자. 값이 바뀌어도 화면을 다시 그리지 않는다.
private final class GridGeometry {
    var grid = CGRect.zero
    var viewport = CGRect.zero
}

/// 고른 사진들을 넣을 앨범을 여러 개 고른다.
struct AddToAlbumsSheet: View {
    @Environment(\.dismiss) private var dismiss
    let assetIDs: [String]
    var preselected: Set<UUID> = []
    /// 얼굴로 찾은 사람의 사진을 넣을 때, 그 사람을 고른 인물 앨범과 잇는다.
    var linkPerson: UUID?
    /// 넣은 앨범 수(건너뛰면 0).
    var onDone: (Int) -> Void = { _ in }

    init(assetIDs: [String], preselected: Set<UUID> = [], linkPerson: UUID? = nil, onDone: @escaping (Int) -> Void) {
        self.assetIDs = assetIDs
        self.preselected = preselected
        self.linkPerson = linkPerson
        self.onDone = onDone
    }

    init(assetIDs: [String], onDone: @escaping () -> Void) {
        self.init(assetIDs: assetIDs) { count in if count > 0 { onDone() } }
    }

    var body: some View {
        NavigationStack {
            AddToAlbumsForm(assetIDs: assetIDs, preselected: preselected, linkPerson: linkPerson) { count in
                dismiss()
                onDone(count)
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// 앨범 고르기 화면 몸통. 다른 시트 안에서 다음 단계로 밀어 넣을 수도 있다(인물 합치기 뒤).
/// 닫기는 부르는 쪽이 `onDone`에서 한다.
struct AddToAlbumsForm: View {
    @Environment(\.modelContext) private var context
    @Query private var albums: [Album]

    let assetIDs: [String]
    var preselected: Set<UUID> = []
    var title = "앨범에 넣기"
    var cancelTitle = "취소"
    /// 얼굴로 찾은 사람의 사진이면 그 사람. 고른 인물 앨범과 잇는다.
    var linkPerson: UUID?
    /// 넣었으면 몇 개 앨범에 넣었는지, 건너뛰었으면 0.
    let onDone: (Int) -> Void

    @State private var selected: Set<UUID> = []
    @State private var signatures: [PhotoSignature] = []

    init(assetIDs: [String], preselected: Set<UUID> = [], linkPerson: UUID? = nil, title: String = "앨범에 넣기", cancelTitle: String = "취소", onDone: @escaping (Int) -> Void) {
        self.assetIDs = assetIDs
        self.preselected = preselected
        self.linkPerson = linkPerson
        self.title = title
        self.cancelTitle = cancelTitle
        self.onDone = onDone
        _selected = State(initialValue: preselected)
    }

    var body: some View {
        AlbumChoiceList(
            selected: $selected,
            signatures: signatures,
            footer: "사진 \(assetIDs.count)장 · 한 사진을 여러 앨범에 넣을 수 있어요. "
                + (linkPerson == nil ? "이미 들어 있는 사진은 건너뛰어요." : "이미 들어 있거나 앨범에서 뺀 사진은 건너뛰어요.")
        )
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(cancelTitle) { onDone(0) }
                .accessibilityIdentifier("albums-skip")
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("완료", action: add).disabled(selected.isEmpty).accessibilityIdentifier("albums-done")
            }
        }
        // 추천은 고른 사진 앞쪽 일부만 보고 정한다.
        .task { signatures = PhotoLibrary.signatures(for: Array(assetIDs.prefix(60))) }
    }

    private func add() {
        let store = AlbumStore(context: context)
        let dates = PhotoLibrary.creationDates(for: assetIDs)
        let assets = assetIDs.map { (id: $0, takenAt: dates[$0]) }
        let targets = albums.filter { selected.contains($0.id) }
        for album in targets {
            // 사람의 사진을 통째로 넣을 때는 사용자가 그 앨범에서 뺀 사진을 되살리지 않는다.
            store.add(assets, to: album, skippingRejected: linkPerson != nil)
        }
        if let person = linkPerson, let album = Self.linkTarget(targets) {
            let albumID = album.id
            Task { await PeopleIndexer.shared.link(person, toAlbum: albumID) }
        }
        let context = context
        Task { await PhotoMetadata.refresh(context: context) }
        onDone(targets.count)
    }

    /// 사람과 이을 앨범: 고른 인물 앨범 가운데 첫째, 인물 앨범이 없으면 하나만 골랐을 때 그 앨범.
    static func linkTarget(_ targets: [Album]) -> Album? {
        targets.first { $0.kind == .person } ?? (targets.count == 1 ? targets.first : nil)
    }
}

/// 목록에서 앨범 한 줄. `isOn`을 주면 선택 표시가 붙는다.
struct AlbumRow: View {
    let album: Album
    var isOn: Bool?
    /// 사진 수 대신 보여 줄 설명(추천 이유 등).
    var detail: String?

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if album.isLocked {
                    Color(.tertiarySystemFill)
                        .overlay { Image(systemName: "lock.fill").foregroundStyle(.secondary) }
                } else if let id = album.coverIdentifier {
                    AssetImage(id: id, pixels: 200)
                } else {
                    Color(.tertiarySystemFill)
                        .overlay { Image(systemName: "photo").foregroundStyle(.secondary) }
                }
            }
            .frame(width: 48, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(album.title)
                Text(detail ?? "사진 \(album.photoCount.formatted())장")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let isOn {
                Spacer()
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isOn ? Color.accentColor : Color.secondary)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isOn == true ? .isSelected : [])
    }
}
