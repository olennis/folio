import SwiftUI

/// 앱 밖으로 나가는 주소. 처리방침 주소는 호스팅한 뒤 넣는다(App Store Connect에 적는 주소와 같게).
/// 비어 있으면 해당 줄을 숨긴다. 처리방침 본문은 주소와 상관없이 앱 안에서 언제나 볼 수 있다.
enum AppLinks {
    static let privacyPolicy: URL? = nil
    static let support: URL? = URL(string: "mailto:olennis0217@gmail.com")
    /// Apple 표준 이용약관(EULA). 따로 약관을 두지 않는 앱이 쓴다.
    static let terms = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
}

/// 앱 설정: 인물 찾기(얼굴 데이터 끄기·지우기), Pholio Pro, 개인정보 처리방침, 문의, 오픈소스 고지, 버전.
/// 상태와 상관없이 홈에서 언제나 들어올 수 있다. 처음 켤 때 안내의 "언제든 끄고 지울 수 있어요"를 지키는 곳이다.
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(PeopleSettings.enabledKey) private var peopleEnabled = false
    @ObservedObject private var pro = ProStore.shared
    @State private var paywall: ProPaywall.Reason?
    @State private var notice: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        PeopleSettingsForm().navigationTitle("인물 찾기")
                    } label: {
                        LabeledContent {
                            Text(peopleEnabled ? "켬" : "끔")
                        } label: {
                            Label("인물 찾기", systemImage: "person.crop.circle")
                        }
                    }
                    .accessibilityIdentifier("settings-people")
                } footer: {
                    Text("얼굴 분석은 이 iPhone 안에서만 해요. 끄면 저장된 얼굴 데이터를 모두 지워요.")
                }

                Section {
                    Button {
                        paywall = .upgrade
                    } label: {
                        LabeledContent {
                            Text(pro.isPro ? "사용 중" : "보기")
                        } label: {
                            Label("Pholio Pro", systemImage: pro.isPro ? "checkmark.seal.fill" : "sparkles")
                        }
                    }
                    .foregroundStyle(.primary)
                    if !pro.isPro {
                        Button("구매 복원") { restore() }
                            .disabled(pro.isWorking)
                            .accessibilityIdentifier("settings-restore")
                    }
                } header: {
                    Text("Pholio Pro")
                } footer: {
                    #if DEBUG
                    if pro.isForcedForDevelopment {
                        // 개발 빌드에서만 보인다. 결제로 켠 Pro와 헷갈리지 않게 한다.
                        Text("개발용 강제 값(-forcePro)으로 \(pro.isPro ? "켜져" : "꺼져") 있어요. 실제 구매와 상관없고 출시 빌드에는 없어요.")
                            .accessibilityIdentifier("settings-pro-forced")
                    }
                    #endif
                }

                Section("정보") {
                    NavigationLink {
                        PrivacyPolicyView()
                    } label: {
                        Label("개인정보 처리방침", systemImage: "hand.raised")
                    }
                    .accessibilityIdentifier("settings-privacy")
                    Link(destination: AppLinks.terms) {
                        Label("이용약관(Apple 표준)", systemImage: "doc.text")
                    }
                    if let support = AppLinks.support {
                        Link(destination: support) {
                            Label("문의하기", systemImage: "envelope")
                        }
                        .accessibilityIdentifier("settings-support")
                    }
                    NavigationLink {
                        Form { OpenSourceNotice() }.navigationTitle("오픈소스 고지")
                    } label: {
                        Label("오픈소스 고지", systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                    LabeledContent("버전", value: Self.version)
                }
            }
            .navigationTitle("설정")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("완료") { dismiss() } } }
            .sheet(item: $paywall) { ProPaywall(reason: $0) }
            .alert("Pholio Pro", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
                Button("확인", role: .cancel) {}
            } message: {
                Text(notice ?? "")
            }
        }
    }

    /// "1.0 (3)"
    static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }

    private func restore() {
        Task { notice = await pro.restoreMessage() }
    }
}

/// 개인정보 처리방침 전문. 앱에 넣은 `PrivacyPolicy.md`를 그린다. 호스팅하는 문서도 같은 파일이다.
struct PrivacyPolicyView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(PolicyDocument.load().enumerated()), id: \.offset) { _, block in
                    block.view
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        .navigationTitle("개인정보 처리방침")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let url = AppLinks.privacyPolicy {
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: url)
                }
            }
        }
    }
}

/// 처리방침 마크다운을 줄 단위로 읽는다. 제목(#, ##), 글머리(-), 문단만 쓴다.
enum PolicyDocument {
    enum Block {
        case title(String), heading(String), bullet(String), paragraph(String)

        @ViewBuilder var view: some View {
            switch self {
            case .title(let text):
                Text(text).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            case .heading(let text):
                Text(text).font(.headline).padding(.top, 10).accessibilityAddTraits(.isHeader)
            case .bullet(let text):
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("•").accessibilityHidden(true)
                    Text(PolicyDocument.inline(text))
                }
                .font(.subheadline)
            case .paragraph(let text):
                Text(PolicyDocument.inline(text)).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    static let resource = "PrivacyPolicy"

    static func load(bundle: Bundle = .main) -> [Block] {
        guard let url = bundle.url(forResource: resource, withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8)
        else { return [.paragraph("처리방침을 불러오지 못했어요.")] }
        return parse(text)
    }

    static func parse(_ text: String) -> [Block] {
        text.components(separatedBy: .newlines).compactMap { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { return nil }
            if line.hasPrefix("## ") { return .heading(String(line.dropFirst(3))) }
            if line.hasPrefix("# ") { return .title(String(line.dropFirst(2))) }
            if line.hasPrefix("- ") { return .bullet(String(line.dropFirst(2))) }
            return .paragraph(line)
        }
    }

    /// 굵게(**) 같은 줄 안 표시.
    static func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text)) ?? AttributedString(text)
    }
}

/// 오픈소스 고지. 설정과 인물 설정이 같이 쓴다.
struct OpenSourceNotice: View {
    var body: some View {
        Section("오픈소스") {
            VStack(alignment: .leading, spacing: 4) {
                Text("dlib face recognition model (dlib_face_recognition_resnet_model_v1)").font(.subheadline.weight(.medium))
                Text("Davis E. King, dlib.net. 퍼블릭 도메인(CC0)으로 공개된 모델을 Core ML로 옮겨 기기 안에서 얼굴 특징값을 만드는 데 써요.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Link("http://dlib.net/files/", destination: URL(string: "http://dlib.net/files/")!)
                    .font(.footnote)
            }
            .accessibilityElement(children: .combine)
        }
    }
}
