# Pholio 출시 체크리스트

App Store에 1.0을 올리기까지 남은 일. 끝낸 항목은 아래 "끝낸 일"로 옮긴다.
처음 정리한 날: 2026-11-18
2026-12-11 결정 반영: 앱 이름을 Pholio로 변경(App Store 이름 Pholio, 번들 ID dev.dh.pholio), 출시 지역 대한민국만, pholio.pro 3,900원·가족 공유 끄기, 문의 이메일 olennis0217@gmail.com, 부제·설명·키워드·카테고리(사진 및 비디오)·연령 등급 4+·브랜드 색 주황 계열.

## 남은 일

### A. 계정과 이름 — 직접 정해야 함

- [ ] **Apple Developer Program 가입** (연 129,000원 / 99달러)
  - 지금 맥에는 개발용 인증서(`Apple Development`)만 있고, 프로젝트에 `DEVELOPMENT_TEAM`이 없다.
  - 가입 후 Xcode → Signing & Capabilities에서 팀을 고르면 된다(서명 방식은 이미 Automatic).
- [ ] **App Store 이름 확인**
  - 결정(2026-12-11 이름 변경): App Store 이름은 "Pholio"로 한다.
  - Pholio는 App Store에서 같은 이름 앱을 찾지 못했고 가장 가까운 건 Phollio이며, 실제 사용 가능 여부는 App Store Connect 등록 때 확정된다.
  - App Store Connect에서 앱을 만들 때 최종 확인한다.
  - 홈 화면 이름(`CFBundleDisplayName = Pholio`)은 App Store 이름과 달라도 된다.
- [x] **번들 ID 확정**: `dev.dh.pholio`(2026-12-11 Pholio 이름 변경 결정). 테스트 타깃은 `dev.dh.pholio.tests`, `dev.dh.pholio.uitests`.
  - 처음 올린 뒤에는 바꿀 수 없다. App Store Connect에서 앱을 만들 때 이 ID로 등록한다.
  - 옛 ID(`dev.dh.sajincheop` 등 이름 변경 전 ID)로 깔린 시뮬레이터·기기의 앱은 다른 앱으로 남아, 새 앱에서는 그 앨범 데이터가 보이지 않는다(출시 전이라 괜찮다).
    옛 앱은 지워도 된다.

### A-2. Pholio Pro 인앱 결제 — 계정이 생긴 뒤

앱 쪽 구현은 끝났다(`PhotoAlbum/Store/`). App Store Connect에서 다음을 해야 실제로 팔 수 있다.

- [ ] **유료 앱 계약(Paid Apps Agreement)** 동의, **은행 계좌와 세금 정보** 입력. 이게 없으면 인앱 결제 상품이 앱에 나타나지 않는다.
- [ ] **인앱 결제 상품 만들기**
  - 유형: 비소모성(Non-Consumable)
  - 상품 ID: `pholio.pro` (`ProStore.productID`와 같아야 한다. 한 번 쓰면 다시 쓸 수 없다)
  - 가격: 3,900원(2026-12-11 결정. 티어는 App Store Connect에서 3,900원에 맞는 것으로). 이름 "Pholio Pro", 설명은 `Pholio.storekit`의 것.
  - 가족 공유: 끄기(2026-12-11 결정. 결제 화면이 "가족 공유로 함께 쓸 수 있어요"라고 안내하므로 문구도 고친다).
  - 심사용 스크린샷: 결제 화면(`mockup/screenshots/ui-14-paywall.png` 같은 화면을 실제 기기 크기로).
- [ ] **첫 버전과 함께 심사 제출**: 처음 만든 인앱 결제 상품은 앱 버전 심사에 함께 붙여 낸다.
- [ ] **샌드박스 테스터로 실기기 구매·복원 확인**(App Store Connect → 사용자 및 액세스 → 샌드박스).

무료와 Pro의 경계(바꾸려면 `ProStore.freePersonLimit`·`ProStore.freeAlbumLimit`과 각 화면, 2026-12-10 기준):
- 무료: 인물 찾기와 인물 앨범 **1명**(그 사람의 앨범은 새 사진까지 끝까지 채움), 직접 만드는 앨범 **5개**까지.
  인물 앨범은 앨범 수에 세지 않는다(`ProStore.countedAlbums`). 인물 앨범을 지우면 그 1명 자리가 다시 빈다.
  이미 한도보다 많이 가진 앨범은 그대로 쓴다. 나머지 기능(앨범·정리·검색·뷰어)은 전부 무료.
  정리 탭의 사진 삭제도 무료다(2026-12-12 결정. Pro 경계와 무관).
- Pro: 인물 앨범 사람 수 무제한, 앨범 무제한, 사람별 지난 오늘(홈의 "N년 전 오늘"), 앨범 선택 시트의 "추천",
  비밀 앨범(앨범 메뉴의 "앨범 잠그기". `PhotoAlbum/Models/SecretLock.swift`): 열 때 Face ID(안 되면 기기 암호)를 묻고,
  앱을 떠나면 다시 잠긴다. 잠긴 앨범은 표지를 가리고 홈·추천·미니 바에 나오지 않는다.
  Pro가 사라져도 이미 잠근 앨범은 잠긴 채로 두고, 열거나 풀 수는 있다. 기기 암호가 없으면 갇히지 않게 그냥 연다.
  무료 사용자에게는 추천이 실제로 있을 때만 잠긴 미리보기를 보여 준다.

Xcode에서 결제를 눌러 보려면: Product → Scheme → Edit Scheme → Run → Options → StoreKit Configuration에서 `Pholio.storekit`을 고른다.
공유 스킴에는 넣지 않았다. 넣으면 `xcodebuild test`로 단위·UI 테스트를 한꺼번에 돌릴 때 Xcode의 로컬 StoreKit 서버와
단위 테스트의 `SKTestSession`이 부딪혀 구매 테스트가 실패한다. 단위 테스트(`ProStoreTests`)는 스킴과 상관없이 이 파일로 구매·환불·복원을 확인한다.

### A-4. 인물(얼굴로 같은 사람 찾기) — 실기기에서 확인할 것

무료로 1명, Pro는 제한 없이 쓴다. 처음 켤 때 동의 화면을 띄우고, 설정 → 인물 찾기에서 끄면 얼굴 데이터를 모두 지운다.
얼굴 데이터는 `Application Support/People/`에 두고 iCloud·기기 백업에서 뺀다(`FaceStoreContainer.prepareFolder`).
모델은 dlib `dlib_face_recognition_resnet_model_v1`(퍼블릭 도메인)을 Core ML로 옮긴 것이다(`tools/model-conversion/README.md`).

- [x] **Vision 랜드마크 정확도**(iPhone 15 Pro): LFW 250장을 앱 경로(Vision → 정렬 → Core ML)로 돌리면 놓친 얼굴 0장,
  점 오차 중앙값 0.044(눈 거리 대비), dlib 점으로 정렬한 칩과의 임베딩 거리 중앙값 0.14. 묶기 결과는 dlib 점과 거의 같다
  (`PeopleVisionAccuracyTests`, 기기 전용).
- [x] **묶기 방식·임계값**: 평균 연결 0.45(`AverageLinkageClusterer`). 명세의 Chinese Whispers는 실제 보관함(아이 둘·어른 둘)에서
  얼굴 912개 중 909개를 한 사람으로 묶었다. dlib 모델에서 아이·가족 얼굴끼리 거리 중앙값이 0.45로 가까워 한 쌍만 가까워도 잇는
  방식은 번진다. 평균 연결은 0.46까지 두 아이를 나누고 0.47부터 합쳐, 여유를 두어 0.45로 했다. 대가로 LFW 재현율은 0.51
  (한 사람이 둘쯤으로 나뉨, 합치기로 고친다), 정밀도는 1.000.
- [x] **옆얼굴 빼기**: 고개를 30도(0.52rad) 넘게 돌린 얼굴은 분석하지 않는다(`VisionFaceDetector.maximumYaw`). 1,000장에서 912 → 736개.
- [x] **첫 인덱싱 시간·메모리**(iPhone 15 Pro, 최근 사진 1,000장): 97초(장당 0.097초), 최대 메모리 240MB(시작 134MB).
  사진 불러오기 33초, 정렬 29초, 얼굴 찾기 12초, 임베딩 8초. 기준 기기 iPhone 13에서는 재지 못했다.
  다시 재려면 DEBUG 빌드를 `-peopleBenchmark 1000`으로 켠다(`-peopleExport YES`면 얼굴 이미지·특징값도 Documents에 남긴다).
- [x] **백그라운드 GPU**: 백그라운드에서는 iOS가 GPU를 막아 Core ML이 망가진 값을 오류 없이 돌려줬다. Neural Engine·CPU만 쓰고,
  값이 이상하면 그 사진을 "본 사진"으로 남기지 않아 다음에 다시 본다.
- [ ] **백그라운드 작업**: 충전 중 `BGProcessingTask`(`<번들 ID>.people-index`)로 이어 가는지. 작업 ID는 번들 ID를 따라가므로
  (`Info.plist`의 `$(PRODUCT_BUNDLE_IDENTIFIER).people-index`) 번들 ID를 바꿔도 따로 고칠 곳이 없다.
  Xcode 디버거에서 `e -l objc -- (void)[[BGTaskScheduler sharedScheduler] _simulateLaunchForTaskWithIdentifier:@"<번들 ID>.people-index"]`로 바로 띄워 볼 수 있다
  (지금 번들 ID면 `dev.dh.pholio.people-index`). 시간이 다 되면 바로 멈추고 남은 사진이 있으면 다시 맡기는지도 본다.
- 개인정보: 얼굴 상자·임베딩(숫자 128개)·이름은 `Application Support/People/people.store`에만 두고 백업에서 뺀다. 서버로 보내지 않는다.
  사진 접근 권한 문구에 적었고, 개인정보 처리방침에도 적는다. 개인정보 라벨은 그대로 "데이터를 수집하지 않음".
- 오픈소스 고지: 설정 → 오픈소스 고지와 인물 설정 화면에 dlib 모델 출처(퍼블릭 도메인)를 적었다.

### B. 출시 전 보강

- [x] **최소 iOS 버전**: iOS 18.0으로 올렸다(2026-12-10). iOS 17 전용 분기는 지웠다.
- [ ] **iOS 18 실행 확인**: 확인은 iOS 26.5 시뮬레이터에서만 했다. iOS 18·26.0에서는 다른 코드로 도는 부분이 있다:
  미니 바(26.1 미만은 직접 띄움), 지명 찾기(26 미만은 `CLGeocoder`), Liquid Glass(26+).
  Xcode → Settings → Components에서 iOS 18 시뮬레이터를 받아 단위·UI 테스트를 한 번 돌린다.
- [x] **앱 밖에서 지운 사진 정리**(2026-12-12): 사진 앱 등에서 지운 사진이 앨범에 회색 빈 칸으로 남지 않게, 앱을 켤 때·앞으로 돌아올 때·
  사진 보관함이 바뀔 때(2초 모아서) 앨범에 든 사진 ID만 조회해 없어진 사진을 조용히 뺀다(`MissingPhotoCleanup`).
  전체 접근일 때만 하고, 일부만 허용·거부에서는 기록을 남긴다. iCloud 식별자로 다시 찾아지는 사진(ID만 바뀜)은 남기고,
  앨범 사진이 한꺼번에 모두(5장 이상) 또는 50장 이상이면서 절반 이상 사라졌다고 나오면 사고로 보고 정리하지 않는다.
  "최근 삭제된 항목"에서 되살린 사진은 앨범으로 돌아가지 않고 정리 탭 미정리 사진으로 보인다.
- [ ] **사진 아주 많이 넣기**: 한 번에 3,000장을 앨범에 넣으면 시뮬레이터에서 약 0.75초 동안 화면이 멈춘다.
  정리 탭에서 "전체 선택"으로 큰 묶음을 넣는 경우가 잦으면 백그라운드로 옮기고 진행 표시를 붙인다.
- [ ] **지명 기능 끄기 설정**(선택): 지금은 촬영 좌표를 Apple 지도 서비스로 보내 지명을 받는다(권한 문구와 개인정보 처리방침에 적음).
  민감하게 여기는 사용자를 위해 설정에서 끌 수 있게 하면 좋다.

### C. 실제 기기 확인 — 함께 해야 함

- [ ] **아이폰 실기기**: 카드 넘기기 스프링과 햅틱, 핀치 확대, 슬라이드쇼, 미니 바, 사진 "일부만 허용" 상태.
- [ ] **실기기 성능**: 사진 수천 장 보관함에서 정리 탭 열기, 큰 앨범 처음 열기, 추천이 뜨는 시간.
  아래 "성능 기준"의 시뮬레이터 수치와 비교한다.
- [ ] **화면에서 아직 못 본 흐름**: 정리 탭에서 사진을 앨범에 넣기, 앨범 선택 시트의 "추천" 구역, 홈의 "N년 전 이맘때".
  시뮬레이터 사진 6장이 모두 예시 앨범에 들어 있어 볼 수 없었다. 기기나 사진을 더 넣은 시뮬레이터에서 확인한다.
- [ ] **접근성과 화면 모드**: 다크 모드 전체 화면, 큰 글자(Dynamic Type 최대), VoiceOver로 앨범 만들고 사진 넣기.
- [ ] **TestFlight**: 내부 테스터로 며칠 써 보기.
  - 업로드할 때마다 빌드 번호(`CURRENT_PROJECT_VERSION`, 지금 1)를 올려야 한다. 버전(`MARKETING_VERSION`)은 1.0 그대로.
    Xcode → PhotoAlbum 타깃 → General → Build에서 올리거나, 터미널에서
    `sed -i '' 's/CURRENT_PROJECT_VERSION = 1;/CURRENT_PROJECT_VERSION = 2;/' PhotoAlbum.xcodeproj/project.pbxproj`(모든 타깃이 같이 오른다).

### D. App Store Connect 등록

- [ ] **스크린샷**: 6.9인치(iPhone 16/17 Pro Max, 1320×2868) 필수. 지금 캡처(`mockup/screenshots/`)는 6.3인치다.
  - Xcode에서 Pro Max 시뮬레이터를 받아 다시 찍는다.
  - 시뮬레이터 예시 사진은 Apple 사진이므로 홍보용으로는 직접 찍은 사진을 쓴다.
- [ ] **개인정보 처리방침 URL**과 **지원 URL**: 모든 앱에 필수.
  처리방침 본문은 `PhotoAlbum/Settings/PrivacyPolicy.md`에 있다(앱 안 설정 → 개인정보 처리방침이 같은 파일을 보여 준다).
  이 파일을 GitHub Pages 등에 올리고, 받은 주소를 App Store Connect와 `AppLinks.privacyPolicy`(`SettingsView.swift`)에 넣는다.
  지원 이메일은 olennis0217@gmail.com(2026-12-11 결정)으로 정했다. 지원 URL(또는 이 지원 이메일)을 `AppLinks.support`에 넣는다. 넣으면 설정에 "문의하기"가 나타난다.
- [ ] **앱 정보**(2026-12-11 결정):
  - 부제: 사람별로 정리하는 사진첩
  - 설명: "iOS 사진첩은 앨범을 내 마음대로 나누고 정리하기가 불편합니다. Pholio는 원하는 대로 앨범을 만들고, 사진을 자유롭게 나누고, 찾기 쉽게 정리할 수 있는 사진첩입니다. 사람별로 모아보는 인물 앨범도 되고, 소중한 사진은 비밀 앨범에 Face ID로 안전하게 보관할 수 있습니다. 무료로 시작할 수 있고, Pro(pholio.pro, 3,900원)로 더 넓게 정리할 수 있습니다."
  - 키워드: 사진첩, 앨범 정리, 인물 앨범, 비밀 앨범, 사진 정리
  - 카테고리: 사진 및 비디오 / 연령 등급: 4+ / 출시 지역: 대한민국만 / 브랜드 색: 주황 계열로 통일
  - 앱 아이콘(2026-12-11 결정): **지금 아이콘(무지개 카드 더미)을 그대로 둔다.** 주황 시안 A/B/C(`docs/design/icon-proposals/`)를 검토했지만 교체하지 않는다. 주황은 앱 안 강조색과 스크린샷 캡션에만 쓴다.
- [ ] **개인정보 라벨**: "데이터를 수집하지 않음"(`PrivacyInfo.xcprivacy`와 같게).
- [ ] **심사 메모**(초안):
  - 사진 권한이 필요하다. 얼굴 분석은 기기 안(Vision + Core ML)에서만 하고 아무것도 서버로 보내지 않는다.
  - 처음 켜면 안내 → 사진 권한 → 인물 찾기 동의. 같은 사람의 얼굴이 나온 사진이 10장 이상 있어야 그 사람의
    인물 앨범 제안이 뜬다(`AutoClassifier.Thresholds.personMinimum`). 분석은 앱을 켜 둔 동안과 충전 중 백그라운드에서 한다(장당 약 0.1초).
  - 인물 제안에서 "누구예요?"에 이름을 적으면 인물 앨범이 생긴다. 두 번째 사람부터, 그리고 앨범 6개째부터 Pholio Pro 결제 화면이 뜬다.
  - 정리 탭에서 사진을 골라 휴지통을 누르면 사진 보관함에서 지운다. iOS가 직접 확인 창을 띄우고, 지운 사진은
    "최근 삭제된 항목"으로 가 30일 안에 되돌릴 수 있다. 잠긴(비밀) 앨범에 든 사진은 정리 탭에서 지우지 않는다.
  - 심사용 기기에 얼굴 사진이 적을 수 있으니 흐름을 찍은 짧은 영상을 함께 낸다.

## 끝낸 일

2026-11-18 (`worktree-release-prep` 브랜치)

- **앱 아이콘**: 가로로 겹친 무지개 앨범 카드(흰 배경, 맨 앞 카드에 사진 기호), 기본·다크·틴트 세 가지. 원본은 `design/app-icon/`.
- **개인정보 매니페스트** `PhotoAlbum/PrivacyInfo.xcprivacy`: 추적 없음, 수집 데이터 없음, `UserDefaults` 사용 이유 `CA92.1`.
- **사진 권한 문구**: 지명을 위해 촬영 좌표를 Apple 지도 서비스에 보낸다는 사실을 적음.
- **버전 1.0**, `ITSAppUsesNonExemptEncryption = NO`(업로드할 때마다 수출 규정 질문을 받지 않음).
- **저장소 버전 관리**: `FolioSchemaV1` + `FolioMigrationPlan`(`PhotoAlbum/Models/Schema.swift`, 다음 버전에서 모델을 바꾸는 방법도 거기 적음).
  저장소를 열지 못하면 앱을 끝내지 않고 안내 화면을 보여 준다(데이터는 지우지 않음).
  이전 구조로 저장된 시뮬레이터 데이터 위에 덮어 설치해 앨범이 그대로 열리는 것을 확인했다.
- **지명 찾기**: iOS 26부터 MapKit `MKReverseGeocodingRequest`, 그 전에는 `CLGeocoder`.
- **성능**: 아래 표.

## 성능 기준

`PhotoAlbumTests/PerformanceTests.swift`가 재고, 기준을 넘으면 실패한다. 시뮬레이터(맥) 수치.

| 경로 | 고치기 전 | 지금 |
|---|---|---|
| 사진 3,000장 앨범에 넣기 | 13.1초 | 0.75초 |
| 보관함 카드의 사진 수·표지 | 66ms (그릴 때마다) | 0.01ms 미만 |
| 3,000장 앨범 처음 열기 | 334ms | 38ms |
| 캐러셀 넘길 때 다시 그리기 | 334ms (넘길 때마다) | 0.001ms (저장해 둔 목록) |
| 앨범 부제(기간·장소) | 481ms (그릴 때마다) | 0.01ms 미만 |
| 앨범 추천 (앨범 20개, 6,000장) | 1.2초 (메인 스레드) | 20ms (백그라운드) |
| 몇 년 전 오늘 (같은 데이터) | 139ms (홈 그릴 때마다) | 7ms (백그라운드) |

바꾼 방식:
- 앨범의 사진 수·첫 사진·기간·대표 지명을 앨범에 저장해 두고, 사진이 바뀔 때만 `AlbumStore`·`PhotoMetadata`가 갱신한다.
- 정렬된 사진 목록은 저장소에서 한 번에 조회하고(날짜순이면 읽은 뒤 촬영 날짜로 정렬), 화면은 앨범의 `revision`이 바뀔 때만 다시 구한다.
- 추천과 "몇 년 전 오늘"은 모든 사진을 훑지 않고 날짜·위치 조건으로 맞는 사진만 조회한다(`BackgroundQueries`). 계산량이 보관함 크기가 아니라 맞는 사진 수에 비례한다.
- 정리 탭의 미정리 사진 계산과 사진 넣기 때의 기존 사진 찾기는 한 번의 조회로 하고, 정리 탭은 백그라운드에서 구한다.
