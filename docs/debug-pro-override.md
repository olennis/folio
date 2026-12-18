# 개발용 Pro 켜기(`-forcePro`)

**개발(DEBUG) 빌드 전용 오버라이드다.** 실제 결제나 StoreKit 구매를 흉내 내지 않고, 영수증도 만들지 않는다.
`ProStore`가 StoreKit 결과 대신 이 값을 쓸 뿐이다(`PhotoAlbum/Store/ProStore.swift`, `#if DEBUG`).

## 출시 빌드
- 값을 읽는 코드와 키 이름(`forcePro`, `debug.forcePro`)이 모두 `#if DEBUG` 안에 있다. Release에서는 강제 값이 언제나 없다.
- App Store·TestFlight에 올리는 Archive는 Release 구성이라 인자를 줘도, 기기에 값이 남아 있어도 효과가 없다.
- 확인 방법: Release 빌드 실행 파일에서 `strings -a <앱>/PhotoAlbum | grep forcePro`가 아무것도 찾지 않아야 한다.

## 켜는 법
- 터미널(아이폰 연결, 개발 빌드가 설치된 상태):
  `xcrun devicectl device process launch --device <기기 ID> --terminate-existing dev.dh.pholio -forcePro YES`
- Xcode: Product → Scheme → Edit Scheme → Run → Arguments에 `-forcePro YES`(Build Configuration은 Debug). 공유 스킴에 넣은 채 커밋하지 않는다.

## 유지 조건
- 한 번 켜면 앱 설정(`UserDefaults`의 `debug.forcePro`)에 기억해, 홈 화면 아이콘으로 다시 열어도 Pro로 쓴다.
- 앱을 지우면 함께 사라진다. 개발 빌드를 덮어써 설치하면 남는다.
- 개인 팀 서명 앱은 약 7일 뒤 만료되므로 그때 다시 설치한다(설치만 하면 값은 남는다).
- 설정 화면 Pholio Pro 아래에 "개발용 강제 값(-forcePro)으로 켜져 있어요"가 보이면 이 오버라이드로 켜진 것이다.

## 끄는 법
- `-forcePro NO`: 무료로 강제(무료 경계 확인용). `-forcePro CLEAR`: 강제 값을 지우고 실제 구매 상태로 돌아간다.
- UI 테스트는 시작할 때마다 `-forcePro CLEAR`로 지운다.
