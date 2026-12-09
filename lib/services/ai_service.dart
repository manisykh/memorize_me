// lib/services/ai_service.dart

import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:google_generative_ai/google_generative_ai.dart' as gemini;
import 'package:http/http.dart' as http;

import '../models/ai_quiz_model.dart';
import '../models/grammar_curriculum.dart';
import '../models/word_model.dart';
import '../providers/ai_settings_provider.dart';
import 'api_key_service.dart';
import 'ai_model_service.dart';
import 'ai_difficulty_profile.dart';
import 'ai_quiz_validator.dart';
import 'custom_api_exception.dart';

export 'custom_api_exception.dart';

class AiFallbackResult<T> {
  final T value;
  final AiRequestOption usedOption;
  final List<String> attempts;

  const AiFallbackResult({
    required this.value,
    required this.usedOption,
    required this.attempts,
  });
}

class AiWordReviewSuggestion {
  const AiWordReviewSuggestion({
    required this.index,
    required this.word,
    required this.meaning,
    required this.sentence,
    required this.translation,
  });

  final int index;
  final String word;
  final String meaning;
  final String sentence;
  final String translation;
}

class AiService {
  static const Duration _requestTimeout = Duration(seconds: 45);

  final ApiKeyService _apiKeyService;
  final AiModelService? modelService;
  final AiSettingsProvider? settings;
  final http.Client _client;
  AiService(
    this._apiKeyService, {
    this.modelService,
    this.settings,
    http.Client? client,
  }) : _client = client ?? http.Client();
  void close() => _client.close();

  Future<String?> generateExampleSentence(
    String word,
    String meaning,
    String modelName, {
    AiProvider provider = AiProvider.gemini,
    String? endpoint,
  }) async {
    final apiKey = await _apiKeyService.getApiKey(provider);
    if (apiKey == null || apiKey.isEmpty) {
      throw CustomApiException(
        'api_key_missing',
        '${provider.label} API 키가 등록되지 않았습니다.',
      );
    }
    final prompt = """
    Create a simple and natural example sentence using the English word "$word".
    The sentence MUST specifically reflect the provided Korean meaning: "$meaning".
    Respond with only the sentence itself, without any additional explanations or quotation marks.
    """;
    try {
      final responseText = await _sendPrompt(
        provider: provider,
        modelName: modelName,
        apiKey: apiKey,
        prompt: prompt,
        endpoint: endpoint,
      );
      return responseText?.trim().replaceAll('"', '');
    } on CustomApiException {
      rethrow;
    } on TimeoutException {
      throw CustomApiException('request_timeout', 'AI 요청 시간이 초과되었습니다.');
    } on Exception catch (e) {
      debugPrint('${provider.label} 예문 생성 오류: $e');
      throw CustomApiException('sentence_generation_failed', '예문 생성에 실패했습니다.');
    }
  }

  // ▼▼▼ [수정] 전체 메서드 수정
  Future<Map<String, Map<String, String>>> generateSentencesForWords(
    List<Word> words,
    AiProvider provider,
    String modelName,
    String? endpoint,
  ) async {
    final apiKey = await _apiKeyService.getApiKey(provider);
    if (apiKey == null || apiKey.isEmpty) {
      throw CustomApiException(
        'api_key_missing',
        '${provider.name} API 키가 등록되지 않았습니다.',
      );
    }
    final wordListJson = jsonEncode(
      words.map((w) => {'word': w.word, 'meaning': w.meaning}).toList(),
    );
    final prompt = """
    For each English word in the following JSON list, create one simple, natural example sentence and its KOREAN translation.
    Each sentence MUST specifically reflect the provided Korean "meaning".
    Respond with ONLY a valid JSON object where each key is the English word, and the value is another JSON object containing "sentence" and "translation".
    Word list: $wordListJson
    Example response format:
    {
      "mold": {
        "sentence": "The sculptor poured liquid metal into the mold.",
        "translation": "조각가는 녹은 금속을 주형에 부었습니다."
      },
      "lead": {
        "sentence": "She will lead the team to victory.",
        "translation": "그녀는 팀을 승리로 이끌 것입니다."
      }
    }
    """;
    try {
      final responseText =
          await _sendPrompt(
            provider: provider,
            modelName: modelName,
            apiKey: apiKey,
            prompt: prompt,
            endpoint: endpoint,
          ) ??
          '{}';
      final cleanedJson = _cleanModelText(responseText);
      return _parseSentenceMap(cleanedJson);
    } on CustomApiException {
      rethrow;
    } catch (e) {
      final mappedError = _mapUnexpectedAiError(e);
      if (mappedError.code != 'unknown_error') {
        throw mappedError;
      }
      throw CustomApiException(
        'model_response_invalid',
        'AI 예문 응답 형식이 올바르지 않습니다.',
      );
    }
  }

  Future<AiFallbackResult<Map<String, Map<String, String>>>>
  generateSentencesForWordsWithFallback(
    List<Word> words,
    List<AiRequestOption> options,
  ) async {
    return _runWithFallback<Map<String, Map<String, String>>>(
      options: options,
      run:
          (option) => generateSentencesForWords(
            words,
            option.provider,
            option.modelName,
            option.endpoint,
          ),
    );
  }

  Future<AiFallbackResult<List<AiWordReviewSuggestion>>>
  reviewWordMeaningsWithFallback(
    List<Word> words,
    List<AiRequestOption> options,
  ) {
    if (words.isEmpty || words.length > 20) {
      throw ArgumentError('뜻 검토는 한 번에 1~20개 단어를 선택해주세요.');
    }
    return _runWithFallback<List<AiWordReviewSuggestion>>(
      options: options,
      run: (option) => _reviewWordMeanings(words, option),
    );
  }

  Future<List<AiWordReviewSuggestion>> _reviewWordMeanings(
    List<Word> words,
    AiRequestOption option,
  ) async {
    final apiKey = await _apiKeyService.getApiKey(option.provider);
    if (apiKey == null || apiKey.isEmpty) {
      throw CustomApiException('api_key_missing', 'API 키가 등록되지 않았습니다.');
    }
    final input = [
      for (var index = 0; index < words.length; index++)
        {
          'index': index,
          'word': words[index].word,
          'meaning': words[index].meaning,
          'sentence': words[index].exampleSentence ?? '',
          'translation': words[index].exampleSentenceTranslation ?? '',
        },
    ];
    final prompt = '''
Review this English vocabulary data for a Korean learner. For each input item:
- Correct only clear spelling or wording mistakes in word, meaning, English sentence, or Korean translation. Keep the original when uncertain.
- The meaning may be Korean or English; preserve its language. If it is a placeholder or clearly incorrect, provide a concise accurate meaning.
- If an English sentence exists and its Korean translation is blank, supply a natural Korean translation faithful to the sentence.
- If the English sentence is blank, leave sentence and translation blank. Do not invent examples.
- Preserve the intended sense of the word in the meaning and sentence.
- Return exactly one item per input index, with no explanations or markdown.
Return a JSON object: {"items":[{"index":0,"word":"...","meaning":"...","sentence":"...","translation":"..."}]}.
Input: ${jsonEncode(input)}
''';
    try {
      final response = await _sendPrompt(
        provider: option.provider,
        modelName: option.modelName,
        apiKey: apiKey,
        prompt: prompt,
        endpoint: option.endpoint,
      );
      return parseWordReviewSuggestions(response ?? '', words);
    } on CustomApiException {
      rethrow;
    } catch (_) {
      throw CustomApiException(
        'model_response_invalid',
        'AI 뜻 검토 응답을 읽지 못했습니다.',
      );
    }
  }

  List<AiWordReviewSuggestion> parseWordReviewSuggestions(
    String response,
    List<Word> words,
  ) {
    try {
      final decoded = jsonDecode(_cleanModelText(response));
      if (decoded is! Map<String, dynamic> || decoded['items'] is! List) {
        throw CustomApiException(
          'model_response_invalid',
          'AI 뜻 검토 응답 형식이 올바르지 않습니다.',
        );
      }
      final suggestions = <AiWordReviewSuggestion>[];
      final seen = <int>{};
      for (final item in decoded['items'] as List) {
        if (item is! Map<String, dynamic>) continue;
        final index = item['index'];
        if (index is! int ||
            index < 0 ||
            index >= words.length ||
            seen.contains(index)) {
          continue;
        }
        final word = item['word']?.toString().trim() ?? '';
        final meaning = item['meaning']?.toString().trim() ?? '';
        final sentence = item['sentence']?.toString().trim() ?? '';
        final translation = item['translation']?.toString().trim() ?? '';
        if (word.isEmpty || meaning.isEmpty) continue;
        final hadSentence =
            words[index].exampleSentence?.trim().isNotEmpty ?? false;
        if (hadSentence != sentence.isNotEmpty) continue;
        if (sentence.isNotEmpty && translation.isEmpty) continue;
        seen.add(index);
        suggestions.add(
          AiWordReviewSuggestion(
            index: index,
            word: word,
            meaning: meaning,
            sentence: sentence,
            translation: translation,
          ),
        );
      }
      if (suggestions.isEmpty) {
        throw CustomApiException(
          'model_response_invalid',
          '검토할 수 있는 AI 응답이 없습니다.',
        );
      }
      return suggestions;
    } on CustomApiException {
      rethrow;
    } catch (_) {
      throw CustomApiException(
        'model_response_invalid',
        'AI 뜻 검토 응답을 읽지 못했습니다.',
      );
    }
  }

  Future<void> testConnection({
    required AiProvider provider,
    required String modelName,
    String? endpoint,
  }) async {
    final apiKey = await _apiKeyService.getApiKey(provider);
    if (apiKey == null || apiKey.isEmpty) {
      throw CustomApiException(
        'api_key_missing',
        '${provider.label} API 키가 등록되지 않았습니다.',
      );
    }
    final responseText = await _sendPrompt(
      provider: provider,
      modelName: modelName,
      apiKey: apiKey,
      endpoint: endpoint,
      prompt: 'Return exactly this JSON object and nothing else: {"ok":true}',
    );
    final cleaned = _cleanModelText(responseText ?? '');
    final decoded = jsonDecode(cleaned);
    if (decoded is! Map<String, dynamic> || decoded['ok'] != true) {
      throw CustomApiException(
        'model_response_invalid',
        'AI 연결 테스트 응답 형식이 올바르지 않습니다.',
      );
    }
  }

  Future<AiRequestOption> connect({
    required AiProvider provider,
    required String apiKey,
    required bool freeOnly,
    bool automatic = true,
    String modelName = '',
    String? endpoint,
  }) async {
    final models = modelService;
    if (models == null) throw StateError('모델 선택 서비스가 연결되지 않았습니다.');
    final result = await models.run<void>(
      provider: provider,
      key: apiKey,
      currentModel: modelName,
      endpoint: endpoint,
      automatic: automatic,
      freeOnly: freeOnly,
      connecting: true,
      request: (option) async {
        final response = await _sendPromptDirect(
          provider: provider,
          modelName: option.modelName,
          apiKey: apiKey,
          endpoint: endpoint,
          prompt:
              'Return exactly this JSON object and nothing else: {"ok":true}',
          maxOutputTokens: 512,
        );
        try {
          final decoded = jsonDecode(_cleanModelText(response ?? ''));
          if (decoded is Map && decoded['ok'] == true) return;
        } catch (_) {
          /* 연결된 모델의 응답 형식도 확인해야 학습 요청 실패를 줄일 수 있습니다. */
        }
        throw CustomApiException(
          'model_response_invalid',
          '연결 응답 형식을 확인하지 못했습니다.',
        );
      },
    );
    return result.option;
  }

  Future<AiQuizResponse?> _generateValidatedQuizWithRepair({
    required AiProvider provider,
    required String modelName,
    required String apiKey,
    required List<Word> selectedWords,
    required int questionCount,
    required String Function(List<Word> words, int count) buildPrompt,
    String? endpoint,
    Set<String>? allowedGrammarChapterIds,
    Set<String>? expectedTypes,
    AiDifficultyProfile? difficultyProfile,
    bool requireFormatDiversity = false,
    bool requireTypeDiversity = false,
    bool requireKoreanQuestions = false,
  }) async {
    Future<AiQuizResponse?> requestAndValidate(
      List<Word> words,
      int count, {
      required bool retryInvalidResponse,
    }) async {
      CustomApiException? lastValidationError;
      final maxAttempts = retryInvalidResponse ? 2 : 1;
      for (var attempt = 0; attempt < maxAttempts; attempt++) {
        final responseText = await _sendPrompt(
          provider: provider,
          modelName: modelName,
          apiKey: apiKey,
          prompt: buildPrompt(words, count),
          endpoint: endpoint,
        );
        if (responseText == null) return null;
        try {
          return _parseAndValidateQuizResponse(
            responseText,
            expectedAnswerableCount: count,
            allowedTargetWords: words.map((word) => word.word),
            allowedGrammarChapterIds: allowedGrammarChapterIds,
            expectedTypes: expectedTypes,
            difficultyProfile: difficultyProfile,
            requireFormatDiversity: requireFormatDiversity,
            requireTypeDiversity: requireTypeDiversity,
            requireKoreanQuestions: requireKoreanQuestions,
          );
        } on CustomApiException catch (error) {
          if (error.code != 'model_response_invalid' ||
              attempt == maxAttempts - 1) {
            rethrow;
          }
          lastValidationError = error;
        }
      }
      if (lastValidationError != null) throw lastValidationError;
      return null;
    }

    final initial = await requestAndValidate(
      selectedWords,
      questionCount,
      retryInvalidResponse: true,
    );
    if (initial == null) return null;

    final missingCount = questionCount - initial.answerableQuestionCount;
    if (missingCount <= 0) return initial;

    final usedTargets = <String>{
      for (final question in initial.questions)
        if (question.type == 'reading_section')
          ...?question.questions?.map(
            (question) => question.targetWord.trim().toLowerCase(),
          )
        else if (question.targetWord != null)
          question.targetWord!.trim().toLowerCase(),
    };
    final unusedWords =
        selectedWords
            .where(
              (word) => !usedTargets.contains(word.word.trim().toLowerCase()),
            )
            .toList();
    final repairWords = unusedWords.isNotEmpty ? unusedWords : selectedWords;

    try {
      final repair = await requestAndValidate(
        repairWords,
        missingCount,
        retryInvalidResponse: false,
      );
      if (repair == null || repair.questions.isEmpty) return initial;
      final merged = AiQuizResponse(
        questions: [...initial.questions, ...repair.questions],
      );
      final validatedMerged = _sanitizeAndValidateQuizResponse(
        merged,
        expectedAnswerableCount:
            initial.answerableQuestionCount + repair.answerableQuestionCount,
        allowedTargetWords: selectedWords.map((word) => word.word),
        allowedGrammarChapterIds: allowedGrammarChapterIds,
        expectedTypes: expectedTypes,
        difficultyProfile: difficultyProfile,
        requireFormatDiversity: requireFormatDiversity,
        requireTypeDiversity: requireTypeDiversity,
        requireKoreanQuestions: requireKoreanQuestions,
      );
      final isComplete =
          validatedMerged.answerableQuestionCount >= questionCount;
      return AiQuizResponse(
        questions: validatedMerged.questions,
        requestedQuestionCount: questionCount,
        droppedDuplicateCount:
            isComplete
                ? 0
                : initial.droppedDuplicateCount +
                    repair.droppedDuplicateCount +
                    validatedMerged.droppedDuplicateCount,
        droppedInvalidCount:
            isComplete
                ? 0
                : initial.droppedInvalidCount + repair.droppedInvalidCount,
        difficultyMismatchCount: validatedMerged.difficultyMismatchCount,
      );
    } catch (_) {
      // Keep the valid first-pass questions even when the repair request or
      // its validation fails. A partial quiz is better than discarding every
      // question that already passed validation.
      return initial;
    }
  }

  Future<AiQuizResponse?> generateGrammarQuiz({
    required AiProvider provider,
    required String modelName,
    required GrammarCategory category,
    required List<GrammarChapter> chapters,
    required int questionCount,
    required String difficulty,
    required bool includeExplanation,
    required String questionLanguage,
    required List<Word> selectedWords,
    String? endpoint,
  }) async {
    final profile = AiDifficultyProfiles.fromLabel(difficulty);
    if (profile.level < category.minDifficulty ||
        profile.level > category.maxDifficulty) {
      throw CustomApiException(
        'invalid_grammar_difficulty',
        '선택한 문법 레벨에 맞는 난이도를 선택해주세요.',
      );
    }
    final apiKey = await _apiKeyService.getApiKey(provider);
    if (apiKey == null || apiKey.isEmpty) {
      throw CustomApiException(
        'api_key_missing',
        '${provider.name} API 키가 등록되지 않았습니다.',
      );
    }
    try {
      return _generateValidatedQuizWithRepair(
        provider: provider,
        modelName: modelName,
        apiKey: apiKey,
        selectedWords: selectedWords,
        questionCount: questionCount,
        buildPrompt:
            (words, count) => _buildGrammarPrompt(
              category,
              chapters,
              count,
              difficulty,
              includeExplanation,
              questionLanguage,
              words,
            ),
        endpoint: endpoint,
        allowedGrammarChapterIds: {
          for (var index = 0; index < chapters.length; index++)
            'ch${index + 1}',
        },
        expectedTypes: const {'grammar'},
        difficultyProfile: AiDifficultyProfiles.fromLabel(difficulty),
        requireFormatDiversity: true,
        requireKoreanQuestions: _isKoreanLanguage(questionLanguage),
      );
    } on CustomApiException {
      rethrow;
    } on Exception catch (e) {
      throw _mapUnexpectedAiError(e);
    }
  }

  Future<AiFallbackResult<AiQuizResponse?>> generateGrammarQuizWithFallback({
    required List<AiRequestOption> options,
    required GrammarCategory category,
    required List<GrammarChapter> chapters,
    required int questionCount,
    required String difficulty,
    required bool includeExplanation,
    required String questionLanguage,
    required List<Word> selectedWords,
  }) async {
    return _runWithFallback<AiQuizResponse?>(
      options: options,
      run:
          (option) => generateGrammarQuiz(
            provider: option.provider,
            modelName: option.modelName,
            category: category,
            chapters: chapters,
            questionCount: questionCount,
            difficulty: difficulty,
            includeExplanation: includeExplanation,
            questionLanguage: questionLanguage,
            selectedWords: selectedWords,
            endpoint: option.endpoint,
          ),
    );
  }

  Future<AiQuizResponse?> generateQuiz({
    required AiProvider provider,
    required String modelName,
    required List<Word> selectedWords,
    required String quizType,
    required String difficulty,
    required int questionCount,
    required bool includeExplanation,
    required String questionLanguage,
    String? endpoint,
  }) async {
    final apiKey = await _apiKeyService.getApiKey(provider);
    if (apiKey == null || apiKey.isEmpty) {
      throw CustomApiException(
        'api_key_missing',
        '${provider.name} API 키가 등록되지 않았습니다.',
      );
    }
    try {
      return _generateValidatedQuizWithRepair(
        provider: provider,
        modelName: modelName,
        apiKey: apiKey,
        selectedWords: selectedWords,
        questionCount: questionCount,
        buildPrompt:
            (words, count) => _buildImprovedPrompt(
              words,
              quizType,
              difficulty,
              count,
              includeExplanation,
              questionLanguage,
            ),
        endpoint: endpoint,
        expectedTypes:
            _canonicalQuizType(quizType) == 'mixed'
                ? null
                : {_canonicalQuizType(quizType)},
        difficultyProfile: AiDifficultyProfiles.fromLabel(difficulty),
        requireFormatDiversity: true,
        requireTypeDiversity: _canonicalQuizType(quizType) == 'mixed',
        requireKoreanQuestions: _isKoreanLanguage(questionLanguage),
      );
    } on CustomApiException {
      rethrow;
    } on Exception catch (e) {
      if (e.toString().contains('overloaded') || e.toString().contains('503')) {
        throw CustomApiException(
          'server_overloaded',
          'AI 서버가 현재 바쁩니다. 잠시 후 다시 시도해주세요.',
        );
      } else if (e.toString().contains('quota') ||
          e.toString().contains('429')) {
        throw CustomApiException('quota_exceeded', 'API 사용량 한도를 초과했습니다.');
      } else if (e.toString().contains('TimeoutException')) {
        throw CustomApiException('request_timeout', 'AI 요청 시간이 초과되었습니다.');
      } else if (e.toString().contains('SocketException')) {
        throw CustomApiException('network_error', '네트워크 연결을 확인해주세요.');
      } else {
        throw _mapUnexpectedAiError(e);
      }
    }
  }

  Future<AiFallbackResult<AiQuizResponse?>> generateQuizWithFallback({
    required List<AiRequestOption> options,
    required List<Word> selectedWords,
    required String quizType,
    required String difficulty,
    required int questionCount,
    required bool includeExplanation,
    required String questionLanguage,
  }) async {
    return _runWithFallback<AiQuizResponse?>(
      options: options,
      run:
          (option) => generateQuiz(
            provider: option.provider,
            modelName: option.modelName,
            selectedWords: selectedWords,
            quizType: quizType,
            difficulty: difficulty,
            questionCount: questionCount,
            includeExplanation: includeExplanation,
            questionLanguage: questionLanguage,
            endpoint: option.endpoint,
          ),
    );
  }

  Future<AiFallbackResult<T>> _runWithFallback<T>({
    required List<AiRequestOption> options,
    required Future<T> Function(AiRequestOption option) run,
  }) async {
    if (options.isEmpty) {
      throw CustomApiException('api_key_missing', '사용 가능한 AI 제공자가 없습니다.');
    }

    final attempts = <String>[];
    CustomApiException? lastFallbackError;

    for (final option in options) {
      final apiKey = await _apiKeyService.getApiKey(option.provider);
      if (apiKey == null || apiKey.isEmpty) {
        attempts.add('${option.provider.shortLabel}: API 키 없음');
        continue;
      }
      if (option.provider == AiProvider.customOpenAI &&
          (option.endpoint == null || option.endpoint!.isEmpty)) {
        attempts.add('${option.provider.shortLabel}: 엔드포인트 없음');
        continue;
      }

      try {
        final value = await run(option);
        return AiFallbackResult<T>(
          value: value,
          usedOption: AiRequestOption(
            provider: option.provider,
            modelName:
                settings?.selectedModelFor(option.provider) ?? option.modelName,
            endpoint: option.endpoint,
          ),
          attempts: [...attempts, '${option.provider.shortLabel}: 성공'],
        );
      } on CustomApiException catch (e) {
        attempts.add('${option.provider.shortLabel}: ${e.message}');
        if (_isFallbackCandidate(e)) {
          lastFallbackError = e;
          continue;
        }
        rethrow;
      }
    }

    if (lastFallbackError != null) {
      // Content-shape failures are not API configuration failures. Preserve the
      // real reason so the UI can offer regeneration without opening settings.
      if (lastFallbackError.code == 'model_response_invalid') {
        throw lastFallbackError;
      }
      throw CustomApiException(
        'fallback_exhausted',
        '등록된 AI 제공자를 모두 시도했지만 실패했습니다.\n${attempts.join('\n')}',
      );
    }
    throw CustomApiException(
      'api_key_missing',
      '사용 가능한 API 키가 없습니다. AI 설정에서 API 키를 등록해주세요.',
    );
  }

  bool _isFallbackCandidate(CustomApiException error) {
    return {
      'quota_exceeded',
      'server_overloaded',
      'request_timeout',
      'network_error',
      'openai_request_failed',
      'anthropic_request_failed',
      'model_response_invalid',
      'model_request_failed',
      'model_unavailable',
      'model_selection_empty',
    }.contains(error.code);
  }

  Future<String?> _sendPrompt({
    required AiProvider provider,
    required String modelName,
    required String apiKey,
    required String prompt,
    String? endpoint,
  }) async {
    final models = modelService;
    final config = settings;
    if (models == null || config == null) {
      return _sendPromptDirect(
        provider: provider,
        modelName: modelName,
        apiKey: apiKey,
        prompt: prompt,
        endpoint: endpoint,
      );
    }
    await config.loadSettings();
    final result = await models.run<String?>(
      provider: provider,
      key: apiKey,
      currentModel: config.selectedModelFor(provider),
      endpoint: endpoint,
      automatic: config.usesAutomaticModel(provider),
      freeOnly: config.wasAddedFromFreeSetup(provider),
      request:
          (option) => _sendPromptDirect(
            provider: provider,
            modelName: option.modelName,
            apiKey: apiKey,
            prompt: prompt,
            endpoint: endpoint,
          ),
    );
    await config.recordResolvedModel(provider, result.option.modelName);
    return result.value;
  }

  Future<String?> _sendPromptDirect({
    required AiProvider provider,
    required String modelName,
    required String apiKey,
    required String prompt,
    String? endpoint,
    int? maxOutputTokens,
  }) async {
    switch (provider) {
      case AiProvider.gemini:
        try {
          final model = gemini.GenerativeModel(
            model: modelName,
            apiKey: apiKey,
            httpClient: _client,
            generationConfig:
                maxOutputTokens == null
                    ? null
                    : gemini.GenerationConfig(maxOutputTokens: maxOutputTokens),
          );
          final response = await model
              .generateContent([gemini.Content.text(prompt)])
              .timeout(_requestTimeout);
          return response.text;
        } on gemini.InvalidApiKey {
          throw CustomApiException('api_key_invalid', 'Gemini API 키를 확인해주세요.');
        } on gemini.GenerativeAIException catch (e) {
          if (AiModelService.isUnavailableResponse(404, e.message)) {
            throw CustomApiException(
              'model_unavailable',
              '이 Gemini 모델은 더 이상 사용할 수 없습니다.',
            );
          }
          final message = e.message.toLowerCase();
          if (message.contains('quota') ||
              message.contains('resource_exhausted')) {
            throw CustomApiException('quota_exceeded', 'API 사용량 한도를 초과했습니다.');
          }
          rethrow;
        }
      case AiProvider.anthropic:
        return _sendAnthropicPrompt(
          modelName: modelName,
          apiKey: apiKey,
          prompt: prompt,
          maxOutputTokens: maxOutputTokens,
        );
      case AiProvider.openAI:
      case AiProvider.groq:
      case AiProvider.openRouter:
      case AiProvider.mistral:
      case AiProvider.deepSeek:
      case AiProvider.xAI:
      case AiProvider.perplexity:
      case AiProvider.together:
      case AiProvider.fireworks:
      case AiProvider.customOpenAI:
      case AiProvider.zAi:
      case AiProvider.nvidiaNim:
      case AiProvider.huggingFace:
      case AiProvider.cerebras:
      case AiProvider.siliconFlow:
      case AiProvider.cohere:
        return _sendOpenAiCompatiblePrompt(
          provider: provider,
          modelName: modelName,
          apiKey: apiKey,
          prompt: prompt,
          endpoint: endpoint,
          maxOutputTokens: maxOutputTokens,
        );
    }
  }

  Future<String?> _sendOpenAiCompatiblePrompt({
    required AiProvider provider,
    required String modelName,
    required String apiKey,
    required String prompt,
    String? endpoint,
    int? maxOutputTokens,
  }) async {
    final resolvedEndpoint =
        provider == AiProvider.customOpenAI
            ? endpoint?.trim()
            : provider.chatCompletionsEndpoint;
    if (resolvedEndpoint == null || resolvedEndpoint.isEmpty) {
      throw CustomApiException(
        'endpoint_missing',
        '${provider.label} 엔드포인트를 입력해주세요.',
      );
    }

    final response = await _client
        .post(
          Uri.parse(resolvedEndpoint),
          headers: {
            'Authorization': 'Bearer $apiKey',
            'Content-Type': 'application/json',
          },
          body: jsonEncode({
            'model': modelName,
            'messages': [
              {
                'role': 'system',
                'content':
                    'Return only valid JSON. Do not wrap the response in markdown.',
              },
              {'role': 'user', 'content': prompt},
            ],
            // 최신 OpenAI 추론 모델은 temperature 지정을 지원하지 않을 수 있습니다.
            if (provider != AiProvider.openAI) 'temperature': 0.7,
            if (maxOutputTokens != null)
              provider == AiProvider.openAI
                      ? 'max_completion_tokens'
                      : 'max_tokens':
                  maxOutputTokens,
          }),
        )
        .timeout(_requestTimeout);

    if (response.statusCode < 200 || response.statusCode >= 300) {
      final body = utf8.decode(response.bodyBytes);
      if (AiModelService.isUnavailableResponse(response.statusCode, body)) {
        throw CustomApiException(
          'model_unavailable',
          '${provider.shortLabel}의 선택 모델을 사용할 수 없습니다.',
        );
      }
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw CustomApiException(
          'api_key_invalid',
          '${provider.label} API 키를 확인해주세요.',
        );
      }
      if (response.statusCode == 429) {
        throw CustomApiException('quota_exceeded', 'API 사용량 한도를 초과했습니다.');
      }
      if (response.statusCode == 503 || response.statusCode == 529) {
        throw CustomApiException(
          'server_overloaded',
          '${provider.label} 서버가 현재 바쁩니다.',
        );
      }
      throw CustomApiException(
        'openai_request_failed',
        '${provider.label} 요청에 실패했습니다. ($body)',
      );
    }

    final decoded =
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    final choices = decoded['choices'] as List<dynamic>?;
    if (choices == null || choices.isEmpty) return null;
    final message = choices.first['message'] as Map<String, dynamic>?;
    return message?['content']?.toString();
  }

  Future<String?> _sendAnthropicPrompt({
    required String modelName,
    required String apiKey,
    required String prompt,
    int? maxOutputTokens,
  }) async {
    final response = await _client
        .post(
          Uri.parse('https://api.anthropic.com/v1/messages'),
          headers: {
            'x-api-key': apiKey,
            'anthropic-version': '2023-06-01',
            'Content-Type': 'application/json',
          },
          body: jsonEncode({
            'model': modelName,
            'max_tokens': maxOutputTokens ?? 4096,
            'temperature': 0.7,
            'system':
                'Return only valid JSON. Do not wrap the response in markdown.',
            'messages': [
              {'role': 'user', 'content': prompt},
            ],
          }),
        )
        .timeout(_requestTimeout);

    if (response.statusCode < 200 || response.statusCode >= 300) {
      final body = utf8.decode(response.bodyBytes);
      if (AiModelService.isUnavailableResponse(response.statusCode, body)) {
        throw CustomApiException(
          'model_unavailable',
          '선택한 Claude 모델을 사용할 수 없습니다.',
        );
      }
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw CustomApiException('api_key_invalid', 'Anthropic API 키를 확인해주세요.');
      }
      if (response.statusCode == 429) {
        throw CustomApiException('quota_exceeded', 'API 사용량 한도를 초과했습니다.');
      }
      if (response.statusCode == 503 || response.statusCode == 529) {
        throw CustomApiException('server_overloaded', 'Anthropic 서버가 현재 바쁩니다.');
      }
      throw CustomApiException(
        'anthropic_request_failed',
        'Anthropic 요청에 실패했습니다. ($body)',
      );
    }

    final decoded =
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    final content = decoded['content'] as List<dynamic>?;
    if (content == null || content.isEmpty) return null;
    final firstText = content.firstWhere(
      (item) => item is Map<String, dynamic> && item['type'] == 'text',
      orElse: () => null,
    );
    if (firstText is Map<String, dynamic>) {
      return firstText['text']?.toString();
    }
    return null;
  }

  Map<String, Map<String, String>> _parseSentenceMap(String cleanedJson) {
    final decoded = jsonDecode(cleanedJson);
    if (decoded is! Map<String, dynamic> || decoded.isEmpty) {
      throw CustomApiException('model_response_invalid', 'AI 예문 응답이 비어 있습니다.');
    }

    final result = <String, Map<String, String>>{};
    for (final entry in decoded.entries) {
      final value = entry.value;
      if (value is! Map<String, dynamic>) continue;
      final sentence = value['sentence']?.toString().trim() ?? '';
      final translation = value['translation']?.toString().trim() ?? '';
      if (entry.key.trim().isEmpty || sentence.isEmpty || translation.isEmpty) {
        continue;
      }
      result[entry.key] = {'sentence': sentence, 'translation': translation};
    }

    if (result.isEmpty) {
      throw CustomApiException('model_response_invalid', '저장할 수 있는 예문이 없습니다.');
    }
    return result;
  }

  AiQuizResponse _parseAndValidateQuizResponse(
    String responseText, {
    int? expectedAnswerableCount,
    Iterable<String>? allowedTargetWords,
    Set<String>? allowedGrammarChapterIds,
    Set<String>? expectedTypes,
    AiDifficultyProfile? difficultyProfile,
    bool requireFormatDiversity = false,
    bool requireTypeDiversity = false,
    bool requireKoreanQuestions = false,
  }) {
    try {
      final response = AiQuizResponse.parse(_cleanModelText(responseText));
      return _sanitizeAndValidateQuizResponse(
        response,
        expectedAnswerableCount: expectedAnswerableCount,
        allowedTargetWords: allowedTargetWords,
        allowedGrammarChapterIds: allowedGrammarChapterIds,
        expectedTypes: expectedTypes,
        difficultyProfile: difficultyProfile,
        requireFormatDiversity: requireFormatDiversity,
        requireTypeDiversity: requireTypeDiversity,
        requireKoreanQuestions: requireKoreanQuestions,
      );
    } on CustomApiException {
      rethrow;
    } catch (e) {
      throw CustomApiException(
        'model_response_invalid',
        'AI 퀴즈 응답 형식이 올바르지 않습니다.',
      );
    }
  }

  AiQuizResponse _sanitizeAndValidateQuizResponse(
    AiQuizResponse response, {
    int? expectedAnswerableCount,
    Iterable<String>? allowedTargetWords,
    Set<String>? allowedGrammarChapterIds,
    Set<String>? expectedTypes,
    AiDifficultyProfile? difficultyProfile,
    bool requireFormatDiversity = false,
    bool requireTypeDiversity = false,
    bool requireKoreanQuestions = false,
  }) {
    return AiQuizValidator.sanitize(
      response,
      expectedAnswerableCount: expectedAnswerableCount,
      allowedTargetWords: allowedTargetWords,
      allowedGrammarChapterIds: allowedGrammarChapterIds,
      expectedTypes: expectedTypes,
      difficultyProfile: difficultyProfile,
      requireFormatDiversity: requireFormatDiversity,
      requireTypeDiversity: requireTypeDiversity,
      requireKoreanQuestions: requireKoreanQuestions,
    );
  }

  CustomApiException _mapUnexpectedAiError(Object error) {
    final text = error.toString();
    final lowerText = text.toLowerCase();
    if (lowerText.contains('model') ||
        lowerText.contains('not found') ||
        lowerText.contains('invalid_argument') ||
        lowerText.contains('invalid argument') ||
        lowerText.contains('404')) {
      return CustomApiException(
        'model_request_failed',
        '선택한 모델로 요청할 수 없습니다. AI 설정에서 다른 모델을 선택해주세요.',
      );
    }
    if (lowerText.contains('timeout')) {
      return CustomApiException('request_timeout', 'AI 요청 시간이 초과되었습니다.');
    }
    if (lowerText.contains('socket') || lowerText.contains('network')) {
      return CustomApiException('network_error', '네트워크 연결을 확인해주세요.');
    }
    return CustomApiException('unknown_error', '알 수 없는 오류가 발생했습니다: $text');
  }

  String _cleanModelText(String text) {
    final cleaned =
        text
            .replaceAll(RegExp(r'```(?:json)?|```'), '')
            .replaceAll('**', '')
            .trim();
    final start = cleaned.indexOf('{');
    final end = cleaned.lastIndexOf('}');
    if (start >= 0 && end > start) {
      return cleaned.substring(start, end + 1).trim();
    }
    return cleaned;
  }

  String _questionLanguageGuide(String questionLanguage) {
    final isKorean = _isKoreanLanguage(questionLanguage);
    if (isKorean) {
      return """
    - The language setting applies ONLY to the user-facing `question` field. Every `question` field MUST be written in Korean. This is mandatory, not optional.
    - Never use an English instruction such as "Choose the correct answer" when a natural Korean instruction can be used.
    - In reading sections, every sub-question MUST be Korean, but the passage, all `options`, and `answer` MUST stay in English.
    - In vocabulary and grammar questions, keep quoted English words, blanks, and English example sentences in English, but write the instruction around them in Korean.
    - Every string in `options` and the `answer` value MUST stay in English and MUST NOT contain Korean. Do not translate answer choices merely because the question instruction is Korean.
    - English learning material MUST stay in English: passages, sentence-completion sentences, target words, definitions, and sentence options.
    - When testing a Korean meaning, put that Korean meaning in the `question` field and provide English word choices. Never put translated Korean meanings in `options` or `answer`.
    - The explanation field, when present, MUST be in Korean.
    - Before returning JSON, verify both conditions: every `question` contains natural Korean instructional text, and no `options` or `answer` contains Korean characters.
    """;
    }
    return """
    - User-facing question instructions should be written in English.
    - English learning material MUST stay in English.
    - Korean meanings may be used only when the question explicitly asks for Korean meaning.
    - The explanation field, when present, MUST be in Korean.
    """;
  }

  bool _isKoreanLanguage(String questionLanguage) {
    final normalized = questionLanguage.trim().toLowerCase();
    return normalized.contains('korean') || normalized.contains('한국어');
  }

  String _canonicalQuizType(String quizType) {
    return switch (quizType) {
      '어휘' => 'vocabulary',
      '문법' => 'grammar',
      '독해' => 'reading_section',
      _ => 'mixed',
    };
  }

  List<Word> _wordsForPrompt(List<Word> words, int count) {
    var candidateLimit = count * 4;
    if (candidateLimit < 20) candidateLimit = 20;
    if (candidateLimit > 80) candidateLimit = 80;
    final shuffledWords = List<Word>.from(words)..shuffle(Random());
    return shuffledWords.take(candidateLimit).toList();
  }

  List<Map<String, Object>> _targetAssignments(
    List<Word> promptWords,
    int count,
  ) {
    if (promptWords.isEmpty) return const [];
    return List.generate(count, (index) {
      final word = promptWords[index % promptWords.length];
      return {
        'questionNumber': index + 1,
        'targetWord': word.word,
        'meaning': word.meaning,
      };
    });
  }

  String _buildGrammarPrompt(
    GrammarCategory category,
    List<GrammarChapter> chapters,
    int count,
    String difficulty,
    bool includeExplanation,
    String questionLanguage,
    List<Word> selectedWords,
  ) {
    final promptWords = _wordsForPrompt(selectedWords, count);
    final wordListJson = jsonEncode(
      promptWords
          .map((word) => {'word': word.word, 'meaning': word.meaning})
          .toList(),
    );
    final targetAssignmentsJson = jsonEncode(
      _targetAssignments(promptWords, count),
    );
    final chaptersJson = jsonEncode(
      chapters
          .asMap()
          .entries
          .map(
            (entry) => {
              'id': 'ch${entry.key + 1}',
              'group': entry.value.description,
              'chapter': entry.value.title,
              if (entry.value.details.isNotEmpty)
                'details': entry.value.details,
            },
          )
          .toList(),
    );
    final difficultyProfile = AiDifficultyProfiles.fromLabel(difficulty);
    final languageGuide = _questionLanguageGuide(questionLanguage);
    final explanationRule =
        includeExplanation
            ? 'Every answerable question MUST include a concise Korean explanation.'
            : 'Do not include explanation, or set explanation to an empty string.';

    return """
    You are an adaptive learning assistant creating English grammar quizzes.
    Your job is to create accurate, answerable English grammar questions for Korean learners.

    # Mission
    Create exactly `$count` answerable multiple-choice grammar questions. The selected chapters are the allowed topic pool, not a checklist that every question must cover.

    # Core Rules
    1. Scope: Each question MUST directly test one chapter from Selected Chapters JSON. Return that chapter's exact `id` as `chapterId`. Do not label an unrelated question with a selected chapter ID.
       When there are more chapters than questions, choose a suitable subset. Never force a question for every chapter.
    2. Wordbook anchor: Follow Target Assignments JSON in question order. Every question MUST use its assigned English word in the stem or options and declare the exact base word in `targetWord`.
       The `targetWord` field MUST exactly match the assigned candidate. In the actual sentence, the word may use a natural grammatical inflection (for example study/studied or aggravate/aggravated). Its use must agree with the supplied Korean meaning.
    3. Difficulty: Sentence length, vocabulary, reasoning, and distractor subtlety MUST match every part of the level guide below.
       Each question MUST contain a complete contextual English sentence of ${difficultyProfile.contextMinWords}–${difficultyProfile.contextMaxWords} words.
    4. Count: The response MUST contain exactly `$count` answerable questions.
    5. Options: Every question MUST have exactly 4 unique options.
    6. Answer: The `answer` value MUST exactly match one string from `options`.
    7. Explanation: $explanationRule
    8. JSON only: Return one valid JSON object. No markdown, no comments, no trailing commas.
    9. Language:
$languageGuide

    # Grammar Difficulty
    - Learner benchmark: ${difficultyProfile.audience}
    - Context sentence length: ${difficultyProfile.sentenceLength}
    - Syntax and vocabulary: ${difficultyProfile.languageGuide}
    - Reasoning and distractors: ${difficultyProfile.reasoningGuide}
    - The selected grammar chapter controls the tested rule; difficulty controls context and distractor subtlety. Do not add an unselected advanced grammar rule merely to make a question harder.

    # Quality Rules
    - Do NOT repeat the same question stem, sentence, answer, or option set.
    - Set `questionFormat` to exactly one allowed format name below.
    - For 4–7 questions use at least 2 different questionFormat values; for 8 or more use at least 3.
    - Do not use the same questionFormat more than twice consecutively.
    - When several suitable chapter groups are available, vary them across questions. Answerability and scope accuracy take priority over even distribution.
    - Each distractor MUST be plausible and test the same grammar point as the correct answer.
    - Distractors should be common learner mistakes: tense mismatch, agreement error, wrong preposition, wrong word order, wrong infinitive/gerund, or incorrect clause connector.
    - Do NOT use silly distractors, obviously unrelated choices, "all of the above", "none of the above", or true/false style choices.
    - Randomize the correct answer position. Do not always place the answer in the same option slot.
    - For "choose the incorrect sentence" questions, make exactly one option incorrect and make the other three clearly grammatical.
    - For "choose the correct sentence" questions, make exactly one option correct and make the other three contain realistic grammar errors.
    - Avoid testing two unrelated grammar rules in the same question.

    # Quiz Configuration
    - **Target Level:** ${category.title}
    - **Target Difficulty:** ${difficultyProfile.level}단계 ${difficultyProfile.label}
    - **Question Count:** $count
    - **Question Language:** $questionLanguage
    - **Selected Chapters JSON:** $chaptersJson
    - **Vocabulary Candidates JSON:** $wordListJson
    - **Target Assignments JSON:** $targetAssignmentsJson

    # Allowed Question Formats
    - `fill_blank`: fill in a grammatically necessary blank. The `question` MUST contain exactly one literal `______` placeholder.
      Never reveal the answer in the stem as `[answer]`, `(answer)`, `{answer}`, `【answer】`, a hint, or an annotation. The correct token may appear only in `options` and `answer`.
    - `correct_sentence`: choose the only grammatically correct sentence.
    - `incorrect_sentence`: choose the only grammatically incorrect sentence.
    - `error_correction`: choose the best correction of a marked error.
    - `sentence_transformation`: choose an equivalent sentence using a different structure.

    # Required JSON Schema
    {
      "questions": [
        {
          "type": "grammar",
          "questionFormat": "fill_blank",
          "chapterId": "ch1",
          "targetWord": "an exact candidate word",
          "question": "...",
          "options": ["...", "...", "...", "..."],
          "answer": "...",
          "explanation": "..."
        }
      ]
    }
    """;
  }

  String _buildImprovedPrompt(
    List<Word> words,
    String quizType,
    String difficulty,
    int count,
    bool includeExplanation,
    String questionLanguage,
  ) {
    final promptWords = _wordsForPrompt(words, count);
    final omittedWordCount = words.length - promptWords.length;
    final wordListJson = jsonEncode(
      promptWords
          .map(
            (w) => {
              'word': w.word,
              'meaning': w.meaning,
              if (w.exampleSentence != null &&
                  w.exampleSentence!.trim().isNotEmpty)
                'exampleSentence': w.exampleSentence,
            },
          )
          .toList(),
    );
    final targetAssignmentsJson = jsonEncode(
      _targetAssignments(promptWords, count),
    );

    final difficultyProfile = AiDifficultyProfiles.fromLabel(difficulty);
    final canonicalType = _canonicalQuizType(quizType);
    final languageGuide = _questionLanguageGuide(questionLanguage);
    final explanationRule =
        includeExplanation
            ? 'Every answerable question MUST include a concise Korean explanation.'
            : 'Do not include explanation, or set explanation to an empty string.';
    final candidateNote =
        omittedWordCount > 0
            ? 'The user selected ${words.length} words. To keep the prompt reliable, this request includes ${promptWords.length} shuffled candidate words. Build the quiz from these candidates.'
            : 'Build the quiz from the provided candidate words.';

    const vocabularyInstructions = """
  Vocabulary questions:
  - Use type exactly "vocabulary".
  - Set questionFormat to one of: `sentence_completion`, `meaning_in_context`, `definition_match`, `synonym`, `antonym`, `collocation`.
  - Prefer the selected English words as the correct answers.
  - Good formats: sentence completion, definition matching, Korean meaning matching, synonym/antonym.
  - If using sentence completion, the sentence must contain exactly one blank: "______".
  - Use each candidate word as a correct answer at most once unless the requested count exceeds the number of candidates.
  - The correct answer MUST reflect the provided Korean meaning, especially for polysemous words.
  - Distractors must be plausible words with a similar part of speech or semantic field, not random words.
  - Do not reuse the same sentence template or ask the same "meaning of this word" pattern repeatedly.
  """;

    const grammarInstructions = """
  Grammar questions:
  - Use type exactly "grammar".
  - Set questionFormat to one of: `fill_blank`, `correct_sentence`, `incorrect_sentence`, `error_correction`, `sentence_transformation`.
  - Test grammar through the declared targetWord while keeping the sentence natural.
  - Good formats: fill in the blank, sentence correction, choosing the grammatical sentence, choosing the incorrect sentence.
  - Do not repeat the same grammar pattern more than once unless the requested count is larger than the available patterns.
  - Distractors must represent realistic learner errors, not vocabulary misunderstandings.
  """;

    const readingInstructions = """
  Reading questions:
  - Use type exactly "reading_section".
  - Set each sub-question's questionFormat to one of: `main_idea`, `detail`, `inference`, `vocabulary_in_context`, `purpose_tone`, `rhetorical_function`, `sentence_insertion`, `summary`.
  - A reading_section counts by the number of sub-questions inside its `questions` list.
  - Passage length and complexity MUST match the complete 7-Level Difficulty Standard.
  - Every reading_section MUST contain a non-empty `questions` list.
  - Each sub-question MUST have exactly 4 unique options and an answer that exactly matches one option.
  - Do not create a passage that directly repeats the answer phrase from the correct option unless the question is explicit detail lookup.
  - Mix sub-question skills when possible: main idea, inference, detail, vocabulary in context, and sentence insertion.
  - Avoid more than 3 sub-questions per passage unless the requested count is high enough.
  """;

    String areaInstruction;
    String strictTypeConstraint = "";

    if (quizType != '종합') {
      strictTypeConstraint =
          "- Critical Rule: Generate ONLY `$canonicalType` question blocks.";
      if (quizType == '어휘') {
        areaInstruction = vocabularyInstructions;
      } else if (quizType == '독해') {
        areaInstruction = readingInstructions;
      } else if (quizType == '문법') {
        areaInstruction = grammarInstructions;
      } else {
        areaInstruction = 'Generate questions for the `$canonicalType` type.';
      }
    } else {
      areaInstruction = """
Generate a balanced mix from `vocabulary`, `grammar`, and `reading_section`. Listening is intentionally excluded from this generator.
$vocabularyInstructions
$grammarInstructions
$readingInstructions
""";
    }

    return """
    You are an adaptive learning assistant that creates English quizzes.
    Your job is to create accurate, answerable English vocabulary and grammar quizzes for Korean learners.

    # 1. MANDATORY RULES
    $strictTypeConstraint
    - Difficulty: Vocabulary, sentence structure, and passage length MUST match the Target Difficulty.
    - Vocabulary and grammar items MUST include a complete contextual English sentence of ${difficultyProfile.contextMinWords}–${difficultyProfile.contextMaxWords} words.
    - Every reading passage MUST contain ${difficultyProfile.passageMinWords}–${difficultyProfile.passageMaxWords} English words. Do not fall below the minimum.
    - Wordbook anchor: Follow Target Assignments JSON in answerable-question order. Every item MUST use its assigned English word and declare that exact base word in `targetWord`.
    - The `targetWord` field MUST exactly match the assignment; never invent, translate, or inflect the field value.
    - In the actual stem, options, passage, or sub-question, the assigned word may use a natural grammatical inflection (for example study/studied or aggravate/aggravated), and its use MUST match the supplied Korean meaning.
    - Count: Total answerable questions MUST be exactly `$count`. A reading_section with 3 sub-questions counts as 3.
    - Options: Every answerable question MUST have exactly 4 unique options.
    - Answer: The `answer` value MUST exactly match one string from `options`.
    - Explanation: $explanationRule
    - JSON only: Return one valid JSON object. No markdown, no comments, no trailing commas.
    - Language:
$languageGuide

    # 1-C. 7-LEVEL DIFFICULTY STANDARD
    ${difficultyProfile.toPromptGuide()}
    Lexile is a composition target, not a claimed official score. Apply it together with the audience, syntax, length, reasoning, and format requirements. Do not simulate difficulty by inserting rare words into otherwise easy questions.
    Sentence-length targets apply to prose and context sentences, not short option fragments. Stay within the ranges without padding or damaging naturalness.

    # 1-B. QUALITY RULES
    - Do NOT repeat the same question stem, sentence, answer, or set of options.
    - Every answerable item MUST declare an allowed `questionFormat`.
    - For 4–7 answerable questions use at least 2 different questionFormat values; for 8 or more use at least 3.
    - Do not repeat the same questionFormat more than twice consecutively. Rotate formats naturally within the requested area.
    - Use the provided candidate words broadly. Avoid using the same correct word twice unless unavoidable.
    - Correct answer positions must be varied across questions.
    - Distractors must be plausible and close enough to test knowledge, but only one option may be correct.
    - Do NOT use "all of the above", "none of the above", true/false choices, joke options, or obviously unrelated distractors.
    - Avoid questions that can be answered without understanding the target word, grammar point, or passage.
    - When using Korean meanings, keep them concise and aligned with the supplied word meanings.
    - If the requested type is not `종합`, every answerable question MUST use only the requested type.
    - For `종합`, use at least 2 top-level types for 4–7 questions and all 3 types (`vocabulary`, `grammar`, `reading_section`) for 8 or more.
    - Do NOT generate `listening` questions in this generator. Listening will be handled by a separate feature later.

    # 2. QUIZ CONFIGURATION
    - **Vocabulary Candidates JSON:** $wordListJson
    - **Target Assignments JSON:** $targetAssignmentsJson
    - **Candidate Note:** $candidateNote
    - **Target Difficulty:** ${difficultyProfile.level}단계 ${difficultyProfile.label}
    - **Requested Quiz Type:** $quizType
    - **Question Language:** $questionLanguage

    # 3. QUESTION AREA & TYPE INSTRUCTIONS
    $areaInstruction

    # 4. REQUIRED JSON RESPONSE FORMAT
    Use one of these shapes:
    {
      "questions": [
        {
          "type": "vocabulary",
          "questionFormat": "meaning_in_context",
          "targetWord": "an exact candidate word",
          "question": "...",
          "options": ["...", "...", "...", "..."],
          "answer": "...",
          "explanation": "..."
        },
        {
          "type": "grammar",
          "questionFormat": "fill_blank",
          "targetWord": "an exact candidate word",
          "question": "...",
          "options": ["...", "...", "...", "..."],
          "answer": "...",
          "explanation": "..."
        },
        {
          "type": "reading_section",
          "passage": "...",
          "questions": [
            {
              "questionFormat": "inference",
              "targetWord": "an exact candidate word used in this passage or sub-question",
              "question": "...",
              "options": ["...", "...", "...", "..."],
              "answer": "...",
              "explanation": "..."
            }
          ]
        }
      ]
    }

    FINAL CHECK:
    - Exactly `$count` answerable questions.
    - Every answerable question declares and actually uses a Vocabulary Candidate as `targetWord`.
    - Required context/passage word-count range is satisfied.
    - questionFormat diversity is satisfied.
    - Every answer exactly matches one option.
    - No duplicate question stems, no duplicate correct answers unless unavoidable, and no duplicate option sets.
    - Distractors are plausible, same-category alternatives.
    - The JSON can be parsed by a strict JSON parser.
  """;
  }
}
