import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:memorize_app/models/photo_ai_capabilities.dart';
import 'package:memorize_app/models/photo_import_job.dart';
import 'package:memorize_app/providers/ai_settings_provider.dart';
import 'package:memorize_app/services/api_key_service.dart';
import 'package:memorize_app/services/custom_api_exception.dart';
import 'package:memorize_app/services/photo_import_service.dart';
import 'package:memorize_app/services/photo_word_ai_service.dart';

class FixtureKeys extends ApiKeyService {
  @override
  Future<String?> getApiKey(AiProvider provider) async => 'fixture-key';
}

const extraction =
    '{"entries":[{"word":"apple","printed_meanings":["사과"],"suggested_meanings":[],"uncertain":false},{"word":"abandon","printed_meanings":[],"suggested_meanings":["버리다"],"uncertain":false},{"word":"","printed_meanings":[],"suggested_meanings":[],"uncertain":true}]}';

void main() {
  for (final option in const [
    AiRequestOption(provider: AiProvider.gemini, modelName: 'gemini-2.5-flash'),
    AiRequestOption(provider: AiProvider.openAI, modelName: 'gpt-4o-mini'),
    AiRequestOption(provider: AiProvider.groq, modelName: 'qwen/qwen3.8-27b'),
    AiRequestOption(
      provider: AiProvider.anthropic,
      modelName: 'claude-sonnet-4-5',
    ),
  ]) {
    test('${option.provider.name} 이미지 응답을 같은 추출 계약으로 읽는다', () async {
      final service = PhotoWordAiService(
        FixtureKeys(),
        client: MockClient((request) async {
          final Map<String, dynamic> body;
          if (option.provider == AiProvider.gemini) {
            body = {
              'candidates': [
                {
                  'finishReason': 'STOP',
                  'content': {
                    'parts': [
                      {'text': extraction},
                    ],
                  },
                },
              ],
            };
          } else if (option.provider == AiProvider.anthropic) {
            body = {
              'stop_reason': 'end_turn',
              'content': [
                {'type': 'text', 'text': extraction},
              ],
            };
          } else {
            body = {
              'choices': [
                {
                  'finish_reason': 'stop',
                  'message': {'content': extraction},
                },
              ],
            };
          }
          return http.Response(
            jsonEncode(body),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      expect(
        (await service.extract(Uint8List(1), [
          option,
        ])).value[1].suggestedMeanings,
        ['버리다'],
      );
      service.close();
    });
  }
  test('원문·AI 제안·불완전한 행과 사용자 수정이 직렬화 후 유지된다', () {
    final entries = PhotoWordAiService.parse(extraction);
    expect(entries, hasLength(3));
    expect(entries[1].suggestedMeanings, ['버리다']);
    expect(entries[2].valid, isFalse);
    entries[0].meanings = '사과\n사과나무';
    entries[2].included = false;
    final job = PhotoImportJob(
      id: 'j',
      name: '단어장',
      dbFileName: 'j.db',
      isNew: true,
      pages: [
        PhotoImportPage(
          id: 'p',
          path: 'fixture.jpg',
          entries: entries,
          status: PhotoPageStatus.review,
        ),
      ],
    );
    final restored = PhotoImportJob.decode(job.encode());
    expect(restored.batch, isFalse);
    expect(restored.pages.single.entries[0].toWord().additionalMeanings, [
      '사과나무',
    ]);
    expect(restored.pages.single.entries[2].included, isFalse);
    expect(job.encode(), isNot(contains('fixture-key')));
  });

  test('잘린 응답·잘못된 타입은 일부 행만 조용히 저장하지 않는다', () {
    for (final response in [
      '{"entries":[',
      '{"entries":[{"word":12}]}',
      '{"entries":[]}',
    ]) {
      expect(
        () => PhotoWordAiService.parse(response),
        throwsA(isA<CustomApiException>()),
      );
    }
    expect(PhotoWordAiService.parse('```json\n$extraction\n```'), hasLength(3));
  });

  test('제공업체가 같아도 텍스트 모델·미검증 custom 모델은 제외된다', () {
    expect(
      PhotoAiCapabilities.supports(
        const AiRequestOption(
          provider: AiProvider.groq,
          modelName: 'openai/gpt-oss-120b',
        ),
      ),
      isFalse,
    );
    expect(
      PhotoAiCapabilities.supports(
        const AiRequestOption(
          provider: AiProvider.openAI,
          modelName: 'gpt-4o-mini',
        ),
      ),
      isTrue,
    );
    expect(
      PhotoAiCapabilities.supports(
        const AiRequestOption(
          provider: AiProvider.customOpenAI,
          modelName: 'gpt-4o-mini',
        ),
      ),
      isFalse,
    );
  });

  test('전송 사본은 올바른 방향과 읽을 수 있는 크기를 유지하고 EXIF를 제거한다', () {
    final original = img.Image(width: 4000, height: 1200);
    original.exif.imageIfd['Orientation'] = 6;
    final encoded = preparePhotoForAi(
      Uint8List.fromList(img.encodeJpg(original)),
    );
    final decoded = img.decodeJpg(encoded)!;
    expect(decoded.height, 3200);
    expect(decoded.width, 960);
    expect(decoded.exif.imageIfd.containsKey(0x0112), isFalse);
    expect(encoded.length, lessThan(4 * 1024 * 1024));
    expect(
      () => preparePhotoForAi(Uint8List.fromList([1, 2, 3])),
      throwsFormatException,
    );
  });

  test('무료 한도 오류 후 다음 이미지 지원 업체로만 대체한다', () async {
    final hosts = <String>[];
    final service = PhotoWordAiService(
      FixtureKeys(),
      client: MockClient((request) async {
        hosts.add(request.url.host);
        final body = jsonDecode(request.body) as Map;
        if (request.url.host.contains('googleapis')) {
          expect(
            (body['contents'] as List)
                .first['parts'][1]['inline_data']['mime_type'],
            'image/jpeg',
          );
          return http.Response('quota', 429);
        }
        expect(
          body['messages'][0]['content'][1]['image_url']['url'],
          startsWith('data:image/jpeg;base64,'),
        );
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'finish_reason': 'stop',
                'message': {'content': extraction},
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    final result = await service.extract(Uint8List.fromList([1, 2]), const [
      AiRequestOption(
        provider: AiProvider.groq,
        modelName: 'openai/gpt-oss-120b',
      ),
      AiRequestOption(
        provider: AiProvider.gemini,
        modelName: 'gemini-2.5-flash',
      ),
      AiRequestOption(provider: AiProvider.openAI, modelName: 'gpt-4o-mini'),
    ]);
    expect(hosts, ['generativelanguage.googleapis.com', 'api.openai.com']);
    expect(result.value, hasLength(3));
    service.close();
  });

  test('단일 후보가 실패하면 다른 업체로 임의 전송하지 않는다', () async {
    var requests = 0;
    final service = PhotoWordAiService(
      FixtureKeys(),
      client: MockClient((r) async {
        requests++;
        return http.Response('sensitive request echo', 429);
      }),
    );
    await expectLater(
      service.extract(Uint8List(1), const [
        AiRequestOption(
          provider: AiProvider.gemini,
          modelName: 'gemini-2.5-flash',
        ),
      ]),
      throwsA(
        isA<CustomApiException>().having(
          (e) => e.message,
          'safe error',
          isNot(contains('sensitive')),
        ),
      ),
    );
    expect(requests, 1);
    service.close();
  });

  test('인증 오류는 무한 대체하지 않고 안전한 안내로 멈춘다', () async {
    var requests = 0;
    final service = PhotoWordAiService(
      FixtureKeys(),
      client: MockClient((r) async {
        requests++;
        return http.Response('fixture-key and image', 401);
      }),
    );
    await expectLater(
      service.extract(Uint8List(1), const [
        AiRequestOption(provider: AiProvider.openAI, modelName: 'gpt-4o-mini'),
        AiRequestOption(
          provider: AiProvider.groq,
          modelName: 'qwen/qwen3.8-27b',
        ),
      ]),
      throwsA(
        isA<CustomApiException>().having(
          (e) => e.code,
          'code',
          'api_key_invalid',
        ),
      ),
    );
    expect(requests, 1);
    service.close();
  });

  test('Claude 이미지 block과 잘린 응답의 완료 사유를 검사한다', () async {
    final service = PhotoWordAiService(
      FixtureKeys(),
      client: MockClient((r) async {
        final body = jsonDecode(r.body) as Map;
        expect(
          body['messages'][0]['content'][0]['source']['media_type'],
          'image/jpeg',
        );
        return http.Response(
          jsonEncode({
            'stop_reason': 'max_tokens',
            'content': [
              {'type': 'text', 'text': extraction},
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    await expectLater(
      service.extract(Uint8List(1), const [
        AiRequestOption(
          provider: AiProvider.anthropic,
          modelName: 'claude-sonnet-4-5',
        ),
      ]),
      throwsA(
        isA<CustomApiException>().having(
          (e) => e.code,
          'code',
          'model_response_invalid',
        ),
      ),
    );
    service.close();
  });

  test('응답 envelope가 비어 있어도 안전한 오류로 대체할 수 있다', () async {
    final service = PhotoWordAiService(
      FixtureKeys(),
      client: MockClient((r) async => http.Response('{"choices":[]}', 200)),
    );
    await expectLater(
      service.extract(Uint8List(1), const [
        AiRequestOption(provider: AiProvider.openAI, modelName: 'gpt-4o-mini'),
      ]),
      throwsA(
        isA<CustomApiException>().having(
          (e) => e.code,
          'code',
          'model_response_invalid',
        ),
      ),
    );
    service.close();
  });

  test('사용자가 중단하면 다음 업체로 사진을 전송하지 않는다', () async {
    var current = true;
    var requests = 0;
    final service = PhotoWordAiService(
      FixtureKeys(),
      client: MockClient((r) async {
        requests++;
        current = false;
        return http.Response('quota', 429);
      }),
    );
    await expectLater(
      service.extract(Uint8List(1), const [
        AiRequestOption(provider: AiProvider.openAI, modelName: 'gpt-4o-mini'),
        AiRequestOption(
          provider: AiProvider.groq,
          modelName: 'qwen/qwen3.8-27b',
        ),
      ], isCurrent: () => current),
      throwsA(
        isA<CustomApiException>().having(
          (e) => e.code,
          'code',
          'photo_cancelled',
        ),
      ),
    );
    expect(requests, 1);
    service.close();
  });
}
