import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:memorize_app/services/ai_model_service.dart';
import 'package:memorize_app/services/ai_service.dart';
import 'package:memorize_app/services/api_key_service.dart';
import 'package:memorize_app/services/photo_word_ai_service.dart';
import 'package:memorize_app/providers/ai_settings_provider.dart';

class MemoryAiKeys extends ApiKeyService {
  final values = <AiProvider, String>{};
  @override
  Future<String?> getApiKey(AiProvider provider) async => values[provider];
  @override
  Future<void> saveApiKey(AiProvider provider, String key) async {
    values[provider] = key;
  }
}

http.Response listing(List<Map<String, dynamic>> models) =>
    http.Response(jsonEncode({'data': models}), 200);
Map<String, dynamic> free(String id, {bool photo = false}) => {
  'id': id,
  'pricing': {'prompt': '0', 'completion': '0'},
  'architecture': {
    'input_modalities': ['text', if (photo) 'image'],
    'output_modalities': ['text'],
  },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('목록은 생성 없이 조회하고 24시간 캐시·수동 갱신·키 변경을 구분한다', () async {
    var at = DateTime(2026, 12, 7);
    var calls = 0;
    final service = AiModelService(
      now: () => at,
      client: MockClient((r) async {
        expect(r.method, 'GET');
        calls++;
        return listing([free('test-chat')]);
      }),
    );
    addTearDown(service.close);
    await service.catalog(AiProvider.openRouter, 'secret-fixture-one');
    await service.catalog(AiProvider.openRouter, 'secret-fixture-one');
    expect(calls, 1);
    at = at.add(const Duration(hours: 25));
    await service.catalog(AiProvider.openRouter, 'secret-fixture-one');
    await service.catalog(
      AiProvider.openRouter,
      'secret-fixture-one',
      refresh: true,
    );
    await service.catalog(AiProvider.openRouter, 'secret-fixture-two');
    expect(calls, 4);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys().join(), isNot(contains('secret-fixture')));
    expect(
      prefs.getKeys().map(prefs.get).join(),
      isNot(contains('secret-fixture')),
    );
  });

  test('Gemini 페이지를 합치고 텍스트 미지원·음성 모델을 제외한다', () async {
    var calls = 0;
    final service = AiModelService(
      client: MockClient((r) async {
        calls++;
        expect(r.headers['x-goog-api-key'], 'fixture');
        return http.Response(
          jsonEncode({
            'models': [
              {
                'name':
                    calls == 1
                        ? 'models/gemini-3.1-flash-lite'
                        : 'models/gemini-next',
                'supportedGenerationMethods': ['generateContent'],
              },
              {
                'name': 'models/gemini-live-audio',
                'supportedGenerationMethods': ['generateContent'],
              },
              {
                'name': 'models/embedding',
                'supportedGenerationMethods': ['embedContent'],
              },
            ],
            if (calls == 1) 'nextPageToken': 'next',
          }),
          200,
        );
      }),
    );
    addTearDown(service.close);
    final result = await service.catalog(AiProvider.gemini, 'fixture');
    expect(calls, 2);
    expect(result.models.map((m) => m.id), [
      'gemini-3.1-flash-lite',
      'gemini-next',
    ]);
  });

  test('갱신 실패 시 캐시와 확인 시각을 보존하고 인증 오류는 숨기지 않는다', () async {
    var status = 200;
    final service = AiModelService(
      client: MockClient(
        (_) async =>
            status == 200
                ? listing([free('kept')])
                : http.Response('{}', status),
      ),
    );
    addTearDown(service.close);
    final old = await service.catalog(AiProvider.openRouter, 'fixture');
    status = 503;
    final failed = await service.catalog(
      AiProvider.openRouter,
      'fixture',
      refresh: true,
    );
    expect(failed.models.single.id, 'kept');
    expect(failed.checkedAt, old.checkedAt);
    expect(failed.warning, isNotNull);
    status = 401;
    await expectLater(
      service.catalog(AiProvider.openRouter, 'fixture', refresh: true),
      throwsA(
        isA<CustomApiException>().having(
          (e) => e.code,
          'code',
          'api_key_invalid',
        ),
      ),
    );
  });

  test('무료 연결에서 유료·미확인 모델은 실제 요청하지 않는다', () async {
    final service = AiModelService(
      client: MockClient(
        (_) async => listing([
          {
            'id': 'paid-mini',
            'pricing': {'prompt': '1', 'completion': '2'},
          },
          {'id': 'unknown-mini'},
          free('free-chat'),
        ]),
      ),
    );
    addTearDown(service.close);
    final requested = <String>[];
    final result = await service.run(
      provider: AiProvider.openRouter,
      key: 'fixture',
      currentModel: '',
      automatic: true,
      freeOnly: true,
      connecting: true,
      request: (o) async {
        requested.add(o.modelName);
        return 'ok';
      },
    );
    expect(requested, ['free-chat']);
    expect(result.option.modelName, 'free-chat');
  });

  test('유료로 바뀐 기존 무료 모델은 다시 사용하지 않는다', () async {
    final service = AiModelService(
      client: MockClient(
        (_) async => listing([
          {
            'id': 'old',
            'pricing': {'prompt': '1', 'completion': '1'},
          },
          free('replacement'),
        ]),
      ),
    );
    addTearDown(service.close);
    final result = await service.run(
      provider: AiProvider.openRouter,
      key: 'fixture',
      currentModel: 'old',
      automatic: true,
      freeOnly: true,
      request: (o) async {
        expect(o.modelName, 'replacement');
        return 1;
      },
    );
    expect(result.option.modelName, 'replacement');
  });

  test('정상인 기존 모델은 목록 조회 없이 유지한다', () async {
    final service = AiModelService(
      client: MockClient((_) async => throw StateError('조회하면 안 됨')),
    );
    addTearDown(service.close);
    final result = await service.run(
      provider: AiProvider.openAI,
      key: 'fixture',
      currentModel: 'working',
      automatic: true,
      freeOnly: false,
      request: (o) async => o.modelName,
    );
    expect(result.value, 'working');
  });

  test('폐기 시 같은 업체 내 복구하고 세 후보까지만 시도한다', () async {
    final service = AiModelService(
      client: MockClient(
        (_) async =>
            listing([for (var i = 0; i < 5; i++) free('candidate-$i')]),
      ),
    );
    addTearDown(service.close);
    final tried = <String>[];
    await expectLater(
      service.run(
        provider: AiProvider.openRouter,
        key: 'fixture',
        currentModel: 'old',
        automatic: true,
        freeOnly: false,
        request: (o) async {
          tried.add(o.modelName);
          throw CustomApiException('model_unavailable', 'gone');
        },
      ),
      throwsA(isA<CustomApiException>()),
    );
    expect(tried.length, 3);
    expect(tried.first, 'old');
    final result = await service.run(
      provider: AiProvider.openRouter,
      key: 'fixture',
      currentModel: 'old',
      automatic: true,
      freeOnly: false,
      request: (o) async {
        if (o.modelName == 'old') {
          throw CustomApiException('model_unavailable', 'gone');
        }
        return o.modelName;
      },
    );
    expect(result.option.modelName, 'candidate-0');
  });

  for (final code in [
    'api_key_invalid',
    'quota_exceeded',
    'network_error',
    'server_overloaded',
  ]) {
    test('$code 오류로 후보 전체를 호출하지 않는다', () async {
      final service = AiModelService(
        client: MockClient((_) async => listing([free('a'), free('b')])),
      );
      addTearDown(service.close);
      var count = 0;
      await expectLater(
        service.run(
          provider: AiProvider.openRouter,
          key: 'fixture',
          currentModel: '',
          automatic: true,
          freeOnly: true,
          connecting: true,
          request: (o) async {
            count++;
            throw CustomApiException(code, 'fixture');
          },
        ),
        throwsA(isA<CustomApiException>()),
      );
      expect(count, 1);
    });
  }

  test('직접 지정 모드는 폐기돼도 다른 모델로 바꾸지 않는다', () async {
    final service = AiModelService(
      client: MockClient((_) async => throw StateError('조회 금지')),
    );
    addTearDown(service.close);
    var count = 0;
    await expectLater(
      service.run(
        provider: AiProvider.openAI,
        key: 'fixture',
        currentModel: 'manual',
        automatic: false,
        freeOnly: false,
        request: (o) async {
          count++;
          throw CustomApiException('model_unavailable', 'gone');
        },
      ),
      throwsA(isA<CustomApiException>()),
    );
    expect(count, 1);
  });

  test('사진은 공식 기능 정보가 확인된 모델만 사용한다', () async {
    final service = AiModelService(
      client: MockClient(
        (_) async => listing([free('text'), free('vision', photo: true)]),
      ),
    );
    addTearDown(service.close);
    final result = await service.run(
      provider: AiProvider.openRouter,
      key: 'fixture',
      currentModel: 'text',
      automatic: true,
      freeOnly: true,
      photo: true,
      request: (o) async {
        expect(o.modelName, 'vision');
        return 'ok';
      },
    );
    expect(result.option.modelName, 'vision');
  });

  test('키만으로 연결을 검사하고 검증 중 저장된 키를 변경하지 않는다', () async {
    final keys = MemoryAiKeys()..values[AiProvider.openRouter] = 'previous';
    final models = AiModelService(
      client: MockClient((_) async => listing([free('chat')])),
    );
    final ai = AiService(
      keys,
      modelService: models,
      client: MockClient((r) async {
        expect(r.headers['Authorization'], 'Bearer new-key');
        expect(jsonDecode(r.body)['model'], 'chat');
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'message': {'content': '{"ok":true}'},
              },
            ],
          }),
          200,
        );
      }),
    );
    addTearDown(models.close);
    addTearDown(ai.close);
    final option = await ai.connect(
      provider: AiProvider.openRouter,
      apiKey: 'new-key',
      freeOnly: true,
    );
    expect(option.modelName, 'chat');
    expect(await keys.getApiKey(AiProvider.openRouter), 'previous');
  });

  test('사진 요청도 같은 선택기를 사용하고 실제 모델을 기록한다', () async {
    final keys = MemoryAiKeys()..values[AiProvider.openRouter] = 'fixture';
    final settings = AiSettingsProvider();
    await settings.loadSettings();
    settings.setModel(AiProvider.openRouter, 'text');
    settings.setSetupSource(AiProvider.openRouter, freeSetup: true);
    await settings.saveSettings();
    final models = AiModelService(
      client: MockClient(
        (_) async => listing([free('text'), free('vision', photo: true)]),
      ),
    );
    final photos = PhotoWordAiService(
      keys,
      settings: settings,
      models: models,
      client: MockClient((r) async {
        expect(jsonDecode(r.body)['model'], 'vision');
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'finish_reason': 'stop',
                'message': {
                  'content': jsonEncode({
                    'entries': [
                      {
                        'word': 'apple',
                        'printed_meanings': ['사과'],
                        'suggested_meanings': [],
                        'uncertain': false,
                        'examples': [],
                      },
                    ],
                  }),
                },
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    addTearDown(settings.dispose);
    addTearDown(models.close);
    addTearDown(photos.close);
    final result = await photos.extract(Uint8List.fromList([1]), [
      const AiRequestOption(provider: AiProvider.openRouter, modelName: 'text'),
    ]);
    expect(result.usedOption.modelName, 'vision');
    expect(settings.selectedModelFor(AiProvider.openRouter), 'text');
    expect(settings.photoModelFor(AiProvider.openRouter), 'vision');
  });

  test('공식 목록 갱신으로 추가·삭제된 후보를 반영하고 중단 시 한 번만 재조회한다', () async {
    var calls = 0;
    final models = AiModelService(
      client: MockClient((_) async {
        calls++;
        return listing([free(calls == 1 ? 'old' : 'new')]);
      }),
    );
    addTearDown(models.close);
    await models.catalog(AiProvider.openRouter, 'fixture');
    final result = await models.run(
      provider: AiProvider.openRouter,
      key: 'fixture',
      currentModel: 'old',
      automatic: true,
      freeOnly: true,
      request: (o) async {
        if (o.modelName == 'old') {
          throw CustomApiException('model_unavailable', 'gone');
        }
        return o.modelName;
      },
    );
    expect(result.option.modelName, 'new');
    expect(calls, 2);
  });

  test('원격 무료 정책은 캐시를 읽을 때 재평가하고 유료 요금보다 우선하지 않는다', () async {
    var at = DateTime(2026, 12, 7);
    final service = AiModelService(
      now: () => at,
      policyJson:
          () => jsonEncode({
            'openRouter': [
              {
                'id': 'special',
                'access': 'free',
                'expiresAt': '2026-12-07T01:00:00.000',
              },
              {'id': 'paid', 'access': 'free'},
            ],
          }),
      client: MockClient(
        (_) async => listing([
          {'id': 'special'},
          {
            'id': 'paid',
            'pricing': {'prompt': '1', 'completion': '1'},
          },
        ]),
      ),
    );
    addTearDown(service.close);
    var result = await service.catalog(AiProvider.openRouter, 'fixture');
    expect(result.models.first.freeEligible, isTrue);
    expect(result.models.last.freeEligible, isFalse);
    at = at.add(const Duration(hours: 2));
    result = await service.catalog(AiProvider.openRouter, 'fixture');
    expect(result.models.first.freeEligible, isFalse);
  });

  test('직접 지정한 HTTPS 서버 외의 주소로 키를 보내지 않는다', () async {
    final urls = <Uri>[];
    final service = AiModelService(
      client: MockClient((r) async {
        urls.add(r.url);
        expect(r.followRedirects, isFalse);
        return listing([free('custom')]);
      }),
    );
    addTearDown(service.close);
    await service.catalog(
      AiProvider.customOpenAI,
      'fixture',
      endpoint: 'https://example.test/api/v1/chat/completions',
    );
    expect(urls.single.toString(), 'https://example.test/api/v1/models');
    await service.catalog(
      AiProvider.customOpenAI,
      'fixture',
      endpoint: 'http://example.test/v1/chat/completions',
    );
    expect(urls.length, 1);
  });

  test('실제 텍스트 요청이 폐기된 모델을 복구하고 설정에도 실제 모델을 기록한다', () async {
    final settings = AiSettingsProvider();
    await settings.loadSettings();
    settings.setModel(AiProvider.openRouter, 'old');
    settings.setSetupSource(AiProvider.openRouter, freeSetup: false);
    await settings.saveSettings();
    final keys = MemoryAiKeys()..values[AiProvider.openRouter] = 'fixture';
    final models = AiModelService(
      client: MockClient((_) async => listing([free('replacement')])),
    );
    final sent = <String>[];
    final ai = AiService(
      keys,
      settings: settings,
      modelService: models,
      client: MockClient((r) async {
        final id = jsonDecode(r.body)['model'] as String;
        sent.add(id);
        if (id == 'old') {
          return http.Response('{"error":{"code":"model_not_found"}}', 404);
        }
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'message': {'content': 'An apple a day.'},
              },
            ],
          }),
          200,
        );
      }),
    );
    addTearDown(ai.close);
    addTearDown(models.close);
    addTearDown(settings.dispose);
    await ai.generateExampleSentence(
      'apple',
      'fruit',
      'old',
      provider: AiProvider.openRouter,
    );
    expect(sent, ['old', 'replacement']);
    expect(settings.selectedModelFor(AiProvider.openRouter), 'replacement');
  });

  test('기존 설정을 자동 모드로 유지하고 직접 선택·사진 모델을 저장 및 삭제한다', () async {
    SharedPreferences.setMockInitialValues({
      'ai_model_gemini': 'working',
      'ai_provider_setup_sources': ['gemini:free'],
    });
    final settings = AiSettingsProvider();
    await settings.loadSettings();
    expect(settings.usesAutomaticModel(AiProvider.gemini), isTrue);
    expect(settings.selectedModelFor(AiProvider.gemini), 'working');
    await settings.setAutomaticModel(AiProvider.gemini, false);
    await settings.recordResolvedModel(AiProvider.gemini, 'photo', photo: true);
    final restored = AiSettingsProvider();
    await restored.loadSettings();
    expect(restored.usesAutomaticModel(AiProvider.gemini), isFalse);
    expect(restored.photoModelFor(AiProvider.gemini), 'photo');
    expect(restored.selectedModelFor(AiProvider.gemini), 'working');
    await restored.removeProviderConfiguration(
      AiProvider.gemini,
      remainingProviders: [],
    );
    expect(restored.photoModelFor(AiProvider.gemini), isNull);
    expect(restored.usesAutomaticModel(AiProvider.gemini), isTrue);
    settings.dispose();
    restored.dispose();
  });

  test('기본 무료 후보여도 공식 유료 요금이 있으면 무료 연결에서 제외한다', () async {
    final service = AiModelService(
      client: MockClient(
        (_) async => http.Response(
          jsonEncode({
            'models': [
              {
                'name': 'models/gemini-3.1-flash-lite',
                'supportedGenerationMethods': ['generateContent'],
                'pricing': {'prompt': '1', 'completion': '1'},
              },
            ],
          }),
          200,
        ),
      ),
    );
    addTearDown(service.close);
    var calls = 0;
    await expectLater(
      service.run(
        provider: AiProvider.gemini,
        key: 'fixture',
        currentModel: '',
        automatic: true,
        freeOnly: true,
        connecting: true,
        request: (_) async {
          calls++;
          return 'ok';
        },
      ),
      throwsA(
        isA<CustomApiException>().having(
          (e) => e.code,
          'code',
          'model_selection_empty',
        ),
      ),
    );
    expect(calls, 0);
  });

  test('목록 조회가 한도 초과이면 생성 검사를 추가로 호출하지 않는다', () async {
    final service = AiModelService(
      client: MockClient((_) async => http.Response('{}', 429)),
    );
    addTearDown(service.close);
    var calls = 0;
    await expectLater(
      service.run(
        provider: AiProvider.groq,
        key: 'fixture',
        currentModel: '',
        automatic: true,
        freeOnly: true,
        connecting: true,
        request: (_) async {
          calls++;
          return 'ok';
        },
      ),
      throwsA(
        isA<CustomApiException>().having(
          (e) => e.code,
          'code',
          'quota_exceeded',
        ),
      ),
    );
    expect(calls, 0);
  });
}
