import '../providers/ai_settings_provider.dart';
import '../services/api_key_service.dart';

/// 공급자 이름만으로 판단하면 텍스트 전용 모델에도 사진이 전송되므로 조합을 제한합니다.
class PhotoAiCapabilities {
  static const models = <AiProvider, Set<String>>{
    AiProvider.gemini: {
      'gemini-3.5-flash',
      'gemini-3.1-flash-lite',
      'gemini-3.1-pro-preview',
      'gemini-2.5-flash',
      'gemini-2.5-flash-lite',
      'gemini-2.5-pro',
    },
    AiProvider.openAI: {
      'gpt-4.1',
      'gpt-4.1-mini',
      'gpt-4.1-nano',
      'gpt-4o',
      'gpt-4o-mini',
      'gpt-4-turbo',
    },
    AiProvider.groq: {'qwen/qwen3.8-27b'},
    AiProvider.anthropic: {
      'claude-sonnet-4-5',
      'claude-haiku-4-5',
      'claude-opus-4-5',
      'claude-3-5-sonnet-latest',
      'claude-3-5-haiku-latest',
      'claude-3-opus-latest',
    },
  };
  static bool supports(AiRequestOption option) =>
      models[option.provider]?.contains(option.modelName) ?? false;
}
