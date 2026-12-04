# Folio

소중한 사람 한 명 한 명의 앨범이 알아서 채워지는 iPhone 사진 앱입니다.
얼굴로 그 사람의 사진을 찾아 인물 앨범으로 묶고, 새 사진이 생기면 이어서 채웁니다. 방향은 [docs/DIRECTION.md](docs/DIRECTION.md)에 있습니다.

## 기능

- **홈**: 몇 년 전 오늘의 앨범, 자주 보는 인물, 최근 본 앨범
- **보관함**: 앨범을 카드 더미로 넘겨 보기, 전체·인물·장소로 걸러 보기
- **앨범**: 가로 캐러셀과 필름 스트립, 기간·장소 요약, 사진 이름 붙이기, 순서 바꾸기, 표지 설정
- **뷰어**: 확대, 이전·다음, 슬라이드쇼, 속한 앨범 표시, 빼기 실행 취소
- **정리**: 인물 앨범 제안(새 인물 앨범, 새 사진 채우기, 같은 사람인가요?), 어느 앨범에도 없는 사진을 골라 여러 앨범에 한 번에 넣기, 오른쪽 연도 막대
- **검색**: 앨범 이름으로 찾기
- **미니 바**: 보던 사진으로 돌아가기
- **Folio Pro**(한 번 결제): 앨범 무제한, 앨범 추천, 홈의 추천 앨범, 인물 앨범(얼굴 분석은 기기 안에서만), 비밀 앨범. 무료는 앨범 5개까지

한 사진은 여러 앨범에 속할 수 있습니다(`Photo` – `AlbumPhoto` – `Album`). 앨범은 사진을 복사하지 않고 사진 보관함의 식별자만 가집니다.

## 실행

SwiftUI · SwiftData · PhotoKit, iOS 17 이상(Xcode 26에서 빌드).

```sh
open PhotoAlbum.xcodeproj
# 또는 시뮬레이터 테스트
xcodebuild -project PhotoAlbum.xcodeproj -scheme PhotoAlbum \
  -destination "platform=iOS Simulator,name=iPhone 17" test
```

실행 인자 `-seedDemo`를 주면 기기의 사진으로 예시 앨범을 만듭니다(디버그 빌드).

`mockup/`에는 구현 전 HTML 목업과 화면 캡처가 있습니다.

출시까지 남은 일은 [docs/RELEASE.md](docs/RELEASE.md)에 있습니다. 앱 아이콘 원본은 `design/app-icon/`에 있습니다.
