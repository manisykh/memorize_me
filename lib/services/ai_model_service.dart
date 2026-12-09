import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/ai_provider_catalog.dart';
import '../models/photo_ai_capabilities.dart';
import '../providers/ai_settings_provider.dart';
import 'api_key_service.dart';
import 'custom_api_exception.dart';

enum AiModelAccess { free, freeTier, credit, paid, unknown }

class AiModelInfo {
  const AiModelInfo({
    required this.id,
    this.chat = true,
    this.photo = false,
    this.access = AiModelAccess.unknown,
    this.cost,
    this.priority = 100,
    this.stable = true,
  });
  final String id;
  final bool chat;
  final bool photo;
  final AiModelAccess access;
  final double? cost;
  final int priority;
  final bool stable;
  bool get freeEligible => {
    AiModelAccess.free,
    AiModelAccess.freeTier,
    AiModelAccess.credit,
  }.contains(access);
  String get costLabel => switch (access) {
    AiModelAccess.free => '무료 모델',
    AiModelAccess.freeTier => '무료 플랜 가능 · 계정 조건 확인',
    AiModelAccess.credit => '무료 크레딧 범위 · 잔액 확인',
    AiModelAccess.paid => '유료 API',
    AiModelAccess.unknown => '요금 확인 필요',
  };
}

class AiModelCatalog {
  const AiModelCatalog(
    this.models, {
    this.checkedAt,
    this.live = false,
    this.warning,
  });
  final List<AiModelInfo> models;
  final DateTime? checkedAt;
  final bool live;
  final String? warning;
}

class AiModelResult<T> {
  const AiModelResult(this.value, this.option);
  final T value;
  final AiRequestOption option;
}

/// 키는 업체로 직접 전송하고 캐시에는 일방향 지문만 남깁니다.
class AiModelService {
  AiModelService({
    http.Client? client,
    DateTime Function()? now,
    String Function()? providerCatalogJson,
    String Function()? policyJson,
  }) : client = client ?? http.Client(),
       now = now ?? DateTime.now,
       providerCatalogJson = providerCatalogJson ?? (() => ''),
       policyJson = policyJson ?? (() => '');
  final http.Client client;
  final DateTime Function() now;
  final String Function() providerCatalogJson;
  final String Function() policyJson;
  final Map<String, Future<AiModelCatalog>> _pending = {};
  void close() => client.close();

  List<AiModelInfo> fallback(AiProvider provider) {
    final entry = AiProviderCatalog.resolve(
      providerCatalogJson(),
    ).firstWhere((e) => e.provider == provider);
    return entry.models
        .map((id) => _describe(provider, {'id': id}))
        .where((m) => m.chat)
        .toList();
  }

  String _cacheKey(AiProvider provider, String key, String? endpoint) =>
      'ai_models_v1_${sha256.convert(utf8.encode('${provider.name}|${endpoint ?? ''}|$key'))}';

  Future<AiModelCatalog?> cached(
    AiProvider provider,
    String key, {
    String? endpoint,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_cacheKey(provider, key, endpoint));
    if (raw == null) return null;
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      return AiModelCatalog(
        (json['rows'] as List)
            .map(
              (m) => _describe(provider, Map<String, dynamic>.from(m as Map)),
            )
            .where((m) => m.id.isNotEmpty && m.chat)
            .toList(),
        checkedAt: DateTime.parse(json['at'] as String),
        live: true,
      );
    } catch (_) {
      return null;
    }
  }

  Future<AiModelCatalog> catalog(
    AiProvider provider,
    String key, {
    String? endpoint,
    bool refresh = false,
  }) async {
    final scope = _cacheKey(provider, key, endpoint);
    final old = await cached(provider, key, endpoint: endpoint);
    if (!refresh &&
        old?.checkedAt != null &&
        now().difference(old!.checkedAt!) < const Duration(hours: 24)) {
      return old;
    }
    if (_pending.containsKey(scope)) return _pending[scope]!;
    final task = _fetch(provider, key, endpoint, old);
    _pending[scope] = task;
    try {
      return await task;
    } finally {
      _pending.remove(scope);
    }
  }

  Future<AiModelCatalog> _fetch(
    AiProvider provider,
    String key,
    String? endpoint,
    AiModelCatalog? old,
  ) async {
    try {
      final base = _modelsUri(provider, endpoint);
      if (base == null) {
        return AiModelCatalog(
          fallback(provider),
          warning: '공식 목록 조회 미지원 · 검증된 후보를 표시합니다.',
        );
      }
      var uri = base;
      final visited = <String>{};
      final models = <String, AiModelInfo>{};
      final rawRows = <Map<String, dynamic>>[];
      while (visited.add(uri.toString())) {
        final request = http.Request('GET', uri)..followRedirects = false;
        request.headers.addAll(
          provider == AiProvider.gemini
              ? {'x-goog-api-key': key}
              : provider == AiProvider.anthropic
              ? {'x-api-key': key, 'anthropic-version': '2023-06-01'}
              : {'Authorization': 'Bearer $key'},
        );
        // 다른 서버로의 리다이렉트에 인증 헤더가 따라가지 않도록 직접 제한합니다.
        final response = await client
            .send(request)
            .then(http.Response.fromStream)
            .timeout(const Duration(seconds: 15));
        if (response.statusCode == 401 || response.statusCode == 403) {
          throw CustomApiException(
            'api_key_invalid',
            'API 키 또는 목록 조회 권한을 확인해주세요.',
          );
        }
        if (response.statusCode == 404 || response.statusCode == 405) {
          return old ??
              AiModelCatalog(
                fallback(provider),
                warning: '목록 조회 미지원 · 검증된 후보를 표시합니다.',
              );
        }
        if (response.statusCode == 429) {
          throw CustomApiException(
            'quota_exceeded',
            '모델 목록 조회 한도에 도달했습니다. 잠시 후 다시 시도해주세요.',
          );
        }
        if (response.statusCode != 200) throw const FormatException();
        final json =
            jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
        final rows = json['data'] ?? json['models'];
        if (rows is! List) throw const FormatException();
        for (final row in rows.whereType<Map>()) {
          final raw = Map<String, dynamic>.from(row);
          rawRows.add(raw);
          final model = _describe(provider, raw);
          if (model.id.isNotEmpty && model.chat) models[model.id] = model;
        }
        final token = json['nextPageToken'] ?? json['next_page_token'];
        if (token is String && token.isNotEmpty) {
          uri = base.replace(
            queryParameters: {
              ...base.queryParameters,
              provider == AiProvider.gemini ? 'pageToken' : 'page_token': token,
            },
          );
        } else if (provider == AiProvider.anthropic &&
            json['has_more'] == true &&
            json['last_id'] is String) {
          uri = base.replace(
            queryParameters: {
              ...base.queryParameters,
              'after_id': json['last_id'] as String,
            },
          );
        } else {
          break;
        }
      }
      final at = now();
      final result = AiModelCatalog(
        models.values.toList(),
        checkedAt: at,
        live: true,
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _cacheKey(provider, key, endpoint),
        jsonEncode({'at': at.toIso8601String(), 'rows': rawRows}),
      );
      return result;
    } on CustomApiException catch (e) {
      if (e.code == 'api_key_invalid' || e.code == 'quota_exceeded') rethrow;
      return AiModelCatalog(
        old?.models ?? fallback(provider),
        checkedAt: old?.checkedAt,
        live: old?.live ?? false,
        warning: e.message,
      );
    } catch (_) {
      return AiModelCatalog(
        old?.models ?? fallback(provider),
        checkedAt: old?.checkedAt,
        live: old?.live ?? false,
        warning: '목록을 갱신하지 못했습니다. 저장된 후보를 표시합니다.',
      );
    }
  }

  Uri? _modelsUri(AiProvider provider, String? endpoint) {
    final url = switch (provider) {
      AiProvider.gemini =>
        'https://generativelanguage.googleapis.com/v1beta/models?pageSize=1000',
      AiProvider.anthropic => 'https://api.anthropic.com/v1/models?limit=1000',
      AiProvider.cohere =>
        'https://api.cohere.com/v1/models?endpoint=chat&page_size=1000',
      AiProvider.perplexity || AiProvider.zAi => null,
      AiProvider.customOpenAI =>
        endpoint == null || !endpoint.endsWith('/chat/completions')
            ? null
            : endpoint.replaceFirst(RegExp(r'/chat/completions$'), '/models'),
      _ => provider.chatCompletionsEndpoint?.replaceFirst(
        RegExp(r'/chat/completions$'),
        '/models',
      ),
    };
    final uri = url == null ? null : Uri.tryParse(url);
    // 명시적으로 선택한 업체/서버 외의 주소에는 인증 키를 전달하지 않습니다.
    return uri?.scheme == 'https' &&
            uri!.host.isNotEmpty &&
            uri.userInfo.isEmpty
        ? uri
        : null;
  }

  AiModelInfo _describe(AiProvider provider, Map<String, dynamic> row) {
    final id = (row['id'] ?? row['name'] ?? '').toString().replaceFirst(
      RegExp(r'^models/'),
      '',
    );
    final lower = id.toLowerCase();
    final known = provider.modelPresets.contains(id);
    final methods = row['supportedGenerationMethods'];
    final caps = row['capabilities'];
    final architecture = row['architecture'];
    final endpoints = row['endpoints'];
    final modalities =
        architecture is Map ? architecture['input_modalities'] : null;
    final outputModalities =
        architecture is Map ? architecture['output_modalities'] : null;
    var chat =
        !RegExp(
          r'embed|rerank|whisper|tts|transcri|moderation|reward|guard|image-generation|gpt-image|dall-e|sora|realtime|deep-research|codex|live|audio|imagen|veo|nano-banana',
        ).hasMatch(lower);
    if (methods is List) chat = chat && methods.contains('generateContent');
    if (caps is Map && caps['completion_chat'] is bool) {
      chat = chat && caps['completion_chat'] == true;
    }
    if (endpoints is List) chat = chat && endpoints.contains('chat');
    if (outputModalities is List) {
      chat =
          chat &&
          outputModalities.contains('text') &&
          !outputModalities.any(
            (m) => m == 'image' || m == 'audio' || m == 'video',
          );
    }
    if (provider == AiProvider.gemini) {
      chat = chat && lower.startsWith('gemini-') && !lower.contains('image');
    }
    final photo =
        (caps is Map && caps['vision'] == true) ||
        (modalities is List && modalities.contains('image')) ||
        PhotoAiCapabilities.supports(
          AiRequestOption(provider: provider, modelName: id),
        );
    final pricing = row['pricing'];
    final input =
        pricing is Map ? double.tryParse('${pricing['prompt']}') : null;
    final output =
        pricing is Map ? double.tryParse('${pricing['completion']}') : null;
    var access = AiModelAccess.unknown;
    if (input != null && output != null) {
      access =
          input == 0 && output == 0 ? AiModelAccess.free : AiModelAccess.paid;
    }
    // 이름에 무료가 포함됐다는 이유로 판단하지 않고 확인된 후보만 허용합니다.
    if (access == AiModelAccess.unknown && known) {
      access = switch (provider) {
        AiProvider.groq ||
        AiProvider.cohere ||
        AiProvider.mistral => AiModelAccess.freeTier,
        AiProvider.huggingFace ||
        AiProvider.nvidiaNim ||
        AiProvider.cerebras => AiModelAccess.credit,
        AiProvider.zAi when {'glm-4.7-flash', 'glm-4.5-flash'}.contains(id) =>
          AiModelAccess.free,
        _ => AiModelAccess.unknown,
      };
    }
    if (access == AiModelAccess.unknown &&
        provider == AiProvider.gemini &&
        {
          'gemini-3.1-flash-lite',
          'gemini-2.5-flash',
          'gemini-2.5-flash-lite',
        }.contains(id)) {
      access = AiModelAccess.freeTier;
    }
    if (provider == AiProvider.openRouter &&
        (id.endsWith(':free') || id == 'openrouter/free') &&
        pricing == null) {
      access = AiModelAccess.free;
    }
    final light = RegExp(
      r'flash-lite|nano|mini|haiku|small|8b|7b|r7b',
    ).hasMatch(lower);
    return _applyPolicy(
      provider,
      AiModelInfo(
        id: id,
        chat: chat && row['active'] != false && row['is_deprecated'] != true,
        photo: photo,
        access: access,
        cost: input != null && output != null ? input + output * 3 : null,
        priority:
            light
                ? 10
                : known
                ? 30
                : 50,
        stable: !RegExp(r'preview|experimental|exp-|:beta').hasMatch(lower),
      ),
    );
  }

  AiModelInfo _applyPolicy(AiProvider provider, AiModelInfo model) {
    try {
      final json = jsonDecode(policyJson());
      final rows = json is Map ? json[provider.name] : null;
      if (rows is! List) return model;
      final policy =
          rows.whereType<Map>().where((p) => p['id'] == model.id).firstOrNull;
      if (policy == null) return model;
      final expires = DateTime.tryParse('${policy['expiresAt']}');
      if (policy.containsKey('expiresAt') && expires == null) return model;
      if (expires != null && !expires.isAfter(now())) return model;
      final configured =
          AiModelAccess.values
              .where((a) => a.name == policy['access'])
              .firstOrNull;
      // 업체가 명시한 유료 요금보다 원격 설정의 무료 표기를 우선하지 않습니다.
      return AiModelInfo(
        id: model.id,
        chat: model.chat && policy['disabled'] != true,
        photo: policy['photo'] as bool? ?? model.photo,
        access:
            model.access == AiModelAccess.paid
                ? model.access
                : configured ?? model.access,
        cost: model.cost,
        priority: (policy['priority'] as num?)?.toInt() ?? model.priority,
        stable: model.stable,
      );
    } catch (_) {
      return model;
    }
  }

  bool canTryPhotos(AiRequestOption option, AiSettingsProvider settings) =>
      PhotoAiCapabilities.supports(option) ||
      settings.photoModelFor(option.provider) != null ||
      // 자동 모드는 실제 사진을 전송하기 전에 업체 목록의 사진 지원 여부를 확인합니다.
      settings.usesAutomaticModel(option.provider);

  static bool isUnavailableResponse(int status, String body) {
    final text = body.toLowerCase();
    return {400, 403, 404, 410}.contains(status) &&
        (text.contains('model_not_found') ||
            text.contains('model_decommissioned') ||
            text.contains('model_not_available') ||
            text.contains('unsupported_model') ||
            (text.contains('model') &&
                RegExp(
                  r'not found|does not exist|decommissioned|retired|no longer|not supported|access to.*model|model.*access denied',
                ).hasMatch(text)));
  }

  Future<AiModelResult<T>> run<T>({
    required AiProvider provider,
    required String key,
    required String currentModel,
    String? endpoint,
    required bool automatic,
    required bool? freeOnly,
    bool photo = false,
    bool connecting = false,
    bool Function()? isCurrent,
    required Future<T> Function(AiRequestOption) request,
  }) async {
    void checkCurrent() {
      if (isCurrent != null && !isCurrent()) {
        throw CustomApiException('photo_cancelled', '요청을 중단했습니다.');
      }
    }

    checkCurrent();
    final currentBlocked =
        !_applyPolicy(provider, AiModelInfo(id: currentModel)).chat;
    if (!automatic && !photo && freeOnly != true) {
      if (currentBlocked) {
        throw CustomApiException(
          'model_unavailable',
          '사용 중단된 모델입니다. 고급 설정에서 모델을 변경해주세요.',
        );
      }
      final option = AiRequestOption(
        provider: provider,
        modelName: currentModel,
        endpoint: endpoint,
      );
      return AiModelResult(await request(option), option);
    }
    final tried = <String>{};
    CustomApiException? last;
    Future<AiModelResult<T>?> attempt(AiModelInfo model) async {
      checkCurrent();
      if (tried.length >= 3 || !tried.add(model.id)) return null;
      final option = AiRequestOption(
        provider: provider,
        modelName: model.id,
        endpoint: endpoint,
      );
      try {
        return AiModelResult(await request(option), option);
      } on CustomApiException catch (e) {
        // 일시적 한도/통신 오류로 모델을 폐기하거나 후보 전체를 호출하지 않습니다.
        if (e.code != 'model_unavailable' &&
            !(connecting && e.code == 'model_response_invalid')) {
          rethrow;
        }
        last = e;
        return null;
      }
    }

    // 기존 정상 연결은 목록 갱신 장애 때문에 사용하지 못하는 일이 없도록 먼저 시도합니다.
    if (!connecting &&
        !photo &&
        currentModel.isNotEmpty &&
        freeOnly != true &&
        !currentBlocked) {
      final result = await attempt(AiModelInfo(id: currentModel));
      if (result != null) return result;
    }
    List<AiModelInfo> eligible(AiModelCatalog listing) {
      var candidates =
          listing.models
              .where(
                (m) =>
                    m.chat &&
                    (!photo || m.photo) &&
                    (freeOnly != true || m.freeEligible) &&
                    (!automatic ||
                        m.stable ||
                        (!connecting && m.id == currentModel)),
              )
              .toList();
      if (!automatic || (freeOnly == null && !connecting)) {
        candidates = candidates.where((m) => m.id == currentModel).toList();
      }
      candidates.sort((a, b) {
        if (a.id == currentModel) return -1;
        if (b.id == currentModel) return 1;
        final priority = a.priority.compareTo(b.priority);
        if (priority != 0) return priority;
        final price = (a.cost ?? double.infinity).compareTo(
          b.cost ?? double.infinity,
        );
        return price != 0 ? price : a.id.compareTo(b.id);
      });
      return candidates.where((m) => !tried.contains(m.id)).toList();
    }

    var refreshed = last != null;
    var candidates = eligible(
      await catalog(provider, key, endpoint: endpoint, refresh: refreshed),
    );
    while (candidates.isNotEmpty && tried.length < 3) {
      final result = await attempt(candidates.removeAt(0));
      if (result != null) return result;
      if (!refreshed && automatic && last?.code == 'model_unavailable') {
        // 캐시 안의 모델이 중단된 경우 새 목록을 한 번만 받아 복구합니다.
        refreshed = true;
        candidates = eligible(
          await catalog(provider, key, endpoint: endpoint, refresh: true),
        );
      }
    }
    throw last ??
        CustomApiException(
          photo ? 'photo_model_missing' : 'model_selection_empty',
          freeOnly == null && !connecting
              ? 'AI 설정에서 무료 연결 또는 보유 키 연결을 확인해주세요.'
              : freeOnly == true
              ? '무료 사용 조건이 확인된 ${photo ? '사진 지원 ' : ''}모델이 없습니다. 고급 설정에서 목록을 새로고침해주세요.'
              : '연결 가능한 ${photo ? '사진 지원 ' : ''}모델이 없습니다. 고급 설정에서 모델을 확인해주세요.',
        );
  }
}
