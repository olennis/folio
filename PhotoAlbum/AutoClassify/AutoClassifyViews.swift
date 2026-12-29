import SwiftData
import SwiftUI

/// 정리 탭 맨 위의 "자동 분류". Pro는 제안 카드, 무료는 잠긴 줄을 본다.
/// 인물 앨범 제안도 여기서 하므로, 인물 찾기 켜기·진행률·인물 관리 입구도 이 섹션이 맡는다.
struct AutoClassifySection: View {
    @Environment(\.modelContext) private var context
    @ObservedObject private var model = AutoClassifyModel.shared
    @ObservedObject private var pro = ProStore.shared
    @ObservedObject private var indexer = PeopleIndexer.shared
    @AppStorage(PeopleSettings.enabledKey) private var peopleEnabled = false
    /// 찾은 사람(얼굴 표시용). 비어 있지 않으면 인물 화면 입구를 띄운다.
    @State private var faces: [UUID: PersonSummary] = [:]
    @State private var reviewing: AutoSuggestion?
    @State private var paywall: ProPaywall.Reason?
    @State private var consent = false
    @State private var settings = false

    var body: some View {
        let items = model.suggestions
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text("인물")
                        .font(.title3.bold())
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    if peopleEnabled, !faces.isEmpty {
                        NavigationLink("모두 보기") { PeopleView() }
                            .font(.subheadline)
                            .accessibilityIdentifier("people-all")
                    }
                    // 켜 두었으면 찾은 사람이 없어도(분석 중이어도) 언제나 끄고 지울 수 있어야 한다.
                    if peopleEnabled {
                        Button("인물 설정", systemImage: "gearshape") { settings = true }
                            .labelStyle(.iconOnly)
                            .font(.subheadline)
                            .padding(.leading, 8)
                            .accessibilityIdentifier("people-settings")
                    }
                }
                if peopleEnabled, let p = indexer.progress {
                    VStack(alignment: .leading, spacing: 6) {
                        ProgressView(value: Double(p.done), total: Double(max(p.total, 1)))
                            .accessibilityHidden(true)
                        Text(PeopleProgress.text(done: p.done, total: p.total))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .accessibilityIdentifier("auto-progress")
                    }
                    .padding(.top, 4)
                }
                if peopleEnabled, !items.contains(where: \.asksWho), !faces.values.contains(where: { $0.albumID != nil }) {
                    // 사람을 아직 못 찾았을 때 무엇을 기다리는지 알려 준다.
                    Text(PeopleProgress.hint(isIndexing: indexer.progress != nil))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                        .accessibilityIdentifier("people-hint")
                }
            }
            .padding(.horizontal, 20)

            Group {
                if !peopleEnabled {
                    Button { consent = true } label: {
                        LockedRow(title: "인물 찾기 켜기", detail: "같은 사람이 나온 사진을 인물 앨범으로 묶어 드려요. 얼굴 분석은 기기 안에서만 해요", symbol: "person.crop.circle.badge.plus", badge: "켜기")
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 20)
                    .accessibilityIdentifier("people-enable")
                }
                if let merge = model.lastMerge {
                    UndoBanner(message: "‘\(merge.title)’\(Josa.과와(merge.title)) 합쳤어요") {
                        let context = context
                        Task { await model.undoSamePerson(merge, context: context) }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 20)
                    .task(id: merge.id) {
                        // 실행 취소는 잠깐만 띄운다.
                        try? await Task.sleep(for: .seconds(8))
                        if !Task.isCancelled { withAnimation { model.clearLastMerge(merge) } }
                    }
                    .accessibilityIdentifier("same-person-undo")
                }
                ForEach(model.autoFillNotices) { notice in
                    AutoFillNoticeRow(notice: notice).padding(.horizontal, 20)
                }
                if !items.isEmpty { cards(items) }
            }
        }
        .padding(.bottom, 16)
        .sheet(item: $reviewing) { item in
            if case .samePerson = item.source {
                SamePersonSheet(suggestion: item)
            } else {
                AutoSuggestionSheet(suggestion: item, face: faces(for: item).first)
            }
        }
        .sheet(item: $paywall) { ProPaywall(reason: $0) }
        .sheet(isPresented: $consent) { PeopleConsentView() }
        .sheet(isPresented: $settings) { PeopleSettingsView() }
        .task(id: "\(indexer.revision)#\(peopleEnabled)") { reloadPeople() }
        // 얼굴을 다 살펴봤을 때와, 합치기·이름 바꾸기처럼 사람이 바뀌었을 때 인물 앨범 제안을 새로 구한다.
        // 살펴보는 동안에는 묶음마다 바뀌므로 끝날 때 한 번만.
        .onChange(of: indexer.progress == nil) { _, idle in
            if idle { refreshPeopleSuggestions() }
        }
        .onChange(of: indexer.revision) { _, _ in
            if indexer.progress == nil {
                refreshPeopleSuggestions()
            } else if peopleEnabled {
                // 수만 장이면 다 보기까지 몇 시간이 걸린다. 그동안 찾은 사람도 1분에 한 번씩 꺼내 놓는다.
                model.refreshIfStale(container: context.container)
            }
        }
    }

    /// 카드에 띄울 얼굴. 같은 사람인가요는 두 얼굴을 나란히.
    private func faces(for item: AutoSuggestion) -> [PersonSummary] {
        switch item.source {
        case .person(let id): [faces[id]].compactMap { $0 }
        case .samePerson(let source, let target): [faces[source], faces[target]].compactMap { $0 }
        }
    }

    /// 새 인물 앨범은 무료 한도(한 사람) 안에서만 만든다. 넘으면 결제 화면을 띄운다.
    private func open(_ item: AutoSuggestion) {
        if item.asksWho, case .person(let id) = item.source, !PeopleIndexer.shared.canLink(id) {
            paywall = .morePeople
        } else {
            reviewing = item
        }
    }

    private func refreshPeopleSuggestions() {
        if peopleEnabled { model.refresh(container: context.container) }
    }

    private func reloadPeople() {
        guard peopleEnabled, let container = indexer.container else {
            faces = [:]
            return
        }
        let people = PeopleQuery.people(in: container, includeHidden: true, minimumPhotos: 0)
        faces = Dictionary(people.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    private func cards(_ items: [AutoSuggestion]) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 12) {
                ForEach(items) { item in
                    Button { open(item) } label: { SuggestionCard(suggestion: item, faces: faces(for: item)) }
                        .buttonStyle(PressableStyle())
                        .accessibilityIdentifier("auto-suggestion")
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .contentMargins(.horizontal, 20, for: .scrollContent)
        .scrollIndicators(.hidden)
    }
}

/// "‘하온’에 새 사진 3장을 자동으로 넣었어요". 확인하거나 되돌릴 때까지 남는다. 정리 탭과 앨범 화면에서 쓴다.
struct AutoFillNoticeRow: View {
    @Environment(\.modelContext) private var context
    @Query private var albums: [Album]
    let notice: AutoFillNotice

    init(notice: AutoFillNotice) {
        self.notice = notice
        let id = notice.albumID
        _albums = Query(filter: #Predicate<Album> { $0.id == id })
    }

    var body: some View {
        if let album = albums.first {
            VStack(alignment: .leading, spacing: 8) {
                Label(message(album), systemImage: "wand.and.stars")
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 20) {
                    Button("되돌리기") {
                        withAnimation(Motion.settle) { AutoClassifyModel.shared.undoAutoFill(notice, context: context) }
                    }
                    .accessibilityIdentifier("auto-fill-undo")
                    Button("확인") {
                        withAnimation(Motion.settle) { AutoClassifyModel.shared.acknowledgeAutoFill(notice) }
                    }
                    .accessibilityIdentifier("auto-fill-ok")
                }
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.borderless)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("auto-fill-notice")
        }
    }

    private func message(_ album: Album) -> String {
        // 잠긴 앨범의 이름은 앨범 밖에서 보여 주지 않는다.
        let name = album.isLocked ? "비밀 앨범" : "‘\(album.title)’"
        return "\(name)에 새 사진 \(notice.assetIDs.count.formatted())장을 자동으로 넣었어요"
    }
}

/// 앨범 화면 위쪽에 놓는, 이 앨범의 자동 넣기 알림.
struct AutoFillNotices: View {
    @ObservedObject private var model = AutoClassifyModel.shared
    let albumID: UUID

    var body: some View {
        ForEach(model.autoFillNotices.filter { $0.albumID == albumID }) { notice in
            AutoFillNoticeRow(notice: notice)
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
        }
    }
}

/// 앨범 메뉴의 "새 사진 자동으로 넣기".
struct AutoFillToggle: View {
    @ObservedObject private var model = AutoClassifyModel.shared
    let albumID: UUID
    /// 켰을 때 무엇을 자동으로 넣는지 알려 준다.
    @Binding var explains: Bool

    var body: some View {
        let isOn = Binding<Bool>(
            get: { model.isAutoFillOn(albumID) },
            set: { on in
                model.setAutoFill(on, for: albumID)
                if on { explains = true }
            }
        )
        Toggle("새 사진 자동으로 넣기", systemImage: "wand.and.stars", isOn: isOn)
            .accessibilityIdentifier("auto-fill-toggle")
    }
}

/// 앨범 화면에 붙인다. 사람과 이어진 앨범인지 확인하고, 설정을 켰을 때 안내를 띄운다.
struct AutoFillSetup: ViewModifier {
    let albumID: UUID
    @Binding var hasPerson: Bool
    @Binding var explains: Bool

    func body(content: Content) -> some View {
        content
            .task { hasPerson = PeopleSettings.isEnabled && PeopleIndexer.shared.linkedPerson(toAlbum: albumID) != nil }
            .alert("새 사진 자동으로 넣기를 켰어요", isPresented: $explains) {
                Button("확인", role: .cancel) {}
            } message: {
                Text("지금부터 찍은 사진 가운데 이 사람이 확실한 것만 넣어요. 애매한 사진은 지금처럼 정리 탭에서 물어보고, 자동으로 넣은 사진은 한 번에 되돌릴 수 있어요.")
            }
    }
}

/// 제안 카드 한 장: 대표 사진, 앨범 이름, 설명. 인물 제안은 흐린 사진 위에 얼굴을 크게 띄운다.
private struct SuggestionCard: View {
    let suggestion: AutoSuggestion
    var faces: [PersonSummary] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            cover
                .frame(width: 180, height: 132)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(alignment: .topLeading) {
                    Image(systemName: suggestion.symbol)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(7)
                        .labelGlass(cornerRadius: 14)
                        .environment(\.colorScheme, .dark)
                        .padding(8)
                }
            Text(suggestion.title.isEmpty ? "누구예요?" : suggestion.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Text(suggestion.detail)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: 180, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var cover: some View {
        if faces.isEmpty {
            AlbumCover(identifier: suggestion.assetIDs.first, pixels: 500)
        } else {
            ZStack {
                AlbumCover(identifier: suggestion.assetIDs.first, pixels: 200)
                    .blur(radius: 14)
                    .overlay(Color.black.opacity(0.25))
                HStack(spacing: -18) {
                    ForEach(faces) { face in
                        FaceThumbnail(assetID: face.faceAssetID, box: face.faceBox, size: faces.count > 1 ? 80 : 96)
                            .overlay(Circle().strokeBorder(.white, lineWidth: 3))
                            .shadow(color: .black.opacity(0.3), radius: 6, y: 2)
                    }
                }
            }
            .accessibilityIdentifier("auto-suggestion-face")
        }
    }
}

/// 제안을 확인하는 화면. 사진을 빼고, 새 앨범이면 이름을 고친 뒤 넣는다.
struct AutoSuggestionSheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var model = AutoClassifyModel.shared
    let suggestion: AutoSuggestion
    /// 새 인물 앨범이면 그 사람의 얼굴.
    let face: PersonSummary?

    @State private var selected: Set<String>
    /// VoiceOver가 사진마다 읽을 찍은 날.
    @State private var dates: [String: Date] = [:]
    @State private var title: String
    @State private var applied = 0
    @FocusState private var naming: Bool

    init(suggestion: AutoSuggestion, face: PersonSummary? = nil) {
        self.suggestion = suggestion
        self.face = face
        _selected = State(initialValue: Set(suggestion.assetIDs))
        _title = State(initialValue: suggestion.title)
    }

    private var name: String { title.trimmingCharacters(in: .whitespaces) }

    private var isNew: Bool { suggestion.targetAlbumID == nil }
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 3)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    if isNew {
                        HStack(spacing: 14) {
                            FaceThumbnail(assetID: face?.faceAssetID, box: face?.faceBox, size: 64)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("누구예요?")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                TextField("이름 (예: 하온)", text: $title)
                                    .font(.title2.bold())
                                    .focused($naming)
                                    .submitLabel(.done)
                                    .accessibilityIdentifier("auto-title")
                            }
                        }
                        .padding(.bottom, 6)
                    } else {
                        Text(title).font(.title2.bold())
                    }
                    Text("\(suggestion.reason) · \(suggestion.detail)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text("빼고 싶은 사진은 눌러서 선택을 풀어 주세요.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if isNew, !ProStore.shared.isPro {
                        // 두 번째 사람에서 결제 화면을 보고 놀라지 않게, 무료 범위를 먼저 알려 준다.
                        Label("한 사람의 앨범은 무료로 끝까지 만들 수 있어요. 두 번째 사람부터는 Pholio Pro예요.", systemImage: "gift")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.top, 4)
                            .accessibilityIdentifier("auto-free-note")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.bottom, 12)

                LazyVGrid(columns: columns, spacing: 2) {
                    ForEach(Array(suggestion.assetIDs.enumerated()), id: \.element) { index, id in
                        cell(id, index: index, isOn: selected.contains(id))
                    }
                }
            }
            .task { dates = PhotoLibrary.creationDates(for: suggestion.assetIDs) }
            .navigationTitle(isNew ? "인물 앨범 만들기" : "새 사진 채우기")
            .navigationBarTitleDisplayMode(.inline)
            // 이름 없는 사람이면 바로 이름을 적게 한다.
            .onAppear { if isNew, name.isEmpty { naming = true } }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("이 제안 숨기기", systemImage: "eye.slash") {
                            model.dismiss(suggestion)
                            dismiss()
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("더 보기")
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button(action: apply) {
                    Text(actionTitle)
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.prominent)
                .buttonBorderShape(.capsule)
                .disabled(selected.isEmpty || name.isEmpty)
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .background(Color(.systemBackground))
                .accessibilityIdentifier("auto-apply")
            }
        }
        .sensoryFeedback(.success, trigger: applied)
    }

    private var actionTitle: String {
        if isNew {
            return name.isEmpty ? "이름을 적어 주세요" : "‘\(name)’ 앨범 만들기 · \(selected.count.formatted())장"
        }
        return "‘\(title)’에 \(selected.count.formatted())장 넣기"
    }

    private func cell(_ id: String, index: Int, isOn: Bool) -> some View {
        let traits: AccessibilityTraits = isOn ? .isSelected : []
        return Button {
            if isOn { selected.remove(id) } else { selected.insert(id) }
        } label: {
            AssetImage(id: id, pixels: 320)
                .aspectRatio(1, contentMode: .fit)
                .opacity(isOn ? 1 : 0.45)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, isOn ? Color.accentColor : Color.clear)
                        .shadow(color: .black.opacity(0.35), radius: 2)
                        .padding(6)
                }
        }
        .buttonStyle(PressableStyle(scale: 0.96))
        .accessibilityLabel(Text(verbatim: SpokenPhoto.label("사진 \(index + 1)", date: dates[id])))
        .accessibilityAddTraits(traits)
    }

    private func apply() {
        let ids = suggestion.assetIDs.filter(selected.contains)
        let (suggestion, name, context) = (suggestion, name, context)
        // 만든 앨범(Sendable 아님)을 작업 밖으로 내보내지 않는다.
        Task { _ = await model.apply(suggestion, title: name, assetIDs: ids, context: context) }
        applied += 1
        dismiss()
    }
}

/// "같은 사람인가요?": 앨범과 이어지지 않은 사람의 사진을 보여 주고, 인물 앨범의 사람과 같은지 묻는다.
/// 같으면 합치고 사진을 앨범에 넣는다. 아니면 다시 묻지 않는다.
struct SamePersonSheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var model = AutoClassifyModel.shared
    let suggestion: AutoSuggestion

    @State private var target: PersonSummary?
    @State private var source: PersonSummary?
    @State private var answered = 0
    @State private var dates: [String: Date] = [:]

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 3)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    HStack(spacing: 16) {
                        face(source, label: "이 사람")
                        Image(systemName: "equal.circle")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        face(target, label: suggestion.title)
                    }
                    Text("‘\(suggestion.title)’ 앨범의 사람과 같은 사람인가요?")
                        .font(.title3.bold())
                        .multilineTextAlignment(.center)
                    Text("같은 사람이면 한 사람으로 합치고, 사진 \(suggestion.assetIDs.count.formatted())장을 ‘\(suggestion.title)’에 넣어요. 합친 뒤에도 바로 되돌릴 수 있어요.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 16)

                LazyVGrid(columns: columns, spacing: 2) {
                    ForEach(Array(suggestion.assetIDs.enumerated()), id: \.element) { index, id in
                        AssetImage(id: id, pixels: 320)
                            .aspectRatio(1, contentMode: .fit)
                            .accessibilityLabel(Text(verbatim: SpokenPhoto.label("이 사람의 사진 \(index + 1)", date: dates[id])))
                    }
                }
                .task { dates = PhotoLibrary.creationDates(for: suggestion.assetIDs) }
            }
            .navigationTitle("같은 사람인가요?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("나중에") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 12) {
                    Button {
                        Task { await model.rejectSamePerson(suggestion) }
                        answered += 1
                        dismiss()
                    } label: {
                        Text("다른 사람이에요").font(.headline).frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("same-person-no")
                    Button {
                        let context = context
                        Task { await model.acceptSamePerson(suggestion, context: context) }
                        answered += 1
                        dismiss()
                    } label: {
                        Text("같은 사람이에요").font(.headline).frame(maxWidth: .infinity, minHeight: 36)
                    }
                    // 두 답을 같은 무게로 둔다. 닮은 아이를 잘못 합치지 않도록 강조 버튼으로 손을 이끌지 않는다.
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("same-person-yes")
                }
                .buttonBorderShape(.capsule)
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .background(Color(.systemBackground))
            }
        }
        .sensoryFeedback(.success, trigger: answered)
        .task { load() }
    }

    private func face(_ person: PersonSummary?, label: String) -> some View {
        VStack(spacing: 6) {
            FaceThumbnail(assetID: person?.faceAssetID, box: person?.faceBox, size: 84)
            Text(label).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(width: 110)
    }

    private func load() {
        guard case .samePerson(let sourceID, let targetID) = suggestion.source,
              let container = PeopleIndexer.shared.container else { return }
        let people = PeopleQuery.people(in: container, includeHidden: true, minimumPhotos: 0)
        source = people.first { $0.id == sourceID }
        target = people.first { $0.id == targetID }
    }
}
