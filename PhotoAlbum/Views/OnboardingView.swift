import Photos
import SwiftUI

/// 처음 켤 때 한 번. 사진 권한을 묻기 전에 Folio가 무엇을 하는지 알리고, 인물 찾기를 켤지 받는다.
@MainActor
final class Onboarding: ObservableObject {
    static let shared = Onboarding()
    static let doneKey = "onboarded"

    /// 안내를 띄울지. 이미 봤거나 사진 권한을 이미 정한 사람(예전 버전에서 쓰던 사람)에게는 띄우지 않는다.
    static var isNeeded: Bool {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "showOnboarding") { return true }
        #endif
        return !UserDefaults.standard.bool(forKey: doneKey)
            && PHPhotoLibrary.authorizationStatus(for: .readWrite) == .notDetermined
    }

    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var done = false

    /// 앱 준비(사진 권한 묻기, 얼굴 분석 시작)가 안내가 끝날 때까지 기다린다.
    func waitUntilDone() async {
        guard !done else { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func finish() {
        UserDefaults.standard.set(true, forKey: Self.doneKey)
        done = true
        waiters.forEach { $0.resume() }
        waiters = []
    }
}

struct OnboardingView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var working = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Image(systemName: "person.2.crop.square.stack.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(Color.accentColor)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 32)
                    .accessibilityHidden(true)
                Text("소중한 사람의 앨범을\n만들어 드려요")
                    .font(.largeTitle.bold())
                    .accessibilityIdentifier("onboarding-title")
                point("face.smiling", "얼굴로 찾아요", "사진 속 얼굴을 보고 같은 사람이 나온 사진을 모아요.")
                point("character.cursor.ibeam", "이름을 붙이면 앨범이 돼요", "‘누구예요?’에 이름을 적으면 그 사람의 앨범이 생겨요.")
                point("arrow.triangle.2.circlepath", "새 사진도 이어서 채워요", "그 사람의 새 사진이 생기면 앨범에 넣을지 물어봐요.")
                point("iphone", "이 iPhone 안에서만 분석해요", "얼굴 분석은 기기 안에서만 하고, 사진과 얼굴 데이터는 밖으로 보내지 않아요. iCloud에만 있는 사진은 Wi‑Fi에서 분석할 크기로만 받아 봐요. 인물 설정에서 언제든 끄고 지울 수 있어요.")
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 24)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                Button { start(findPeople: true) } label: {
                    Text("시작하기").font(.headline).frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .accessibilityIdentifier("onboarding-start")
                Button("인물 찾기 없이 시작하기") { start(findPeople: false) }
                    .frame(maxWidth: .infinity, minHeight: 30)
                    .accessibilityIdentifier("onboarding-skip-people")
            }
            .disabled(working)
            .padding(.horizontal, 24)
            .padding(.bottom, 12)
            .background(Color(.systemBackground))
        }
        .interactiveDismissDisabled()
    }

    private func point(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(Color.accentColor)
                .frame(width: 34)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// 사진 권한을 묻고, 고른 대로 인물 찾기를 켠다. 이 화면이 인물 찾기 동의를 겸한다.
    private func start(findPeople: Bool) {
        working = true
        Task {
            await PhotoAccess.shared.requestIfNeeded()
            let status = PhotoAccess.shared.status
            if findPeople, status == .authorized || status == .limited {
                PeopleSettings.isEnabled = true
            }
            Onboarding.shared.finish()
            dismiss()
        }
    }
}
