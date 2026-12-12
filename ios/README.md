# Memorize Me iOS 빌드

기존 Flutter 루트에서 작업합니다. Runner의 Bundle ID는 `com.memorize.me`이고 최소 배포 대상은 iOS 13입니다. Firebase·카메라 플러그인의 최소 배포 대상에 맞췄습니다.

## 외부 설정

1. Android에서 쓰는 Firebase 프로젝트에 iOS 앱 `com.memorize.me`를 등록합니다. Firebase Authentication의 Google·Apple 제공자를 활성화하고 iOS용 `GoogleService-Info.plist`를 받습니다. `CLIENT_ID`와 `REVERSED_CLIENT_ID`가 포함된 파일을 사용합니다.
2. 해당 Google Cloud 프로젝트에서 Google Drive, Sheets, Picker API를 활성화합니다. iOS OAuth 클라이언트에서 커스텀 URI 스킴 사용을 허용합니다. Picker는 같은 iOS 클라이언트로 `<REVERSED_CLIENT_ID>:/oauth2redirect`에 돌아오고, 선택한 파일에 대해 `drive.file` 권한만 요청합니다.
3. TestFlight 서명 전 Apple Developer의 App ID에서 Sign in with Apple을 활성화하고 해당 프로비저닝 프로파일을 사용합니다.

## Windows에서 Codemagic으로 시뮬레이터 빌드

PowerShell에서 Firebase plist를 로컬에 저장한 후 다음 값으로 Codemagic의 `ios_firebase` 환경 변수 그룹에 `IOS_FIREBASE_PLIST_BASE64`를 등록합니다. 값은 Codemagic 설정에만 저장합니다.

```powershell
[Convert]::ToBase64String([IO.File]::ReadAllBytes("$PWD\ios\Runner\GoogleService-Info.plist"))
```

Codemagic에서 이 저장소와 `codex/ios-support` 브랜치를 선택하고 **Memorize Me iOS Simulator** 워크플로를 수동 실행합니다. 생성된 `memorize-me-ios-simulator.zip`을 iOS Simulator 또는 Appetize에서 사용합니다.

Mac에서 직접 컴파일할 경우 저장소 루트에서 실행합니다.

```sh
sh ios/configure_firebase.sh
flutter pub get
flutter build ios --simulator --debug
```

## TestFlight 실기기 빌드

1. App Store Connect에 앱을 등록합니다. Codemagic의 Apple Developer 연동 이름을 `memorize_me`로 설정하고, 해당 Bundle ID의 App Store 배포 인증서·프로파일을 등록합니다.
2. Codemagic의 `ios_release` 환경 변수 그룹에 앱의 숫자 Apple ID를 `APP_STORE_APPLE_ID`로 등록하고, 기존 출시 설정의 `PRIVACY_POLICY_URL` 및 `ACCOUNT_DELETION_URL`을 추가합니다.
3. **Memorize Me TestFlight** 워크플로를 수동 실행합니다. 빌드 처리가 끝나면 App Store Connect에서 내부 테스터 그룹에 배정합니다.

첫 실기기 확인 범위는 최초 실행, Google·Apple 로그인과 계정 삭제, 비공개 Google 시트 선택과 가져오기, 카메라·HEIF 사진, 학습 효과음·햅틱, iPad 공유입니다.
