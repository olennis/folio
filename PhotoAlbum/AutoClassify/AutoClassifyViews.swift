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

    var body: some View {
        let items = model.suggestions
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text("인물")
                        .font(.title3.bold())
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    if pro.isPro, peopleEnabled, !faces.isEmpty {
                        NavigationLink { PeopleView() } label: {
                            Label("인물", systemImage: "person.2")
                        }
                        .font(.subheadline)
                        .accessibilityIdentifier("people-all")
                    }
                }
                if pro.isPro, let progress = progressText {
                    Text(progress)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .accessibilityIdentifier("auto-progress")
                }
            }
            .padding(.horizontal, 20)

            if !pro.isPro {
                Button { paywall = .autoClassify } label: {
                    LockedRow(
                        title: items.isEmpty ? "인물 앨범 자동으로 묶기" : "인물 앨범 제안 \(items.count)개",
                        detail: "Folio Pro에서 같은 사람이 나온 사진을 인물 앨범으로 묶어 드려요"
                    )
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 20)
                .accessibilityIdentifier("locked-auto")
            } else {
                if !peopleEnabled {
                    Button { consent = true } label: {
                        LockedRow(title: "인물 찾기 켜기", detail: "같은 사람이 나온 사진을 인물 앨범으로 묶어 드려요. 얼굴 분석은 기기 안에서만 해요", symbol: "person.crop.circle.badge.plus", badge: "켜기")
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 20)
                    .accessibilityIdentifier("people-enable")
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
        .task(id: "\(indexer.revision)#\(peopleEnabled)") { reloadPeople() }
        // 얼굴을 다 살펴봤을 때와, 합치기·이름 바꾸기처럼 사람이 바뀌었을 때 인물 앨범 제안을 새로 구한다.
        // 살펴보는 동안에는 묶음마다 바뀌므로 끝날 때 한 번만.
        .onChange(of: indexer.progress == nil) { _, idle in
            if idle { refreshPeopleSuggestions() }
        }
        .onChange(of: indexer.revision) { _, _ in
            if indexer.progress == nil { refreshPeopleSuggestions() }
        }
    }

    /// 카드에 띄울 얼굴. 같은 사람인가요는 두 얼굴을 나란히.
    private func faces(for item: AutoSuggestion) -> [PersonSummary] {
        switch item.source {
        case .person(let id): [faces[id]].compactMap { $0 }
        case .samePerson(let source, let target): [faces[source], faces[target]].compactMap { $0 }
        default: []
        }
    }

    private func refreshPeopleSuggestions() {
        if peopleEnabled, pro.isPro { model.refresh(container: context.container) }
    }

    /// 얼굴 찾기 진행.
    private var progressText: String? {
        guard peopleEnabled, let p = indexer.progress else { return nil }
        return "얼굴 찾는 중 \(p.done.formatted())/\(p.total.formatted())"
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
                    Button { reviewing = item } label: { SuggestionCard(suggestion: item, faces: faces(for: item)) }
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
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.bottom, 12)

                LazyVGrid(columns: columns, spacing: 2) {
                    ForEach(suggestion.assetIDs, id: \.self) { id in
                        cell(id, isOn: selected.contains(id))
                    }
                }
            }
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
                .buttonStyle(.borderedProminent)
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

    private func cell(_ id: String, isOn: Bool) -> some View {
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
        .accessibilityLabel(Text("제안 사진"))
        .accessibilityAddTraits(traits)
    }

    private func apply() {
        let ids = suggestion.assetIDs.filter(selected.contains)
        let (suggestion, name, context) = (suggestion, name, context)
        Task { await model.apply(suggestion, title: name, assetIDs: ids, context: context) }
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
                    Text("같은 사람이면 한 사람으로 합치고, 사진 \(suggestion.assetIDs.count.formatted())장을 ‘\(suggestion.title)’에 넣어요.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 16)

                LazyVGrid(columns: columns, spacing: 2) {
                    ForEach(suggestion.assetIDs, id: \.self) { id in
                        AssetImage(id: id, pixels: 320)
                            .aspectRatio(1, contentMode: .fit)
                            .accessibilityLabel(Text("이 사람의 사진"))
                    }
                }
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
                    .buttonStyle(.borderedProminent)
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
