import 'separated_choice_buttons.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/ai_model_service.dart';
import '../services/api_key_service.dart';

/// 연결 화면과 등록된 AI 설정이 동일한 목록/비용 기준을 사용하게 합니다.
class AiModelOptions extends StatefulWidget {
  const AiModelOptions({
    super.key,
    required this.provider,
    required this.apiKey,
    required this.automatic,
    required this.model,
    required this.onAutomaticChanged,
    required this.onModelChanged,
    this.endpoint,
    this.freeOnly = false,
    this.initiallyExpanded = false,
  });
  final AiProvider provider;
  final String apiKey;
  final String? endpoint;
  final bool automatic;
  final bool? freeOnly;
  final String model;
  final ValueChanged<bool> onAutomaticChanged;
  final ValueChanged<String> onModelChanged;
  final bool initiallyExpanded;
  @override
  State<AiModelOptions> createState() => _AiModelOptionsState();
}

class _AiModelOptionsState extends State<AiModelOptions> {
  late final TextEditingController _customModel;
  AiModelCatalog? _catalog;
  bool _loading = false;
  String? _error;
  int _generation = 0;
  @override
  void initState() {
    super.initState();
    _customModel = TextEditingController(text: widget.model);
    if (widget.initiallyExpanded) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    }
  }

  @override
  void didUpdateWidget(covariant AiModelOptions old) {
    super.didUpdateWidget(old);
    if (_customModel.text != widget.model) {
      _customModel.text = widget.model;
    }
    if (old.apiKey != widget.apiKey ||
        old.provider != widget.provider ||
        old.endpoint != widget.endpoint) {
      _generation++;
      _catalog = null;
      _error = null;
      _loading = false;
    }
  }

  @override
  void dispose() {
    _customModel.dispose();
    super.dispose();
  }

  Future<void> _load({bool refresh = false}) async {
    if (_loading || widget.apiKey.trim().isEmpty) return;
    final generation = ++_generation;
    final service = context.read<AiModelService>();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final old = await service.cached(
        widget.provider,
        widget.apiKey.trim(),
        endpoint: widget.endpoint,
      );
      if (!mounted || generation != _generation) return;
      if (old != null) setState(() => _catalog = old);
      final result = await service.catalog(
        widget.provider,
        widget.apiKey.trim(),
        endpoint: widget.endpoint,
        refresh: refresh,
      );
      if (mounted && generation == _generation) {
        setState(() => _catalog = result);
      }
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() => _error = '목록을 확인하지 못했습니다. 키와 연결 상태를 확인해주세요.');
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final models = _catalog?.models ?? const <AiModelInfo>[];
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      childrenPadding: const EdgeInsets.only(bottom: 12),
      initiallyExpanded: widget.initiallyExpanded,
      title: const Text('고급 설정', style: TextStyle(fontWeight: FontWeight.w800)),
      onExpansionChanged: (open) {
        if (open) _load();
      },
      children: [
        SeparatedChoiceButtons<bool>(
          expandedInsets: EdgeInsets.zero,
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: true, label: Text('자동 선택')),
            ButtonSegment(value: false, label: Text('직접 선택')),
          ],
          selected: {widget.automatic},
          onSelectionChanged:
              (selection) => widget.onAutomaticChanged(selection.first),
        ),
        const SizedBox(height: 10),
        Text(
          widget.automatic
              ? '현재 작동하는 모델을 우선 사용해요.'
              : '지정한 모델은 앱이 자동 변경하지 않습니다.',
          style: theme.textTheme.bodySmall,
        ),
        Row(
          children: [
            const Expanded(
              child: Text(
                '모델 목록',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
            TextButton.icon(
              onPressed:
                  _loading || widget.apiKey.trim().isEmpty
                      ? null
                      : () => _load(refresh: true),
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('새로고침'),
            ),
          ],
        ),
        if (_catalog?.checkedAt != null)
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              '마지막 확인 ${_catalog!.checkedAt!.toLocal().toString().substring(0, 16)} · 하루마다 자동 갱신',
              style: theme.textTheme.bodySmall,
            ),
          ),
        if (_loading) const LinearProgressIndicator(),
        if (_error != null || _catalog?.warning != null)
          Text(_error ?? _catalog!.warning!, style: theme.textTheme.bodySmall),
        if (widget.apiKey.trim().isEmpty)
          const Text('API 키를 입력하면 최신 모델 목록을 확인할 수 있어요.'),
        if (!_loading && _catalog == null && widget.apiKey.trim().isNotEmpty)
          TextButton(onPressed: _load, child: const Text('모델 목록 불러오기')),
        if (_catalog != null && models.isEmpty)
          const Text('사용 가능한 학습용 모델이 없습니다.'),
        if (models.isNotEmpty)
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 240),
            child: ListView.builder(
              shrinkWrap: true,
              primary: false,
              itemCount: models.length,
              itemBuilder: (_, index) {
                final model = models[index];
                final allowed = widget.freeOnly != true || model.freeEligible;
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(
                    model.id,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    '${model.costLabel}${model.photo ? ' · 사진 지원' : ''}${model.stable ? '' : ' · 미리보기'}',
                  ),
                  selected: widget.model == model.id,
                  enabled: allowed,
                  trailing:
                      widget.model == model.id
                          ? const Icon(Icons.check, size: 18)
                          : null,
                  onTap:
                      !widget.automatic && allowed
                          ? () => widget.onModelChanged(model.id)
                          : null,
                );
              },
            ),
          ),
        if (!widget.automatic && widget.provider == AiProvider.customOpenAI)
          TextFormField(
            key: const ValueKey('custom-model-id'),
            controller: _customModel,
            decoration: const InputDecoration(
              labelText: '모델 ID',
              helperText: '목록 조회를 지원하지 않는 서버는 직접 입력하세요.',
            ),
            onChanged: widget.onModelChanged,
          ),
        const SizedBox(height: 8),
        Text(
          widget.freeOnly == true
              ? '무료 조건 미확인 모델은 선택할 수 없습니다. 실제 요금은 계정의 결제 설정을 따릅니다.'
              : '목록 조회는 생성 요청을 보내지 않습니다. 실제 요금은 제공업체의 정책을 확인해주세요.',
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }
}
