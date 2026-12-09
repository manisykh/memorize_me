import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/api_key_service.dart';

class AiSettingsProvider extends ChangeNotifier {
  SharedPreferences? _prefs;
  Future<void>? _loadFuture;

  AiProvider _selectedProvider = AiProvider.gemini;
  final Map<AiProvider, String> _selectedModels = {};
  final Set<AiProvider> _manualModels = {};
  final Map<AiProvider, String> _photoModels = {};
  String _customOpenAiEndpoint = '';
  bool _autoFallbackEnabled = false;
  List<AiProvider> _fallbackOrder = List<AiProvider>.from(AiProvider.values);
  Set<AiProvider> _fallbackProviders = {};
  final Map<AiProvider, bool> _freeSetupSources = {};
  AiRequestOption? _lastUsedOption;

  AiSettingsProvider() {
    loadSettings();
  }

  AiProvider get selectedProvider => _selectedProvider;
  String get selectedModel => selectedModelFor(_selectedProvider);
  String? get selectedEndpoint =>
      _selectedProvider == AiProvider.customOpenAI
          ? _customOpenAiEndpoint.trim()
          : null;
  String get customOpenAiEndpoint => _customOpenAiEndpoint;
  bool get autoFallbackEnabled => _autoFallbackEnabled;
  List<AiProvider> get fallbackOrder =>
      List.unmodifiable(_fallbackOrder.where(_isEnabledFallbackProvider));
  Set<AiProvider> get fallbackProviders => Set.unmodifiable(_fallbackProviders);
  AiRequestOption? get lastUsedOption => _lastUsedOption;

  List<AiProvider> get configuredProviders {
    final providers = <AiProvider>[];
    void addProvider(AiProvider provider) {
      if (!providers.contains(provider)) providers.add(provider);
    }

    addProvider(_selectedProvider);
    for (final provider in fallbackOrder) {
      addProvider(provider);
    }
    return List.unmodifiable(providers);
  }

  String selectedModelFor(AiProvider provider) {
    return _selectedModels[provider] ?? provider.defaultModel;
  }

  bool usesAutomaticModel(AiProvider provider) =>
      !_manualModels.contains(provider);
  String? photoModelFor(AiProvider provider) => _photoModels[provider];

  Future<void> setAutomaticModel(AiProvider provider, bool automatic) async {
    automatic ? _manualModels.remove(provider) : _manualModels.add(provider);
    await saveSettings();
  }

  Future<void> recordResolvedModel(
    AiProvider provider,
    String model, {
    bool photo = false,
  }) async {
    // 사진 전용 선택으로 텍스트 학습에 쓰던 정상 모델을 덮어쓰지 않습니다.
    if (photo) {
      if (_photoModels[provider] == model) return;
      _photoModels[provider] = model;
    } else {
      if (_selectedModels[provider] == model) return;
      _selectedModels[provider] = model;
    }
    await saveSettings();
  }

  String? endpointFor(AiProvider provider) {
    return provider == AiProvider.customOpenAI
        ? _customOpenAiEndpoint.trim()
        : null;
  }

  bool isFallbackProviderEnabled(AiProvider provider) {
    return _fallbackProviders.contains(provider);
  }

  bool? wasAddedFromFreeSetup(AiProvider provider) {
    return _freeSetupSources[provider];
  }

  bool _isEnabledFallbackProvider(AiProvider provider) {
    return provider != _selectedProvider &&
        _fallbackProviders.contains(provider);
  }

  Future<void> _initPrefs() async {
    _prefs ??= await SharedPreferences.getInstance();
  }

  Future<void> loadSettings() {
    return _loadFuture ??= _loadSettings();
  }

  Future<void> _loadSettings() async {
    await _initPrefs();
    _selectedProvider = _loadSelectedProvider();

    for (final provider in AiProvider.values) {
      final storedModel = _prefs!.getString('ai_model_${provider.name}');
      _selectedModels[provider] =
          storedModel ?? _legacyModelFor(provider) ?? provider.defaultModel;
      if (_prefs!.getBool('ai_manual_model_${provider.name}') == true) {
        _manualModels.add(provider);
      }
      final photo = _prefs!.getString('ai_photo_model_${provider.name}');
      if (photo != null) _photoModels[provider] = photo;
    }

    _customOpenAiEndpoint = _prefs!.getString('custom_openai_endpoint') ?? '';
    _autoFallbackEnabled = _prefs!.getBool('ai_auto_fallback_enabled') ?? false;
    _fallbackOrder = _loadFallbackOrder();
    _fallbackProviders = _loadFallbackProviders();
    _freeSetupSources
      ..clear()
      ..addAll(_loadSetupSources());
    notifyListeners();
  }

  Map<AiProvider, bool> _loadSetupSources() {
    final stored =
        _prefs!.getStringList('ai_provider_setup_sources') ?? const <String>[];
    final sources = <AiProvider, bool>{};
    for (final value in stored) {
      final separator = value.lastIndexOf(':');
      if (separator <= 0) continue;
      final provider = _providerByName(value.substring(0, separator));
      if (provider == null) continue;
      final source = value.substring(separator + 1);
      if (source == 'free') sources[provider] = true;
      if (source == 'owned') sources[provider] = false;
    }
    return sources;
  }

  List<AiProvider> _loadFallbackOrder() {
    final stored =
        _prefs!.getStringList('ai_fallback_order') ?? const <String>[];
    final ordered = <AiProvider>[];
    for (final name in stored) {
      for (final provider in AiProvider.values) {
        if (provider.name == name && !ordered.contains(provider)) {
          ordered.add(provider);
        }
      }
    }
    for (final provider in AiProvider.values) {
      if (!ordered.contains(provider)) ordered.add(provider);
    }
    return ordered;
  }

  Set<AiProvider> _loadFallbackProviders() {
    final stored =
        _prefs!.getStringList('ai_fallback_providers') ?? const <String>[];
    final providers = <AiProvider>{};
    for (final name in stored) {
      final provider = _providerByName(name);
      if (provider != null) providers.add(provider);
    }
    return providers;
  }

  AiProvider? _providerByName(String name) {
    for (final provider in AiProvider.values) {
      if (provider.name == name) return provider;
    }
    return null;
  }

  AiProvider _loadSelectedProvider() {
    final storedName = _prefs!.getString('ai_provider_name');
    if (storedName != null) {
      for (final provider in AiProvider.values) {
        if (provider.name == storedName) return provider;
      }
    }

    final legacyIndex = _prefs!.getInt('ai_provider');
    if (legacyIndex != null &&
        legacyIndex >= 0 &&
        legacyIndex < AiProvider.values.length) {
      return AiProvider.values[legacyIndex];
    }
    return AiProvider.gemini;
  }

  String? _legacyModelFor(AiProvider provider) {
    switch (provider) {
      case AiProvider.gemini:
        return _prefs!.getString('gemini_model');
      case AiProvider.openAI:
        return _prefs!.getString('gpt_model');
      case AiProvider.anthropic:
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
        return null;
    }
  }

  Future<void> saveSettings() async {
    await _initPrefs();
    await _prefs!.setString('ai_provider_name', _selectedProvider.name);
    await _prefs!.setInt('ai_provider', _selectedProvider.index);
    await _prefs!.setString('custom_openai_endpoint', _customOpenAiEndpoint);
    await _prefs!.setBool('ai_auto_fallback_enabled', _autoFallbackEnabled);
    await _prefs!.setStringList(
      'ai_fallback_order',
      _fallbackOrder.map((provider) => provider.name).toList(),
    );
    await _prefs!.setStringList(
      'ai_fallback_providers',
      _fallbackProviders.map((provider) => provider.name).toList(),
    );
    await _prefs!.setStringList(
      'ai_provider_setup_sources',
      _freeSetupSources.entries
          .map((entry) => '${entry.key.name}:${entry.value ? 'free' : 'owned'}')
          .toList(),
    );
    for (final entry in _selectedModels.entries) {
      await _prefs!.setString('ai_model_${entry.key.name}', entry.value);
    }
    for (final provider in AiProvider.values) {
      await _prefs!.setBool(
        'ai_manual_model_${provider.name}',
        _manualModels.contains(provider),
      );
      final photo = _photoModels[provider];
      if (photo != null) {
        await _prefs!.setString('ai_photo_model_${provider.name}', photo);
      }
    }
    notifyListeners();
  }

  void setProvider(AiProvider provider) {
    if (_selectedProvider == provider) return;
    _selectedProvider = provider;
    saveSettings();
  }

  void setSetupSource(AiProvider provider, {required bool freeSetup}) {
    if (_freeSetupSources[provider] == freeSetup) return;
    _freeSetupSources[provider] = freeSetup;
    saveSettings();
  }

  void setModel(AiProvider provider, String model) {
    final trimmed = model.trim();
    if (trimmed.isEmpty || _selectedModels[provider] == trimmed) return;
    _selectedModels[provider] = trimmed;
    saveSettings();
  }

  void setCustomOpenAiEndpoint(String endpoint) {
    final trimmed = endpoint.trim();
    if (_customOpenAiEndpoint == trimmed) return;
    _customOpenAiEndpoint = trimmed;
    saveSettings();
  }

  void setAutoFallbackEnabled(bool enabled) {
    if (_autoFallbackEnabled == enabled) return;
    _autoFallbackEnabled = enabled;
    saveSettings();
  }

  void setFallbackProviderEnabled(AiProvider provider, bool enabled) {
    if (provider == _selectedProvider) return;
    final changed =
        enabled
            ? _fallbackProviders.add(provider)
            : _fallbackProviders.remove(provider);
    if (!changed) return;
    if (!_fallbackOrder.contains(provider)) {
      _fallbackOrder.add(provider);
    }
    saveSettings();
  }

  void moveFallbackProvider(AiProvider provider, int delta) {
    final activeOrder = fallbackOrder.toList();
    final index = activeOrder.indexOf(provider);
    if (index < 0) return;
    final targetIndex = (index + delta).clamp(0, activeOrder.length - 1);
    if (targetIndex == index) return;
    activeOrder
      ..removeAt(index)
      ..insert(targetIndex, provider);
    final inactiveOrder =
        _fallbackOrder
            .where((provider) => !activeOrder.contains(provider))
            .toList();
    _fallbackOrder = [...activeOrder, ...inactiveOrder];
    saveSettings();
  }

  void setProviderPriority(List<AiProvider> orderedProviders) {
    if (orderedProviders.isEmpty) return;
    _selectedProvider = orderedProviders.first;
    _fallbackOrder = [
      ...orderedProviders.skip(1),
      ...AiProvider.values.where(
        (provider) => !orderedProviders.contains(provider),
      ),
    ];
    _fallbackProviders = orderedProviders.skip(1).toSet();
    saveSettings();
  }

  Future<void> removeProviderConfiguration(
    AiProvider provider, {
    required List<AiProvider> remainingProviders,
  }) async {
    await loadSettings();

    final remaining = <AiProvider>[];
    for (final candidate in remainingProviders) {
      if (candidate != provider && !remaining.contains(candidate)) {
        remaining.add(candidate);
      }
    }

    _selectedModels.remove(provider);
    _manualModels.remove(provider);
    _photoModels.remove(provider);
    _freeSetupSources.remove(provider);
    _fallbackProviders.remove(provider);
    if (provider == AiProvider.customOpenAI) {
      _customOpenAiEndpoint = '';
    }
    if (_lastUsedOption?.provider == provider) {
      _lastUsedOption = null;
    }

    if (remaining.isNotEmpty) {
      _selectedProvider = remaining.first;
      _fallbackProviders = remaining.skip(1).toSet();
    } else if (_selectedProvider == provider) {
      _selectedProvider = AiProvider.values.firstWhere(
        (candidate) => candidate != provider,
        orElse: () => AiProvider.gemini,
      );
      _fallbackProviders.clear();
    }

    _fallbackOrder = [
      ...remaining.skip(1),
      ...AiProvider.values.where(
        (candidate) =>
            candidate != _selectedProvider && !remaining.contains(candidate),
      ),
    ];

    await _initPrefs();
    await _prefs!.remove('ai_model_${provider.name}');
    await _prefs!.remove('ai_manual_model_${provider.name}');
    await _prefs!.remove('ai_photo_model_${provider.name}');
    if (provider == AiProvider.gemini) {
      await _prefs!.remove('gemini_model');
    } else if (provider == AiProvider.openAI) {
      await _prefs!.remove('gpt_model');
    }
    await saveSettings();
  }

  void recordUsedOption(AiRequestOption option) {
    if (_lastUsedOption?.provider == option.provider &&
        _lastUsedOption?.modelName == option.modelName &&
        _lastUsedOption?.endpoint == option.endpoint) {
      return;
    }
    _lastUsedOption = option;
    notifyListeners();
  }

  List<AiRequestOption> requestOptions({required bool fallbackEnabled}) {
    if (!fallbackEnabled) {
      return [
        AiRequestOption(
          provider: _selectedProvider,
          modelName: selectedModelFor(_selectedProvider),
          endpoint: endpointFor(_selectedProvider),
        ),
      ];
    }

    final ordered = <AiProvider>[
      _selectedProvider,
      ..._fallbackOrder.where(_isEnabledFallbackProvider),
    ];
    return ordered
        .map(
          (provider) => AiRequestOption(
            provider: provider,
            modelName: selectedModelFor(provider),
            endpoint: endpointFor(provider),
          ),
        )
        .toList();
  }
}

class AiRequestOption {
  final AiProvider provider;
  final String modelName;
  final String? endpoint;

  const AiRequestOption({
    required this.provider,
    required this.modelName,
    this.endpoint,
  });
}
