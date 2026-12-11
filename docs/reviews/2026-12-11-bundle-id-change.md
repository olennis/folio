# 번들 ID 변경: `dev.dh.sajincheop` → `dev.dh.folio`

작업일: 2026-12-11
결정: 사용자가 번들 ID를 `dev.dh.folio`로 확정했다([수정 보고서](2026-12-10-fix-report.md)의 U-2).
범위: 번들 ID만 바꿨다. 기능 변경은 없다. 서명 팀(`DEVELOPMENT_TEAM`), App Store Connect, 인앱 결제 등록은 손대지 않았다. 원격 푸시는 하지 않았다.

## 1. 바꾼 파일

| 파일 | 바뀐 곳 | 전 | 후 |
|---|---|---|---|
| `PhotoAlbum.xcodeproj/project.pbxproj` | 앱 `PhotoAlbum` Debug·Release `PRODUCT_BUNDLE_IDENTIFIER`(323, 353행) | `dev.dh.sajincheop` | `dev.dh.folio` |
| 〃 | `PhotoAlbumTests` Debug·Release(368, 383행) | `dev.dh.sajincheop.tests` | `dev.dh.folio.tests` |
| 〃 | `PhotoAlbumUITests` Debug·Release(397, 411행) | `dev.dh.sajincheop.uitests` | `dev.dh.folio.uitests` |
| `PhotoAlbum/People/PeopleIndexer.swift` | `backgroundTaskID`의 대체값(번들 ID를 읽지 못할 때만 쓰임, 138행) | `"dev.dh.sajincheop"` | `"dev.dh.folio"` |
| `PhotoAlbum/People/PeopleBenchmark.swift` | DEBUG 벤치마크 로그의 `Logger` subsystem(38행). 번들 ID 모양의 이름이라 함께 맞췄다 | `"dev.dh.sajincheop"` | `"dev.dh.folio"` |
| `docs/RELEASE.md` | A절 "번들 ID 확정"을 끝낸 항목으로, A-4절 BG 작업 시뮬레이트 명령의 예시 ID | `dev.dh.sajincheop`(…`.people-index`) | `dev.dh.folio`(…`.people-index`) |
| `docs/reviews/2026-12-11-bundle-id-change.md` | 이 문서(새 파일) | — | — |

바꾸지 않은 것:
- `Config/PhotoAlbum-Info.plist`: `BGTaskSchedulerPermittedIdentifiers`가 `$(PRODUCT_BUNDLE_IDENTIFIER).people-index`라 그대로 두면 된다(아래 3절에서 빌드 결과로 확인).
- `Config/Debug.entitlements`: `get-task-allow`만 있고 번들 ID 관련 값이 없다.
- `Folio.storekit`: 상품 ID `folio.pro`는 번들 ID와 무관하다. 번들 ID 언급 없음.
- `PhotoAlbum/Models/Log.swift`: subsystem이 `"folio"`라 번들 ID와 무관하다.
- `docs/reviews/` 안의 지난 리뷰·논의·보고서 본문(역사 기록).

## 2. grep 확인

명령: `grep -rnI "sajincheop" --exclude-dir=.git .`(대소문자 무시 `-i`로도 같은 결과)

- **`docs/reviews/` 밖**: 1건. `docs/RELEASE.md:19`의 "옛 ID(`dev.dh.sajincheop`)로 깔린 시뮬레이터·기기의 앱은 다른 앱으로 남는다"는 설명이다. 옛 ID를 설명하는 문장이라 남겼다. 코드·프로젝트·Info.plist·entitlements·StoreKit·스킴·테스트에는 **0건**.
- **`docs/reviews/` 안(바꾸지 않음)**: `2026-12-10-developer-review.md`, `2026-12-10-planner-review.md`, `2026-12-10-priority-discussion.md`, `2026-12-10-fix-report.md`와 이 문서의 옛 ID 언급.

`PRODUCT_BUNDLE_IDENTIFIER` 전체(6곳):

```
323:  PRODUCT_BUNDLE_IDENTIFIER = dev.dh.folio;           (PhotoAlbum Debug)
353:  PRODUCT_BUNDLE_IDENTIFIER = dev.dh.folio;           (PhotoAlbum Release)
368:  PRODUCT_BUNDLE_IDENTIFIER = dev.dh.folio.tests;     (PhotoAlbumTests Debug)
383:  PRODUCT_BUNDLE_IDENTIFIER = dev.dh.folio.tests;     (PhotoAlbumTests Release)
397:  PRODUCT_BUNDLE_IDENTIFIER = dev.dh.folio.uitests;   (PhotoAlbumUITests Debug)
411:  PRODUCT_BUNDLE_IDENTIFIER = dev.dh.folio.uitests;   (PhotoAlbumUITests Release)
```

## 3. 빌드와 테스트

환경: Xcode 26.6, iOS 26.5 시뮬레이터(iPhone 17). 새 DerivedData(`/tmp/folio/dd-bid`)로 처음부터 빌드했다.

| 검증 | 결과 |
|---|---|
| `build-for-testing` | **성공**(`** TEST BUILD SUCCEEDED **`), 오류 0 |
| 만들어진 번들의 `CFBundleIdentifier` | `PhotoAlbum.app` = `dev.dh.folio`, `PhotoAlbumTests.xctest` = `dev.dh.folio.tests`, `PhotoAlbumUITests.xctest` = `dev.dh.folio.uitests` |
| 만들어진 앱 Info.plist의 `BGTaskSchedulerPermittedIdentifiers` | `dev.dh.folio.people-index`. 빌드 설정이 자동으로 펼쳐진다 |
| 단위 테스트 | 98개 실행, 실패 0, 건너뜀 2(Vision 정확도, 기기 전용). 코드의 BG 작업 ID와 Info.plist 값이 같은지 보는 `testBackgroundTaskIDIsPermittedInInfoPlist` 통과 |
| UI 테스트(새 ID로 설치·실행 확인용 1개) | `testTappingFrontCardOpensAlbumAndBackStaysInLibrary` 통과 |
| iOS 18 | 설치된 시뮬레이터 런타임이 iOS 26.5뿐이라 돌리지 못했다 |

경고(모두 프로젝트 코드 밖, 이번 변경과 무관):
- `'SKPaymentTransactionState' is deprecated: first deprecated in iOS 18.0` 1건: Apple SDK 헤더 `StoreKitTest.framework/Headers/SKTestTransaction.h:34`. 새 DerivedData라 `ProStoreTests`가 가져오는 StoreKitTest 모듈을 처음부터 미리 컴파일하면서 나온다. 앞선 빌드에서는 모듈 캐시가 있어 보이지 않았다.
- `not stripping binary because it is signed` 17건: Xcode가 테스트 프레임워크(XCTest 등)를 스트립하지 않는다는 도구 경고.
- `appintentsmetadataprocessor: Metadata extraction skipped. No AppIntents.framework dependency found.` 3건: App Intents를 쓰지 않아 건너뛴다는 안내.
- 프로젝트 Swift 코드의 컴파일러 경고: 0건.

## 4. 알아 둘 것

- 시뮬레이터·기기에 옛 ID(`dev.dh.sajincheop`)로 깔린 앱은 다른 앱으로 남는다. 새 `dev.dh.folio` 앱은 빈 저장소로 시작하므로 옛 앨범은 보이지 않는다. 출시 전이라 옛 앱은 지워도 된다.
- 콘솔에서 인물 벤치마크 로그를 거를 때 subsystem은 이제 `dev.dh.folio`다(DEBUG `-peopleBenchmark` 전용).
- 사용자 개입으로 남은 일: Apple Developer Program 가입 뒤 이 ID로 App ID를 만들고(U-1), App Store Connect에 앱을 이 ID로 등록한다(U-3). 첫 업로드 뒤에는 번들 ID를 바꿀 수 없다.
