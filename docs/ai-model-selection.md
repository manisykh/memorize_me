# AI 자동 연결

기본 연결은 제공업체 선택 → 키 입력 → 연결 완료입니다. 모델 직접 선택은 고급 설정에서 사용합니다.

## 변경 파일

| 파일 | 변경 이유 |
| --- | --- |
| `lib/screens/ai_provider_setup_screen.dart` | 선택한 시안의 키 중심 연결 흐름과 성공 후 설정 저장 |
| `lib/widgets/ai_model_options.dart` | 공통 고급 설정, 자동/직접 선택, 목록 갱신 |
| `lib/widgets/ai_settings_card.dart` | 후보 전체 생성 검사 제거 및 검증 후 모델 설정 적용 |
| `lib/services/ai_model_service.dart` | 업체별 목록 조회·캐시·비용/사진 분류·같은 업체 모델 복구 |
| `lib/providers/ai_settings_provider.dart` | 기존 모델 보존, 자동/직접 모드 및 사진 모델 저장 |
| `lib/services/ai_service.dart` | 텍스트 요청에 자동 선택 적용, 임시 키 검증, 실제 모델 기록 |
| `lib/services/photo_word_ai_service.dart` | 사진 지원 확인 후 전송, 실제 사진 모델 기록 |
| `lib/providers/photo_import_controller.dart` | 공통 서비스의 사진 모델 판단 사용 |
| `lib/services/app_config_service.dart` | 원격 모델 정책 설정 추가 |
| `lib/main.dart` | 공통 모델 서비스 주입과 클라이언트 수명 관리 |
| `pubspec.yaml`, `pubspec.lock` | 키를 노출하지 않는 캐시 지문에 crypto 사용 |
| `test/services/ai_model_service_test.dart` | 캐시·비용 보호·복구·설정 호환성·사진 요청 검증 |
| `test/screens/ai_provider_setup_test.dart` | 연결 성공/실패 시 설정 보존, 모바일 레이아웃·고급 설정 검증 |

## 모델 정보

- `AiModelService`가 공식 목록을 조회하고 학습용 모델만 분류합니다. Gemini와 Claude의 목록 인증 방식 및 Gemini·Claude·Cohere 페이지 처리를 별도로 지원합니다.
- 일반 OpenAI 호환 업체는 기존 Chat Completions 주소와 같은 서버의 `/models`를 조회합니다. Perplexity·Z.AI는 목록 조회 대신 기존 제공업체 카탈로그의 후보를 사용합니다.
- 직접 연결 서버는 HTTPS 주소만 허용합니다. 주소가 `/chat/completions`로 끝나면 같은 서버의 `/models`를 조회합니다. 미지원이면 보유 키 연결의 직접 선택에서 모델 ID를 입력할 수 있습니다.
- 캐시는 제공업체·주소·키의 SHA-256 지문별로 분리합니다. 원본 키는 캐시에 저장하지 않습니다. 24시간 경과 시 갱신하고 수동 새로고침은 즉시 요청합니다. 실패한 갱신으로 기존 목록·확인 시각을 덮어쓰지 않습니다.
- 목록에 보이는 것은 생성 성공을 보장하지 않습니다. 실제 연결은 짧은 JSON 응답으로 확인하며 최대 세 후보를 순차 시도합니다. 응답 길이도 제한합니다.

## 비용과 기능

무료 모델, 무료 플랜 대상, 무료 크레딧 대상, 유료, 요금 미확인을 구분합니다. 무료 연결에서 유료·미확인 후보는 제외합니다. 무료 플랜·크레딧 여부가 확인돼도 해당 계정의 결제 설정과 잔액을 API 목록만으로 보장할 수는 없습니다. 서비스가 별도 과금 계정을 설정하거나 유료 모델로 자동 승격하지는 않습니다.

모든 새 모델을 무료·사진 지원으로 추정하지 않습니다. 공식 목록의 기능·요금 정보와 보수적인 기본 후보 정보를 사용합니다. 정보를 제공하지 않는 업체의 새 후보는 아래 원격 정책으로 보완합니다. API 계약 변경이나 무료 정책 변경까지 무인으로 해결하는 구조는 아닙니다.

사진 분석은 목록에서 사진 지원이 확인된 모델만 선택한 후 전송합니다. 사진 모델을 선택해도 기존 텍스트 모델은 유지됩니다. 직접 지정 모드는 지정한 모델 외에 다른 모델을 자동 선택하지 않습니다.

## 원격 정책 보완

기존 Firebase Remote Config에 선택 값 `ai_model_policy_json`을 추가했습니다. 설정하지 않아도 기본 정책으로 동작합니다. 예시는 형식 설명용이며 실서비스에 그대로 게시하지 않습니다.

```json
{
  "gemini": [
    {
      "id": "공식적으로-확인한-모델-ID",
      "access": "freeTier",
      "photo": true,
      "priority": 5,
      "expiresAt": "공식-조건을-재검토할-ISO8601-시각"
    }
  ],
  "openAI": [
    { "id": "사용-중단할-모델-ID", "disabled": true }
  ]
}
```

- 업체 이름은 `AiProvider.name`, `access`는 `free`·`freeTier`·`credit`·`paid`·`unknown`입니다.
- 우선순위는 작을수록 먼저이며, 정상 작동하는 현재 모델을 우선합니다. 원격 정책은 로컬 캐시를 읽을 때도 재평가합니다.
- `photo: false`로 사진 전송 대상을 제외할 수 있습니다. `disabled: true`는 후보에서 제외합니다.
- 만료된 정책은 적용하지 않습니다. 업체가 실제 유료 가격을 제공하면 원격 설정에서 무료라고 해도 유료 판정을 유지합니다.
- 목록 조회 미지원 업체에 새 후보를 추가할 때는 기존 `ai_provider_catalog_json`의 해당 업체 `models`에도 ID를 추가합니다. 키를 원격 설정에 넣으면 안 됩니다.
- 원격 설정 자체의 반영 시점은 기존 `AppConfigService`의 fetch 주기를 따릅니다. 모델 목록 새로고침이 Firebase fetch 제한을 우회하지는 않습니다.

## 기존 사용자와 실패 처리

기존 모델은 자동 모드의 첫 후보로 유지합니다. 무료 연결의 모델은 갱신된 정보에서도 비용 조건을 확인합니다. 중단·모델 접근 제한이 확인되면 같은 업체의 목록을 한 번 갱신하고 최대 세 후보 안에서 복구합니다. 인증 실패·한도 초과·통신 장애 때문에 후보 전체를 반복 생성하지 않습니다.

다른 업체로의 전환은 기존 자동 대체 설정과 우선순위를 따릅니다. 비용 출처 기록이 없는 기존 연결은 현재 모델을 유지하고, 다른 모델로 교체하기 전에 고급 설정에서 무료/보유 키 범위를 선택하게 합니다.

연결 화면은 검증에 성공하기 전에는 기존 키·모델을 바꾸지 않습니다. 실패한 연결은 키 입력 단계에 남겨 수정할 수 있습니다.

## 검증 명령

```powershell
flutter test test/services/ai_model_service_test.dart test/screens/ai_provider_setup_test.dart test/providers/ai_settings_provider_test.dart test/photo_import
```

UI 테스트의 가짜 키와 HTTP 응답으로 실계정 요금·한도를 검증할 수는 없습니다. 실제 키 점검은 무료/유료 계정 조건을 확인한 뒤 별도로 수행합니다.
