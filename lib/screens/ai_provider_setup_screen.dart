import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/ai_provider_catalog.dart';
import '../providers/ai_settings_provider.dart';
import '../services/ai_service.dart';
import '../services/api_key_service.dart';
import '../services/app_config_service.dart';
import '../themes/memorize_identity.dart';
import '../widgets/ai_model_options.dart';

class AiProviderSetupScreen extends StatefulWidget {
  const AiProviderSetupScreen({super.key, this.freeFirst = true});

  final bool freeFirst;

  @override
  State<AiProviderSetupScreen> createState() => _AiProviderSetupScreenState();
}

class _AiProviderSetupScreenState extends State<AiProviderSetupScreen> {
  late bool _showFreeProviders;
  AiProviderCatalogEntry? _selected;
  int _step = 0;
  bool _obscureKey = true;
  bool _isTesting = false;
  bool _automatic = true;
  AiRequestOption? _resolvedOption;
  bool _connectionSucceeded = false;
  String? _connectionMessage;
  final _apiKeyController = TextEditingController();
  final _endpointController = TextEditingController();
  final _modelController = TextEditingController();

  String? get _customEndpointError {
    if (_selected?.provider != AiProvider.customOpenAI) return null;
    final value = _endpointController.text.trim();
    if (value.isEmpty) return 'HTTPS endpoint를 입력하세요.';
    final uri = Uri.tryParse(value);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      return '보안을 위해 https:// 주소만 사용할 수 있습니다.';
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    _showFreeProviders = widget.freeFirst;
  }

  @override
  void dispose() {
    _apiKeyController.dispose();
    _endpointController.dispose();
    _modelController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final identity = MemorizeIdentity.of(theme);
    final config = context.watch<AppConfigService>();
    final catalog =
        AiProviderCatalog.resolve(
          config.aiProviderCatalogJson,
        ).where((entry) => entry.visible).toList();

    return PopScope(
      canPop: !_isTesting,
      child: Scaffold(
        backgroundColor: identity.canvas,
        appBar: AppBar(
          backgroundColor: identity.canvas,
          surfaceTintColor: Colors.transparent,
          title: Text(
            'AI API 연결',
            style: TextStyle(color: identity.ink, fontWeight: FontWeight.w900),
          ),
        ),
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              _StepHeader(
                step: _step,
                identity: identity,
                onStepTap: (step) {
                  if (!_isTesting && step <= _step) {
                    setState(() {
                      _step = step;
                      _connectionSucceeded = false;
                      _connectionMessage = null;
                    });
                  }
                },
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 22, 20, 120),
                  child: switch (_step) {
                    0 => _buildProviderStep(context, catalog, config),
                    1 => _buildKeyStep(context),
                    _ => _buildTestStep(context),
                  },
                ),
              ),
            ],
          ),
        ),
        bottomNavigationBar: SafeArea(
          top: false,
          child: Container(
            color: identity.canvas,
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 18),
            child: _buildBottomAction(context),
          ),
        ),
      ),
    );
  }

  Widget _buildProviderStep(
    BuildContext context,
    List<AiProviderCatalogEntry> catalog,
    AppConfigService config,
  ) {
    final theme = Theme.of(context);
    final identity = MemorizeIdentity.of(theme);
    final entries =
        catalog
            .where(
              (entry) =>
                  _showFreeProviders
                      ? entry.appearsInFreeSetup
                      : entry.appearsInOwnedSetup,
            )
            .toList()
          ..sort((a, b) {
            if (a.recommended == b.recommended) return 0;
            return a.recommended ? -1 : 1;
          });

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _showFreeProviders ? '어떤 AI를 연결할까요?' : '이미 사용 중인 AI가 있나요?',
          style: theme.textTheme.headlineSmall?.copyWith(
            color: identity.ink,
            fontWeight: FontWeight.w900,
          ),
        ),
        const SizedBox(height: 7),
        Text(
          _showFreeProviders
              ? '무료 정책과 가입 편의성을 기준으로 정리했어요. 무료 한도와 모델은 제공업체 정책에 따라 바뀔 수 있습니다.'
              : '구독 서비스와 API 요금은 별개일 수 있어요. API 키와 결제 한도를 먼저 확인해 주세요.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: identity.mutedInk,
            height: 1.45,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 12),
        _FreshnessNotice(
          verifiedAt: config.aiProviderCatalogVerifiedAt,
          identity: identity,
        ),
        const SizedBox(height: 16),
        ...entries.map(
          (entry) => Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _ProviderChoiceCard(
              entry: entry,
              selected: _selected?.provider == entry.provider,
              identity: identity,
              freeSetup: _showFreeProviders,
              onTap: () => _selectProvider(entry),
            ),
          ),
        ),
        const SizedBox(height: 2),
        Center(
          child: TextButton.icon(
            onPressed:
                () => setState(() {
                  _showFreeProviders = !_showFreeProviders;
                  _selected = null;
                }),
            icon: Icon(
              _showFreeProviders ? Icons.key_rounded : CupertinoIcons.gift,
              size: 18,
            ),
            label: Text(
              _showFreeProviders ? '보유한 API 키를 직접 연결할게요' : '무료로 시작할 수 있는 AI 보기',
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildKeyStep(BuildContext context) {
    final entry = _selected!;
    final theme = Theme.of(context);
    final identity = MemorizeIdentity.of(theme);
    final provider = entry.provider;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '키만 입력하면 준비 끝',
          style: theme.textTheme.headlineSmall?.copyWith(
            color: identity.ink,
            fontWeight: FontWeight.w900,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '사용할 모델은 앱이 알아서 확인해요.',
          style: theme.textTheme.bodyMedium?.copyWith(color: identity.mutedInk),
        ),
        const SizedBox(height: 24),
        _SelectedProviderSummary(
          entry: entry,
          identity: identity,
          freeSetup: _showFreeProviders,
          onChange: _isTesting ? null : () => setState(() => _step = 0),
        ),
        const SizedBox(height: 24),
        Text(
          'API 키',
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w900,
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _apiKeyController,
          obscureText: _obscureKey,
          autocorrect: false,
          enableSuggestions: false,
          enabled: !_isTesting,
          decoration: InputDecoration(
            labelText: '${provider.shortLabel} API 키',
            helperText: '발급받은 키를 붙여넣어 주세요.',
            suffixIcon: IconButton(
              onPressed: () => setState(() => _obscureKey = !_obscureKey),
              icon: Icon(
                _obscureKey ? CupertinoIcons.eye : CupertinoIcons.eye_slash,
              ),
            ),
          ),
          onChanged:
              (_) => setState(() {
                _connectionMessage = null;
                _connectionSucceeded = false;
              }),
        ),
        if (provider == AiProvider.customOpenAI) ...[
          const SizedBox(height: 12),
          TextField(
            controller: _endpointController,
            enabled: !_isTesting,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(
              labelText: 'Chat Completions endpoint',
              hintText: 'https://example.com/v1/chat/completions',
              errorText: _customEndpointError,
            ),
            onChanged: (_) => setState(() {}),
          ),
        ],
        const SizedBox(height: 20),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: identity.surface,
            borderRadius: BorderRadius.circular(MemorizeIdentity.cardRadius),
            border: Border.all(color: identity.border),
          ),
          child: Row(
            children: [
              Icon(CupertinoIcons.sparkles, color: identity.success),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _automatic ? '모델 자동 선택' : '모델 직접 선택',
                      style: const TextStyle(fontWeight: FontWeight.w900),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _showFreeProviders
                          ? '무료 사용 조건과 연결 상태를 확인해요.'
                          : '비용과 안정성을 고려해 연결해요.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: identity.mutedInk,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        IgnorePointer(
          ignoring: _isTesting,
          child: AiModelOptions(
            key: ValueKey(provider),
            provider: provider,
            apiKey: _apiKeyController.text.trim(),
            endpoint: _endpointController.text.trim(),
            automatic: _automatic,
            freeOnly: _showFreeProviders,
            model: _modelController.text,
            onAutomaticChanged: (value) => setState(() => _automatic = value),
            onModelChanged:
                (value) => setState(() => _modelController.text = value),
          ),
        ),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const Text('API 키 준비 방법'),
          children:
              entry.guideSteps
                  .map(
                    (step) => Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(step),
                      ),
                    ),
                  )
                  .toList(),
        ),
        if (_connectionMessage != null) ...[
          const SizedBox(height: 12),
          Text(_connectionMessage!, style: TextStyle(color: identity.review)),
        ],
        const SizedBox(height: 18),
        const Text('키는 이 기기에 안전하게 보관됩니다.\n연결 확인은 API 사용량을 소모할 수 있어요.'),
        if (_showFreeProviders) ...[
          const SizedBox(height: 6),
          Text(
            '무료 플랜·크레딧의 적용 여부는 계정 조건을 확인해주세요.',
            style: theme.textTheme.bodySmall,
          ),
        ],
      ],
    );
  }

  Widget _buildTestStep(BuildContext context) {
    final theme = Theme.of(context);
    final identity = MemorizeIdentity.of(theme);
    final entry = _selected!;
    final color =
        _connectionSucceeded
            ? identity.success
            : _connectionMessage == null
            ? identity.primaryAction
            : identity.review;

    return Column(
      children: [
        const SizedBox(height: 12),
        AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          width: 86,
          height: 86,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.11),
            shape: BoxShape.circle,
          ),
          child:
              _isTesting
                  ? Padding(
                    padding: const EdgeInsets.all(27),
                    child: CircularProgressIndicator(
                      strokeWidth: 3,
                      color: color,
                    ),
                  )
                  : Icon(
                    _connectionSucceeded
                        ? CupertinoIcons.check_mark_circled_solid
                        : _connectionMessage == null
                        ? CupertinoIcons.link_circle_fill
                        : CupertinoIcons.exclamationmark_circle_fill,
                    size: 48,
                    color: color,
                  ),
        ),
        const SizedBox(height: 18),
        Text(
          _isTesting
              ? '연결을 확인하고 있어요'
              : _connectionSucceeded
              ? '${entry.provider.shortLabel} 연결 완료'
              : _connectionMessage == null
              ? '마지막으로 연결을 확인해요'
              : '연결 정보를 다시 확인해 주세요',
          textAlign: TextAlign.center,
          style: theme.textTheme.headlineSmall?.copyWith(
            color: identity.ink,
            fontWeight: FontWeight.w900,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          _connectionMessage ?? '짧은 테스트 요청을 보내 API 키와 모델이 정상적으로 작동하는지 확인합니다.',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: identity.mutedInk,
            height: 1.45,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 22),
        _SelectedProviderSummary(
          entry: entry,
          identity: identity,
          freeSetup: _showFreeProviders,
          model: _resolvedOption?.modelName,
        ),
        if (_resolvedOption != null) ...[
          const SizedBox(height: 8),
          const Text('사진 기능은 사용 가능한 사진 지원 모델을 별도로 확인합니다.'),
        ],
        const SizedBox(height: 12),
        _SecurityNotice(identity: identity),
      ],
    );
  }

  Widget _buildBottomAction(BuildContext context) {
    final identity = MemorizeIdentity.of(Theme.of(context));
    final enabled = switch (_step) {
      0 => _selected != null,
      1 =>
        !_isTesting &&
            _apiKeyController.text.trim().isNotEmpty &&
            (_automatic || _modelController.text.trim().isNotEmpty) &&
            (_selected?.provider != AiProvider.customOpenAI ||
                (_endpointController.text.trim().isNotEmpty &&
                    _customEndpointError == null)),
      _ => !_isTesting,
    };
    final label = switch (_step) {
      0 =>
        _selected == null
            ? 'AI 제공업체를 선택하세요'
            : '${_selected!.provider.shortLabel}로 계속',
      1 => _isTesting ? '사용 가능한 모델 확인 중…' : '자동 연결 확인',
      _ => _connectionSucceeded ? 'AI 학습 시작' : '연결 확인',
    };

    final primaryButton = FilledButton(
      onPressed: enabled ? _handlePrimaryAction : null,
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(54),
        backgroundColor: identity.primaryAction,
        foregroundColor: Colors.white,
        shape: const StadiumBorder(),
      ),
      child: Text(
        label,
        style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
      ),
    );

    if (_step <= 1) return primaryButton;

    return Row(
      children: [
        OutlinedButton.icon(
          onPressed: _isTesting ? null : _goToPreviousStep,
          icon: const Icon(CupertinoIcons.chevron_left, size: 18),
          label: const Text('이전'),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(104, 54),
            foregroundColor: identity.ink,
            side: BorderSide(color: identity.border),
            shape: const StadiumBorder(),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(child: primaryButton),
      ],
    );
  }

  void _goToPreviousStep() {
    if (_step <= 0) return;
    setState(() {
      _step--;
      _connectionSucceeded = false;
      _connectionMessage = null;
    });
  }

  void _selectProvider(AiProviderCatalogEntry entry) {
    setState(() {
      _selected = entry;
      _apiKeyController.clear();
      _endpointController.clear();
      _modelController.text = entry.models.first;
      _automatic = true;
      _resolvedOption = null;
      _connectionMessage = null;
      _connectionSucceeded = false;
    });
  }

  Future<void> _handlePrimaryAction() async {
    if (_step == 0) {
      setState(() => _step = 1);
      return;
    }
    if (_step == 1) {
      await _testConnection();
      return;
    }
    if (_connectionSucceeded) {
      Navigator.of(context).pop(true);
      return;
    }
    await _testConnection();
  }

  Future<void> _testConnection() async {
    if (_isTesting) return;
    final provider = _selected!.provider;
    final settings = context.read<AiSettingsProvider>();
    setState(() {
      _isTesting = true;
      _connectionMessage = null;
    });
    try {
      final keys = context.read<ApiKeyService>();
      final oldKey = await keys.getApiKey(provider);
      if (!mounted) return;
      final result = await context.read<AiService>().connect(
        provider: provider,
        apiKey: _apiKeyController.text.trim(),
        freeOnly: _showFreeProviders,
        automatic: _automatic,
        modelName:
            _automatic
                ? oldKey == _apiKeyController.text.trim()
                    ? settings.selectedModelFor(provider)
                    : ''
                : _modelController.text.trim(),
        endpoint:
            provider == AiProvider.customOpenAI
                ? _endpointController.text.trim()
                : null,
      );
      if (!mounted) return;
      // 연결 검증 전에는 기존 정상 키와 모델을 덮어쓰지 않습니다.
      await keys.saveApiKey(provider, _apiKeyController.text.trim());
      settings.setProvider(provider);
      settings.setModel(provider, result.modelName);
      settings.setSetupSource(provider, freeSetup: _showFreeProviders);
      if (provider == AiProvider.customOpenAI) {
        settings.setCustomOpenAiEndpoint(_endpointController.text.trim());
      }
      await settings.setAutomaticModel(provider, _automatic);
      if (!mounted) return;
      setState(() {
        _resolvedOption = result;
        _step = 2;
        _connectionSucceeded = true;
        _connectionMessage = 'API 키와 모델 연결이 정상입니다. 이제 예문과 퀴즈를 만들 수 있어요.';
      });
    } on CustomApiException catch (error) {
      if (!mounted) return;
      setState(() => _connectionMessage = error.message);
    } catch (error) {
      if (!mounted) return;
      setState(
        () =>
            _connectionMessage = '연결에 실패했습니다. API 키, 모델과 제공업체의 사용 한도를 확인해 주세요.',
      );
    } finally {
      if (mounted) setState(() => _isTesting = false);
    }
  }
}

class _StepHeader extends StatelessWidget {
  const _StepHeader({
    required this.step,
    required this.identity,
    required this.onStepTap,
  });

  final int step;
  final MemorizeIdentity identity;
  final ValueChanged<int> onStepTap;

  @override
  Widget build(BuildContext context) {
    const labels = ['제공업체', '키 입력', '연결 완료'];
    return Container(
      color: identity.surface,
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
      child: Row(
        children: List.generate(labels.length, (index) {
          final active = index <= step;
          return Expanded(
            child: Row(
              children: [
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: index <= step ? () => onStepTap(index) : null,
                    child: Column(
                      children: [
                        CircleAvatar(
                          radius: 15,
                          backgroundColor:
                              index < step
                                  ? identity.success
                                  : active
                                  ? identity.primaryAction
                                  : identity.softInfo,
                          child:
                              index < step
                                  ? const Icon(
                                    Icons.check,
                                    color: Colors.white,
                                    size: 20,
                                  )
                                  : Text(
                                    '${index + 1}',
                                    style: TextStyle(
                                      color:
                                          active
                                              ? Colors.white
                                              : identity.mutedInk,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          labels[index],
                          maxLines: 1,
                          style: Theme.of(
                            context,
                          ).textTheme.labelSmall?.copyWith(
                            color:
                                active
                                    ? identity.primaryAction
                                    : identity.mutedInk,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (index < labels.length - 1)
                  Container(
                    width: 18,
                    height: 1,
                    color:
                        active && index < step
                            ? identity.primaryAction
                            : identity.border,
                  ),
              ],
            ),
          );
        }),
      ),
    );
  }
}

class _ProviderChoiceCard extends StatelessWidget {
  const _ProviderChoiceCard({
    required this.entry,
    required this.selected,
    required this.identity,
    required this.freeSetup,
    required this.onTap,
  });

  final AiProviderCatalogEntry entry;
  final bool selected;
  final MemorizeIdentity identity;
  final bool freeSetup;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = selected ? identity.primaryAction : identity.mutedInk;
    return Material(
      color: selected ? identity.softContext : identity.surface,
      borderRadius: BorderRadius.circular(MemorizeIdentity.cardRadius),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(MemorizeIdentity.cardRadius),
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 14, 12, 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(MemorizeIdentity.cardRadius),
            border: Border.all(
              color:
                  selected
                      ? identity.primaryAction.withValues(alpha: 0.48)
                      : identity.border,
            ),
          ),
          child: Column(
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    selected
                        ? CupertinoIcons.check_mark_circled_solid
                        : CupertinoIcons.circle,
                    color: accent,
                    size: 23,
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                entry.provider.label,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  color: identity.ink,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ),
                            if (entry.recommended)
                              _Badge(
                                label: '초보 추천',
                                color: identity.primaryAction,
                              ),
                            const SizedBox(width: 5),
                            _Badge(
                              label: entry.setupAccessLabel(
                                freeSetup: freeSetup,
                              ),
                              color: identity.success,
                            ),
                          ],
                        ),
                        const SizedBox(height: 5),
                        Text(
                          entry.setupSummary(freeSetup: freeSetup),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: identity.mutedInk,
                            height: 1.4,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (entry.requiresPaymentMethod) ...[
                          const SizedBox(height: 6),
                          Text(
                            '결제수단 등록이 필요할 수 있어요.',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: identity.review,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SelectedProviderSummary extends StatelessWidget {
  const _SelectedProviderSummary({
    required this.entry,
    required this.identity,
    required this.freeSetup,
    this.model,
    this.onChange,
  });

  final AiProviderCatalogEntry entry;
  final MemorizeIdentity identity;
  final bool freeSetup;
  final String? model;
  final VoidCallback? onChange;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: identity.softContext,
        borderRadius: BorderRadius.circular(MemorizeIdentity.cardRadius),
        border: Border.all(
          color: identity.primaryAction.withValues(alpha: 0.20),
        ),
      ),
      child: Row(
        children: [
          CircleAvatar(
            backgroundColor: identity.surface,
            foregroundColor: identity.primaryAction,
            child: const Icon(CupertinoIcons.sparkles),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.provider.label,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    color: identity.ink,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  model ??
                      '${entry.setupAccessLabel(freeSetup: freeSetup)}으로 연결',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: identity.mutedInk,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          if (onChange != null)
            TextButton(onPressed: onChange, child: const Text('변경 ›')),
        ],
      ),
    );
  }
}

class _FreshnessNotice extends StatelessWidget {
  const _FreshnessNotice({required this.verifiedAt, required this.identity});

  final String verifiedAt;
  final MemorizeIdentity identity;

  @override
  Widget build(BuildContext context) {
    final checkedAt = DateTime.tryParse(verifiedAt);
    final isStale =
        checkedAt == null || DateTime.now().difference(checkedAt).inDays > 45;
    final color = isStale ? identity.scheduled : identity.success;
    return Row(
      children: [
        Icon(
          isStale
              ? CupertinoIcons.exclamationmark_shield
              : CupertinoIcons.checkmark_shield,
          size: 17,
          color: color,
        ),
        const SizedBox(width: 7),
        Expanded(
          child: Text(
            isStale
                ? '마지막 정책 확인 $verifiedAt · 연결 전 제공업체 안내를 다시 확인해 주세요.'
                : '공식 정책 확인 $verifiedAt · 앱 실행 시 최신 목록을 확인합니다.',
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: identity.mutedInk,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }
}

class _SecurityNotice extends StatelessWidget {
  const _SecurityNotice({required this.identity});

  final MemorizeIdentity identity;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: identity.softSuccess,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            CupertinoIcons.lock_shield_fill,
            size: 20,
            color: identity.success,
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              'API 키는 이 기기의 보안 저장소에만 저장됩니다. 생성 요청 시 선택한 단어와 학습 설정은 해당 AI 제공업체로 직접 전송됩니다.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: identity.mutedInk,
                height: 1.4,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: color,
          fontWeight: FontWeight.w900,
        ),
      ),
    );
  }
}
