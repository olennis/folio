# Folio(PhotoAlbum) 배포 전 개발 리뷰

- 날짜: 2026-12-10
- 대상: `main` `f383a43` (release v1.0.25 - 정리 탭 정렬)
- 관점: 시니어 iOS 개발자, App Store 첫 제출 전 점검
- 범위: 소스 구조, 크래시 가능성(강제 언래핑, 동시성), 메모리·성능, 사진 권한·개인정보(Privacy Manifest, Info.plist), StoreKit, 테스트 커버리지, 배포 설정(서명, 버전, 빌드 설정)
- 코드는 고치지 않았다. 리뷰하면서 빌드하고 테스트만 돌렸다.

## 요약

| 심각도 | 개수 | 뜻 |
|---|---|---|
| 치명 | 3 | 이대로는 제출할 수 없거나, 첫 업로드 뒤에는 되돌릴 수 없는 것 |
| 중요 | 9 | 출시 전에 고쳐야 할 버그·개인정보 문구 불일치·배포 관리 문제 |
| 개선 | 13 | 출시를 막지는 않지만 다음 버전 전에 다루면 좋은 것 |

전체적으로 코드 품질은 출시 수준에 가깝다. 뷰가 모델을 직접 고치지 않고 `AlbumStore`만 거친다. 무거운 조회는 백그라운드 `ModelContext`에서 돌고, 결과는 식별자로 돌려준다. 얼굴 데이터는 따로 둔 저장소라 기능을 끄면 파일째 지운다. StoreKit 2를 알맞게 쓰고, `SKTestSession`으로 구매·환불·복원을 테스트한다. 강제 언래핑은 DEBUG 전용 코드 밖에서는 사실상 없다.
코드에서 가장 위험한 곳은 **인물(얼굴) 인덱싱의 동시성과 재묶음 주기**다(I-1~I-4). 배포를 직접 막는 것은 **서명 팀·번들 ID·App Store Connect 준비**다(C-1~C-3).

## 이번에 확인한 것

| 항목 | 결과 |
|---|---|
| 단위 테스트(`PhotoAlbumTests`, iPhone 17 시뮬레이터, iOS 26.5, Xcode 26.6) | 78개 중 75개 통과, 2개 건너뜀(기기 전용 Vision 정확도), **1개 실패**: `PerformanceTests.testLargeAlbum`(`PerformanceTests.swift:53`, 앨범 부제 67ms > 기준 50ms). `PerformanceTests`만 다시 돌리니 통과(1.4ms)해, 결과가 흔들리는 테스트로 본다(E-12) |
| UI 테스트(`PhotoAlbumUITests`, 26개) | 이번 리뷰에서는 돌리지 않았다 |
| Release 빌드(시뮬레이터, 서명 끔) | 성공. 번들에 `dlib-sample-*` 디버그 이미지가 들어가지 않는 것 확인(`EXCLUDED_SOURCE_FILE_NAMES`). 앱 크기 약 35MB(Core ML 모델 21MB) |
| 빌드된 Info.plist | `CFBundleShortVersionString 1.0`, `CFBundleVersion 1`, `MinimumOSVersion 17.0`, `CFBundleDevelopmentRegion ko`, 권한 문구·`ITSAppUsesNonExemptEncryption = NO`·BG 작업 ID 들어 있음 |
| 앱 아이콘 | 1024px, 알파 채널 없음, 기본·다크·틴트 세 가지 |
| 컴파일러 경고(앱 코드) | 3건: `AutoClassifyViews.swift:320`(Album이 Sendable이 아님, Swift 6에서는 오류), `AutoClassifyViews.swift:83`(실행되지 않는 `default`), `OrganizeView.swift:325`(쓰지 않는 `inAlbum`) |

## 소스 구조

```
PhotoAlbum/
  PhotoAlbumApp.swift      앱 진입, 저장소 열기(실패하면 안내 화면), 시작 준비
  Models/                  SwiftData 모델(Album·Photo·AlbumPhoto), AlbumStore(모든 변경), 스키마 버전, 백그라운드 조회, 비밀 앨범
  Photos/                  PhotoKit 권한·이미지 불러오기·캐시, 위치→지명
  People/                  얼굴 찾기(Vision)·정렬·임베딩(Core ML)·묶기, 얼굴 저장소(별도 people.store), 인덱서(BGProcessingTask)
  AutoClassify/            인물 앨범 제안
  Store/                   StoreKit 2 Pro 구매·결제 화면
  Views/                   SwiftUI 화면
PhotoAlbumTests/ (78)      저장소·인물·StoreKit·비밀 앨범·성능
PhotoAlbumUITests/ (26)    주요 흐름
```

- 폴더는 기능 단위로 잘 나뉘어 있다. `PBXFileSystemSynchronizedRootGroup`을 써서 프로젝트 파일 충돌이 적다.
- 화면 파일이 커지고 있다(`OrganizeView.swift` 692줄, `PeopleViews.swift` 549줄). 출시를 막지는 않는다. 다음 기능을 넣기 전에 격자·드래그 선택·시트를 나누는 것이 좋다.
- 싱글턴(`ProStore.shared`, `PeopleIndexer.shared`, `SecretLock.shared`, `ViewingSession.shared`)을 뷰가 바로 참조한다. 테스트에서는 생성자 주입으로 대신하고 있어 지금 규모에서는 괜찮다.

---

## 치명

### C-1. 서명할 개발 팀이 없어 아카이브·업로드를 할 수 없다
- 근거: `PhotoAlbum.xcodeproj/project.pbxproj:301-328`(앱 Debug), `:331-358`(앱 Release). 세 타깃 모두 `DEVELOPMENT_TEAM`이 없다. `docs/RELEASE.md:10`(Apple Developer Program 미가입)
- 문제: `CODE_SIGN_STYLE = Automatic`이지만 팀이 없으면 App Store 배포용 서명과 프로비저닝을 만들 수 없다. `Config/Debug.entitlements`(`get-task-allow`)는 Debug에만 붙어 있어 이 부분은 맞다.
- 권장 조치: Developer Program에 가입하고 세 타깃에 같은 `DEVELOPMENT_TEAM`을 넣는다. Archive(Release)로 한 번 업로드해 서명·권한 검증을 통과하는지 확인한다.

### C-2. 번들 ID가 아직 임시 값이고, 백그라운드 작업 ID가 같은 접두어에 묶여 있다
- 근거: `project.pbxproj:323`, `:353`(`dev.dh.sajincheop`), 테스트 타깃 `:368`, `:383`, `:397`, `:411`. BG 작업 ID는 `PeopleIndexer.swift:135`와 `Config/PhotoAlbum-Info.plist:7`(`dev.dh.sajincheop.people-index`). `docs/RELEASE.md:17`
- 문제: 번들 ID는 처음 업로드한 뒤에는 바꿀 수 없다. 나중에 바꾸면 BG 작업 ID를 코드와 Info.plist 두 곳에서 함께 바꿔야 한다. 하나라도 빠지면 `BGTaskScheduler.register`가 등록되지 않은 ID로 실행 중에 예외를 낸다.
- 권장 조치: 최종 번들 ID(예: `dev.dh.folio`)를 정하고, 앱·테스트 타깃과 BG 작업 ID를 한 번에 바꾼다. BG 작업 ID는 상수 하나에서 가져오거나, Info.plist와 코드의 값이 같은지 확인하는 테스트를 하나 둔다.

### C-3. App Store Connect 쪽 필수 준비가 끝나지 않았다
- 근거: `docs/RELEASE.md:26-31`(유료 앱 계약, 인앱 결제 상품 `folio.pro` 미생성), `:99`(개인정보 처리방침 URL·지원 URL 없음)
- 문제: 처리방침 URL이 없으면 제출이 안 된다. 상품이 없으면 `Product.products(for:)`가 빈 배열을 돌려주고, 결제 화면은 "가격을 불러오지 못했어요"만 보여 준다(`ProPaywall.swift:115-124`). 심사에서 "결제 기능이 동작하지 않음"으로 거절될 수 있다.
- 권장 조치: 계약·세금·계좌 정보를 입력하고, 비소모성 `folio.pro`를 만들어 첫 버전 심사에 함께 붙인다. 처리방침에는 기기 안 얼굴 분석, 좌표를 Apple 지도로 보내는 일, 기기 백업에 대한 설명을 넣는다(I-5 참고).

---

## 중요

### I-1. 인덱싱 작업 핸들을 덮어써서 얼굴 분석이 두 개 동시에 돌 수 있다
- 근거: `People/PeopleIndexer.swift:216-239`(작업이 끝날 때 무조건 `self.task = nil`, `needsRerun`이면 `start()`), `:259-269`(`stop()`과 `restart()`)
- 실패 상황: 분석 중에 인물 설정에서 "Wi‑Fi에서 iCloud 사진도 분석"을 켠다(`PeopleSettingsView.swift:89` → `restart()`). 이전 작업 A가 취소되고 새 작업 B가 시작된다. A는 지금 보던 사진과 마지막 재묶음(`:409-410`)을 마친 뒤 `self.task = nil`을 실행해 **B의 핸들을 지운다**. 그다음 사진 보관함이 바뀌거나(`:449-453`) `needsRerun`이 켜져 있으면 `start()`가 세 번째 작업 C를 띄워, B와 C가 같은 `FaceStore`에 같은 사진의 얼굴을 따로 넣는다. `Face.id`는 UUID라 중복 얼굴이 쌓이고, 진행 표시(`progress = nil`)도 맞지 않게 된다. `deleteAll()`(`:277-287`) 뒤에 이전 작업이 늦게 끝나는 경우에도 같은 방식으로 핸들이 꼬인다.
- 권장 조치: 작업마다 토큰(UUID나 세대 번호)을 두고, 끝날 때 `self.task`가 자기 자신일 때만 비운다. `run` 안에서도 시작할 때 `indexedAssetIDs`를 읽은 뒤 같은 사진을 넣기 전에 다시 확인하거나, `IndexedAsset`이 이미 있으면 건너뛰게 한다.

### I-2. 미배정 얼굴이 150개를 넘으면 사진 20장마다 전체 재묶음을 한다
- 근거: `People/PeopleIndexer.swift:380`, `:400-404`(재묶음 뒤 `sinceRecluster = await store.unassignedCount()`), `People/FaceStore.swift:211-214`, `:218-268`, `:248-250`(얼굴 2개 미만 묶음은 `person = nil`), `People/FaceClusterer.swift:22`, `:117-127`
- 문제: 재묶음이 끝나도 한 번만 나온 얼굴(지나가는 사람, 단체 사진)은 계속 미배정으로 남는다. 실제 보관함에서는 이런 얼굴이 150개를 쉽게 넘는다. 그러면 다음 배치(20장)가 끝나자마자 또 `sinceRecluster >= 150`이 되어, **배치마다** 전체 재묶음을 한다. 재묶음 한 번이 하는 일은 모든 `Face` 불러오기, 최대 2,500×2,500 거리 표 만들기, 나머지 얼굴 × 2,500개의 평균 거리 계산이다. 얼굴이 수만 개인 보관함에서는 한 번에 몇 초가 걸리고, 그만큼 첫 인덱싱 시간과 배터리·발열이 크게 늘어난다. RELEASE.md의 측정(1,000장, 97초)은 이 상황에 닿기 전 규모다.
- 권장 조치: 재묶음 뒤에는 `sinceRecluster = 0`으로 두고, 그 뒤 **새로 생긴** 미배정 얼굴만 센다. `unassignedCount()`가 모든 얼굴을 불러와 세는 방식(`:211-214`)도 `fetchCount`로 바꾼다. iOS 17 Predicate 문제가 걱정되면 `Face`에 `isAssigned` 같은 저장 속성을 두어 센다. 얼굴 1만~3만 개 규모의 합성 데이터로 재묶음 횟수와 시간을 재는 테스트를 더한다.

### I-3. 백그라운드 작업이 만료돼도 바로 끝내지 않고, 다음 작업도 다시 예약하지 않는다
- 근거: `People/PeopleIndexer.swift:408-410`(취소된 뒤에도 `save()`와 전체 `recluster`를 한다), `:432-444`(`expirationHandler` → `stop()`, `wait()`가 끝난 뒤에야 `setTaskCompleted`), `:424-430`. 예약은 `Views/RootView.swift:36-41`에서 앱이 백그라운드로 갈 때만 한다.
- 문제: (1) iOS는 만료를 알린 뒤 곧바로 `setTaskCompleted`를 받기를 기대한다. 지금은 만료 뒤에도 O(n²) 재묶음을 하고 나서야 알린다. 그사이 시스템이 앱을 강제로 끝낼 수 있고, 이후 BG 실행 기회도 줄어든다. (2) BG 작업이 앱을 백그라운드에서 띄운 경우에는 장면의 `scenePhase` 변화가 없을 수 있어 다음 예약이 생기지 않는다. 사용자가 앱을 열지 않으면 밤사이 이어서 하기가 한 번으로 끝난다.
- 권장 조치: `run`에서 `Task.isCancelled`이면 마지막 재묶음을 건너뛰고 저장만 한다. `handle(_:)`에서는 끝날 때 남은 사진이 있으면 새 `BGProcessingTaskRequest`를 제출한다. Xcode의 `_simulateLaunchForTaskWithIdentifier`와 `_simulateExpirationForTaskWithIdentifier`로 실기기에서 확인한다(`docs/RELEASE.md`의 A-4 미완료 항목).

### I-4. 동기 PhotoKit 요청이 Swift 동시성 스레드 풀을 막는다
- 근거: `People/PeopleIndexer.swift:54-72`(`isSynchronous = true`, `highQualityFormat`, iCloud면 네트워크 허용), `:388-394`(`nonisolated static func run`, 협력 스레드에서 실행), `People/PeopleQueries.swift:131-147`(`FaceThumbnail`, `Task.detached` 안에서 동기 요청과 네트워크 허용)
- 문제: Swift 동시성의 협력 스레드 풀은 CPU 코어 수만큼만 스레드를 둔다. iCloud 원본을 내려받는 동기 요청이 몇 초씩 스레드를 잡고 있으면, 같은 풀을 쓰는 다른 `Task.detached`(추천, 지난 오늘, 정리 탭 계산, 얼굴 썸네일)가 함께 늦어진다. 사람 목록에서 얼굴 썸네일이 여러 개 동시에 뜨면 더 심해진다.
- 권장 조치: PhotoKit 요청은 비동기 `requestImage`를 `withCheckedContinuation`으로 감싸거나, 전용 `DispatchQueue`/`OperationQueue`(동시 실행 수 제한)에서 돌린다. `FaceThumbnail`은 `PHCachingImageManager`의 비동기 요청과 취소를 쓴다.

### I-5. 얼굴 데이터가 기기 백업에 들어가지만 문구는 "이 iPhone에만 저장"이라고 한다
- 근거: `People/FaceStore.swift:101-104`(Application Support의 `people.store`, 백업 제외 설정 없음), `People/PeopleSettingsView.swift:19`("이 iPhone에만 저장되고, 서버나 다른 곳으로 보내지 않아요"), `Views/OnboardingView.swift:55`, 사진 권한 문구 `project.pbxproj:314`, `:344`
- 문제: Application Support는 iCloud 백업과 컴퓨터 백업에 들어간다. 얼굴 임베딩(생체 정보에 가까운 데이터)이 사용자의 iCloud 백업으로 기기 밖에 나간다. 문구와 실제가 다르고, 개인정보 처리방침·심사(5.1)에서 문제가 될 수 있다. 얼굴 데이터는 다시 계산할 수 있으므로 백업할 필요도 없다.
- 권장 조치: `people.store`와 `-wal`/`-shm`이 있는 폴더(예: `Application Support/People/`)에 `URLResourceValues.isExcludedFromBackup = true`를 건다. 파일을 하나씩 지정하면 SQLite 곁다리 파일이 새로 생길 때 빠질 수 있으므로 폴더 단위가 낫다. 이름·합치기 같은 사용자 보정도 함께 사라진다는 점을 처리방침에 적는다. 다른 방법으로 백업을 허용한다면 문구를 "기기와 기기 백업에만"으로 고친다. 파일 보호 등급은 BG 작업이 잠긴 상태에서도 열어야 하므로 기본값(`completeUntilFirstUserAuthentication`)을 유지한다.

### I-6. 비밀 앨범: Face ID를 취소하면 다시 묻는 일이 반복될 수 있다(실기기 확인 필요)
- 근거: `Models/SecretLock.swift:111-113`(`.task(id: scenePhase)`에서 `.active`일 때마다 `open()`), `:116-120`
- 문제: Face ID·암호 창이 뜨면 앱은 `inactive`로, 창이 닫히면 `active`로 바뀐다. 사용자가 취소하면 `active`로 돌아오는 순간 `task(id:)`가 다시 돌아 또 Face ID를 묻는다. 그러면 사용자가 뒤로 가기를 누를 틈 없이 인증 창이 계속 뜰 수 있다. UI 테스트는 `-secretAutoUnlock`으로 인증을 건너뛰어 이 경로를 확인하지 못한다.
- 권장 조치: "백그라운드 → 활성"으로 돌아올 때만 자동으로 묻는다. 예를 들어 이전 단계가 `.background`였는지 기억해 두거나, 취소·실패 뒤에는 자동으로 묻지 않고 버튼으로만 열게 한다. 실기기에서 Face ID 취소와 암호 취소를 모두 확인한다. 반복이 재현되면 치명으로 올린다.

### I-7. 무료 앨범 한도(5개)를 인물 앨범 경로로 넘을 수 있다
- 근거: 한도 확인은 `Views/LibraryView.swift:287`, `Views/AlbumPickerSheet.swift:82`에만 있다. 확인 없이 앨범을 만드는 곳은 `AutoClassify/AutoClassifyModel.swift:93-98`, `People/PeopleViews.swift:371-374`. 규칙은 `Store/ProStore.swift:85-87`과 `README.md`("앨범 5개까지")
- 문제: 앨범이 이미 5개인 무료 사용자도 인물 앨범 제안과 "앨범으로 만들기"로 6번째 앨범을 만들 수 있다. "무료 인물 앨범 1명"을 앨범 한도와 따로 주려는 의도라면 괜찮다. 다만 결제 화면 문구(`ProPaywall.swift:13`)와 README가 이를 설명하지 않는다.
- 권장 조치: 의도를 정한다. 따로 주는 것이라면 README·결제 화면·`ProStore` 주석에 "인물 앨범은 앨범 한도에 세지 않음"을 적는다. 아니라면 두 경로에 `canCreateAlbum`을 넣는다. 어느 쪽이든 단위 테스트로 고정한다.

### I-8. 빌드 번호가 1로 고정돼 있고, 내부 릴리스 번호와 앱 버전이 따로 논다
- 근거: `project.pbxproj:307`, `:322`, `:336`, `:352`(`CURRENT_PROJECT_VERSION = 1`, `MARKETING_VERSION = 1.0`). 커밋은 `release v1.0.25`까지 있고, git 태그는 `v1.0.9`에서 멈췄다.
- 문제: 첫 업로드 뒤 TestFlight에 다시 올리면 같은 빌드 번호라서 거절된다. 커밋의 "v1.0.25"는 앱 버전(1.0)과 연결되지 않아, 충돌 보고서나 TestFlight 빌드를 소스 커밋과 맞추기 어렵다.
- 권장 조치: 업로드마다 `CURRENT_PROJECT_VERSION`을 올린다(`agvtool next-version -all`, 또는 커밋 수·날짜로 자동 계산). 출시하는 커밋에는 `MARKETING_VERSION`과 같은 태그(예: `1.0(3)`)를 단다. 내부 "v1.0.x" 표기는 빌드 번호로 옮기는 것을 권한다.

### I-9. 최소 iOS 17이지만 iOS 17·18에서는 실행해 보지 않았다
- 근거: `project.pbxproj:276`, `:292`(`IPHONEOS_DEPLOYMENT_TARGET = 17.0`). OS별로 다른 코드 경로: `Views/RootView.swift:48-71`(26.1 / 18 / 17 탭과 미니 바), `Photos/PhotoMetadata.swift:78-87`(26 미만은 `CLGeocoder`), `docs/RELEASE.md:75`
- 문제: 컴파일러는 API가 있는지만 확인한다. 동작이 같은지는 확인하지 않는다. iOS 17 경로의 미니 바 위치, 탭 전환, SwiftData 동작(`FaceStore.swift:212`의 주석처럼 iOS 17 Predicate 문제)은 한 번도 실행하지 않았다. iOS 17 SwiftData에는 알려진 버그가 많다.
- 권장 조치: iOS 17.x와 18.x 시뮬레이터에서 단위·UI 테스트를 한 번씩 돌린다. 시간이 없으면 최소 버전을 iOS 18로 올리는 것이 가장 안전하다(RELEASE.md의 권고와 같음).

---

## 개선

### E-1. StoreKit 세부 처리
- 근거와 권장 조치:
  - `Store/ProStore.swift:147-148`, `:172-178`: 검증에 실패한(`unverified`) 거래를 `finish()`하지 않는다. 실행할 때마다 `Transaction.updates`로 다시 들어온다. 권리는 주지 않되 기록을 남기고 `finish()`한다.
  - `PhotoAlbumApp.swift:47-50`: `Transaction.updates` 수신이 첫 화면의 `.task` 안에서 `refreshMissingStats()` 뒤에 시작된다. 지금도 동작하지만, Apple 권고대로 `App.init`에서 바로 시작하면 실행 직후 들어오는 거래(구매 요청 승인, 환불)를 놓칠 일이 없다.
  - `Store/ProStore.swift:167`, `Store/ProPaywall.swift:165-172`: `AppStore.sync()` 오류(로그인 취소, 네트워크)를 버리고 "찾지 못했어요"라고 안내한다. 오류일 때는 다른 문구를 보여 준다.
  - `Store/ProStore.swift:66`, `:183`: Pro 여부를 `UserDefaults`에 캐시한다. 탈옥 기기에서는 쉽게 바꿀 수 있다. 2,000원 비소모성 상품이라 위험은 낮다. 실행할 때마다 `currentEntitlements`로 다시 확인하므로 이대로 둬도 된다.

### E-2. 결제 화면 문구와 링크
- 근거: `Store/ProPaywall.swift:21`, `:85`("Face ID로만 열어요"), `Models/SecretLock.swift:38-40`(기기 암호로도 열리고, 암호가 없는 기기에서는 그냥 열림)
- 권장 조치: "Face ID 또는 기기 암호로 열어요"처럼 실제 동작에 맞게 고친다(심사 2.3 정확성). 결제 화면 아래에 개인정보 처리방침과 이용약관(Apple 표준 EULA) 링크를 둔다. 비소모성 상품에서는 필수가 아니지만 심사 문의를 줄인다.

### E-3. 저장소 스키마 버전 관리
- 근거: `People/FaceStore.swift:106-111`(얼굴 저장소에 `VersionedSchema`가 없음), `People/PeopleIndexer.swift:182-189`(열지 못하면 `lastError`만 남기고 기능이 조용히 멈춤), `Models/Schema.swift:14-16`(`FolioSchemaV1`이 현재 모델 타입을 바로 가리킴)
- 권장 조치: 다음 버전에서 `Face`/`Person`을 바꾸면 사람 이름·합치기·앨범 연결이 사라지거나 기능이 멈춘다. 출시 전에 `PeopleSchemaV1`을 만들어 두고, 열지 못할 때 어떻게 할지 정한다(다시 만들기 + 사용자 안내 등). `FolioSchemaV1`은 주석에 적힌 대로 V2를 만들 때 V1 모델을 반드시 따로 떼어 고정한다.

### E-4. 저장 실패를 Release에서 조용히 버린다
- 근거: `Models/AlbumStore.swift:246-248`(`assertionFailure`만 함), `People/FaceStore.swift:167-169`(`try?`)
- 권장 조치: `os.Logger`로 남기고, 앨범 저장 실패는 사용자에게 한 번 알린다. 저장 공간 부족 같은 상황에서 사용자는 앨범 편집이 사라진 이유를 알 수 없다.

### E-5. 루트 화면이 그릴 때마다 큰 앨범의 연결 전체를 조회한다
- 근거: `Views/RootView.swift:19-27`, `:47`(`target`이 `album.orderedLinks`를 매번 조회), `Models/Models.swift:104-112`
- 권장 조치: `RootView`는 `@Query albums`와 `PhotoAccess`가 바뀔 때마다 다시 그린다. 그때마다 미니 바 앨범의 링크를 전부(3,000장이면 약 40ms) 메인 스레드에서 가져온다. `assetIdentifier`와 `albumID`로 링크 하나만 찾는 `FetchDescriptor`(`fetchLimit = 1`)로 바꾼다.

### E-6. 정리 탭이 모든 `AlbumPhoto`를 `@Query`로 들고 있다
- 근거: `Views/OrganizeView.swift:11`
- 권장 조치: 개수가 바뀌는지만 보려고 모든 연결 객체를 메인 컨텍스트에 올린다. 사진 넣기·빼기가 있을 때마다 화면 전체를 다시 계산한다. `fetchCount`나 앨범 `revision`의 합으로 바꾼다.

### E-7. 이미지 캐시에 메모리 상한이 없다
- 근거: `Photos/PhotoLibrary.swift:27-31`(`countLimit = 600`만 있음), `:25`, `:42-48`(`PHAsset` 캐시는 보관함이 바뀌어도 비우지 않음)
- 권장 조치: 320px 썸네일 600장은 최악의 경우 300MB가 넘는다. 얼굴 분석(최대 240MB)과 겹치면 오래된 기기에서 메모리 부족으로 종료될 수 있다. `totalCostLimit`(예: 80~120MB)과 이미지 바이트 수 기반 `cost`를 준다. `PHAsset` 캐시는 `photoLibraryDidChange`에서 비운다.

### E-8. 인덱스 접근의 경계 조건
- 근거: `Views/GridSelection.swift:41-51`, `Views/OrganizeView.swift:252`(드래그를 시작할 때의 `anchor`를 `@State`에 두는데, 드래그 중에 `items`가 바뀌면 `items[anchor]`나 범위 접근이 범위를 벗어날 수 있음. 예: 백그라운드 `load()`나 사람 거르기가 끝나 `updateItems()` 실행), `People/PeopleViews.swift:524`(`sources[0]`, 지금은 호출하는 쪽이 늘 하나 이상을 넘김)
- 권장 조치: `selection(to:in:)`에서 `anchor`와 `current`를 `items.indices`로 자른다. `items`가 바뀌면 `drag = nil`로 끊는다. `sources.first`를 쓴다.

### E-9. Swift 6 동시성 검사가 꺼져 있다
- 근거: `project.pbxproj:281`, `:295`(`SWIFT_VERSION = 5.0`, `SWIFT_STRICT_CONCURRENCY` 없음), 경고 `AutoClassifyViews.swift:320`, `@unchecked Sendable` `People/FaceEmbedder.swift:11`, MainActor 클래스의 `deinit` 접근 `Store/ProStore.swift:69`
- 권장 조치: 출시 뒤 첫 작업으로 `SWIFT_STRICT_CONCURRENCY = complete`를 켜서 경고를 정리한다. I-1, I-4 같은 문제를 컴파일러가 일부 잡아 준다. `AutoClassifyViews.swift:83`과 `OrganizeView.swift:325` 경고도 함께 지운다.

### E-10. `UserDefaults`에 사진 ID가 계속 쌓인다
- 근거: `AutoClassify/AutoClassifyModel.swift:27-42`(사람별로 넘긴 사진 ID), `:81-83`
- 권장 조치: `UserDefaults`는 앱을 켤 때 통째로 메모리에 올라온다. 사진이 수만 장이면 수 MB의 plist가 된다. 얼굴 저장소(SwiftData)로 옮기거나, 사라진 사람·사진의 ID를 주기적으로 지운다.

### E-11. 사진 보관함 변경 감시를 여러 번 등록한다
- 근거: `People/PeopleIndexer.swift:191`(`prepare()`마다 `register(self)`), `:433`(BG 작업에서 `prepare()`를 다시 부름), `People/PeopleSettingsView.swift:30`
- 권장 조치: 같은 객체를 여러 번 등록하면 변경 알림이 겹쳐 올 수 있다. 등록했는지 기억해 한 번만 한다.

### E-12. 시간 기준 성능 테스트가 흔들린다
- 근거: `PhotoAlbumTests/PerformanceTests.swift:53`(이번 실행에서 앨범 부제 67ms > 50ms로 실패, 다시 돌리니 1.4ms로 통과). 다른 기준(`:43`, `:47`, `:50`)도 5ms처럼 빠듯하다.
- 권장 조치: 첫 실행 비용(디스크 캐시, 시뮬레이터 부팅)이 섞인다. 기준을 넉넉히 하거나, `measure(metrics:)`와 기준선을 쓰거나, 성능 테스트를 기본 테스트 계획에서 따로 떼어 실패가 출시를 막지 않게 한다.

### E-13. 테스트 커버리지 공백
- 지금 잘 덮는 곳: `AlbumStore`(추가·빼기·되돌리기·표지·고아 사진), 인물 묶기·합치기·제외·연결과 무료 한도, StoreKit 구매·환불·복원·대기(`ProStoreTests`, `SKTestSession`), 비밀 앨범 상태, 드래그 선택 계산, 주요 UI 흐름 26개
- 비어 있는 곳(위험도 순):
  1. `PeopleIndexer`의 작업 수명: 다시 시작, 취소 뒤 핸들, 동시 실행(I-1)
  2. 큰 규모 재묶음 횟수와 시간(I-2)
  3. BG 작업 만료와 재예약(I-3)
  4. 실제 `LAContext` 경로의 비밀 앨범 열기·취소(I-6). UI 테스트는 자동 통과 옵션만 쓴다.
  5. `PhotoMetadata`(좌표 채우기, 지명 실패 시 멈춤, 앨범 부제 갱신)
  6. 이전 버전 저장소를 여는 마이그레이션 테스트. V2가 생길 때 필수(`Schema.swift` 주석 4번)
  7. iOS 17·18 실행(I-9)
  8. Vision 정확도 테스트 2개는 기기 전용이라 CI에서는 늘 건너뛴다. 출시 전에 실기기에서 한 번 돌린 기록을 남긴다.
- 권장 조치: 1~3은 지금 있는 `FakeSource`와 가짜 파이프라인(`PeopleTests.swift:299-341`)으로 바로 만들 수 있다. I-1, I-2를 고칠 때 함께 넣는다.

---

## 점검했고 문제없는 것

- **Privacy Manifest**(`PhotoAlbum/PrivacyInfo.xcprivacy`): 추적 없음, 수집 데이터 없음, `UserDefaults` 이유 `CA92.1`이 맞다. 다른 Required Reason API(파일 타임스탬프, 시스템 부팅 시간, 디스크 공간, 키보드)는 쓰지 않는다. 서드파티 SDK도 없다. 주석은 "미니 바"만 말하지만, 다른 키도 모두 앱 안에서만 쓰므로 CA92.1 범위 안이다.
- **Info.plist 권한 문구**: 사진(용도, 기기 안 분석, 좌표를 Apple 지도로 보냄)과 Face ID 문구가 있다. 사진을 쓰지 않으므로(`performChanges` 없음) `NSPhotoLibraryAddUsageDescription`은 필요 없다. 위치 권한은 요청하지 않는다(사진에 든 좌표만 읽음). 다만 백업 문구는 I-5를 따른다.
- **권한 흐름**: 안내 화면을 본 뒤에 권한을 묻고, 권한을 받기 전에는 PhotoKit을 건드리지 않는다(`PhotoLibrary.canRead`). "일부만 허용" 안내와 다시 고르기도 있다.
- **강제 언래핑·`try!`**: DEBUG 전용 파일(`PeopleBenchmark.swift`, `FaceAlignmentDebugView.swift`, 둘 다 `#if DEBUG`) 밖에는 `Models.swift:147`(바로 앞에서 nil 확인), `PeopleSettingsView.swift:111`(상수 URL)뿐이라 안전하다. `urls(for:in:)[0]`(`PhotoAlbumApp.swift:62`, `FaceStore.swift:102`)는 iOS에서 늘 값이 있다.
- **저장소를 열지 못할 때**: 앱을 끝내지 않고 안내 화면을 보여 주며, 데이터를 지우지 않는다(`PhotoAlbumApp.swift:8-21`, `:69-83`).
- **Core ML 백그라운드**: GPU를 빼고(`.cpuAndNeuralEngine`) 출력값을 검증한다(`FaceEmbedder.swift:18-49`). 백그라운드에서 값이 망가지는 문제를 막는다.
- **디버그 코드 분리**: 실행 인자용 분기는 모두 `#if DEBUG` 안에 있고, Release 번들에 디버그 샘플이 없다.
- **수출 규정**: `ITSAppUsesNonExemptEncryption = NO`가 맞다(자체 암호화를 쓰지 않음).

## 출시 전 권장 순서

1. C-1~C-3: 팀·번들 ID·App Store Connect 준비(코드 밖)
2. I-1, I-2, I-3: 인덱서 수정과 테스트 추가(같은 파일, 함께 고치는 것이 효율적)
3. I-5, I-6, I-7: 문구·정책 맞추기와 실기기 Face ID 확인
4. I-8, I-9: 빌드 번호 자동화, iOS 17/18 확인 또는 최소 버전 18로 올리기
5. TestFlight 내부 테스트(큰 보관함 기기에서 첫 인덱싱 시간·발열·메모리 측정)

## 결론

**지금 상태로는 배포 불가.** 서명 팀·번들 ID·App Store Connect 준비(C-1~C-3)가 제출을 막고, 인물 인덱싱의 동시 실행·재묶음 주기 버그(I-1~I-3)와 얼굴 데이터 백업 문구 불일치(I-5)는 출시 전에 고쳐야 한다. 이것들을 고친 뒤 TestFlight 검증을 거치면 1.0으로 출시할 수 있다.
