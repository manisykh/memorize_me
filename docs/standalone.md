# Memorize Me 납품판 빌드

기존 개인판은 Android에서 빌드 옵션을 생략하면 된다. 웹은 개인판 Firebase 설정이 없어 기본값을 Basic으로 둔다. LMS와 교사 프로필은 Phase 2 인증이 준비될 때까지 실행을 차단한다.

## 개발용 확인

```powershell
flutter pub get
flutter analyze --no-pub lib test
flutter test --no-pub
flutter run -d chrome --web-port=8732 --dart-define=APP_PROFILE=basic
flutter build apk --debug --dart-define=APP_PROFILE=standard
flutter build web --release --dart-define=APP_PROFILE=premium
```

Basic은 파일 및 공개 링크 입력과 기본 학습을 제공한다. Standard부터 시험지와 커스텀 헤더를 제공하며 Premium은 개인 키를 쓰는 AI 출제를 추가한다. 단어장 내보내기와 시험지 출력은 별도 기능이다.

## 고객별 패키지

브랜드 설정은 `brands/example.json`을 복사하고 고유한 앱 ID와 이름, 색상, PNG 경로를 지정한다. 로고는 assets/icons에 둔다. JSON에는 공개 가능한 값만 넣는다. 고객별로 사용하지 않는 이미지와 자료가 포함되지 않았는지 확인한다.

```powershell
python tool/build_standalone.py brands/example.json web
python tool/build_standalone.py brands/example.json android
```

임시 프로젝트에서 빌드하고 결과물을 build/brands 아래에 보관한다. Android는 디버그 APK다. iOS는 macOS에서 같은 명령의 마지막 인자를 ios로 바꾸면 서명하지 않은 앱을 빌드한다. 스토어 배포용 서명과 OAuth 고객 설정은 별도 작업이다. 비공개 시트 옵션은 기존 Google 인증을 사용하는 모바일에서 등록된 클라이언트와 서명 설정을 준비한 뒤 직접 빌드할 때만 사용한다.

## 데이터 확인

- Google 시트는 공개 단어 자료의 링크 또는 게시 URL을 입력한다. 학생 정보는 공개하지 않는다. 브라우저가 접근을 거부하면 CSV 또는 XLSX로 내려받아 가져온다.
- 브라우저의 주소와 포트가 바뀌면 기존 IndexedDB 데이터에 접근하지 못할 수 있다. 사이트 데이터를 지우기 전에 설정에서 JSON 파일을 저장한다.
- JSON은 단어별 복습 상태와 추가 뜻을 포함한다. 이전 학습 세션과 API 키, 인증 정보는 포함하지 않는다. 복원은 기존 단어장을 유지하고 새 이름으로 추가한다.
- SQLite 웹 패키지를 업데이트하면 `dart run sqflite_common_ffi_web:setup`으로 워커와 SQLite WASM을 함께 갱신한다.
- 납품 전 실제 브라우저에서 단어장 추가 후 새로고침, JSON 재가져오기, 공개 시트 및 파일 가져오기, 한글 PDF 다운로드를 확인한다. 모바일에서는 기본 학습 중 Firebase 요청이 없는지 네트워크 기록을 확인한다.
