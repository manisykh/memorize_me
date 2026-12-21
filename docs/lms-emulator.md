# LMS 에뮬레이터 검증

서버 의존성은 `lms_backend`에서 `npm ci`로 설치한다. Firebase CLI에는 JDK 21 이상을 사용한다. `lms_backend/.secret.local`에 `LMS_PIN_SECRET`을 설정한다. 로컬 테스트에는 32자 이상의 임의 값을 쓰고 운영에는 Secret Manager를 사용한다.

```powershell
firebase emulators:exec --config firebase.lms.json --project demo-memorize-lms --only auth,firestore,functions "node --test lms_backend/student_pin.test.mjs"
```

화면을 직접 확인할 때는 `emulators:start`로 같은 데모 프로젝트를 실행한다. Auth에서 테스트 관리자 이메일 계정을 만들고 다음 문서를 에뮬레이터에 준비한다.

| 문서 | 데이터 |
|---|---|
| `academyCodes/DEMO` | `academyId`는 `demo-school` |
| `academies/demo-school` | `ownerUid`는 테스트 관리자 UID |
| `academies/demo-school/students/student1` | `isActive`는 `false` |
| `academies/demo-school/billing/current` | `status`는 `trial`, `periodId`는 `trial1`, `usedSeatCount`는 0, `endsAt`은 미래 시각 Timestamp |

```powershell
flutter run -d chrome --web-port=8741 --dart-define=APP_PROFILE=teacher --dart-define=LMS_EMULATOR_HOST=127.0.0.1
flutter run -d chrome --web-port=8740 --dart-define=APP_PROFILE=lms --dart-define=LMS_EMULATOR_HOST=127.0.0.1
```

교사 화면에서 테스트 관리자로 로그인한 뒤 `demo-school`과 `student1`을 입력하고 PIN 설정과 활성화를 실행한다. 학생 화면에서 `DEMO`, `student1`과 설정한 PIN으로 로그인한다. 교사 화면에서 학생을 비활성화한 다음 학생 화면에서 로그아웃하고 다시 로그인하면 거절되어야 한다.

## 운영자 청구 및 입금 확인

Auth 테스트 계정에 대응하는 `platformAdmins/{uid}` 문서에 `isActive: true`를 지정한다. 학원 계약의 `billing/current`에 `billingType`(`flatMonthly` 또는 `perStudent`), 원 단위 정수 `unitPrice`, 필요한 경우 `studentLimit`을 지정한다. 아래 명령으로 운영자 화면을 연다.

```powershell
flutter run -d chrome --web-port=8742 --dart-define=APP_PROFILE=teacher --dart-define=LMS_BILLING_OPERATOR=true --dart-define=LMS_EMULATOR_HOST=127.0.0.1
firebase emulators:exec --config firebase.lms.json --project demo-memorize-lms --only auth,firestore,functions "node --test lms_backend/invoices.test.mjs"
```

이용 주기가 끝난 뒤 **청구서 확정**으로 다음 월 기본료와 직전 주기의 미정산 추가 요금을 확정한다. 입금 내역을 확인하고 **실제 입금액(원)**을 입력해 **입금 확인 및 연장**을 실행한다. 입금 확인이 늦으면 확인 시점부터 새 이용 기간을 시작한다. 월 청구일은 한국시간을 기준으로 하며, 해당 날짜가 없는 달에는 말일을 적용한다.
