import '../widgets/separated_choice_buttons.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/photo_import_job.dart';
import '../providers/ai_settings_provider.dart';
import '../providers/photo_import_controller.dart';
import '../providers/wordbook_manager.dart';
import '../services/api_key_service.dart';
import '../widgets/ai_settings_card.dart';
import 'photo_capture_screen.dart';

class PhotoWordImportScreen extends StatefulWidget {
  const PhotoWordImportScreen({super.key});
  @override
  State<PhotoWordImportScreen> createState() => _PhotoWordImportScreenState();
}

class _PhotoWordImportScreenState extends State<PhotoWordImportScreen>
    with WidgetsBindingObserver {
  final _name = TextEditingController();
  bool _entered = false;
  bool _newBook = true;
  bool _batch = false;
  String? _targetFile;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _name.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // OS 종료 전 응답 대기 상태를 해제하고, 복귀만으로 재과금 요청을 보내지 않습니다.
    if (state == AppLifecycleState.paused) {
      _run(() => context.read<PhotoImportController>().pause());
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('작업을 완료하지 못했습니다. 보관된 결과를 확인해주세요.')),
        );
      }
    }
  }

  Future<bool> _confirm(String title, String message) async =>
      await showDialog<bool>(
        context: context,
        builder:
            (ctx) => AlertDialog(
              title: Text(title),
              content: Text(message),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('취소'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('확인'),
                ),
              ],
            ),
      ) ??
      false;

  Future<void> _settings() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder:
          (_) => SafeArea(
            child: SizedBox(
              height: MediaQuery.sizeOf(context).height * .85,
              child: const SingleChildScrollView(
                padding: EdgeInsets.all(20),
                child: AiSettingsCard(),
              ),
            ),
          ),
    );
    if (mounted) setState(() {});
  }

  Widget _card(List<Widget> children) => Card(
    margin: const EdgeInsets.only(bottom: 14),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final c = context.watch<PhotoImportController>();
    context.watch<AiSettingsProvider>();
    final manager = context.watch<WordbookManager>();
    final j = c.job;
    return PopScope(
      canPop: !c.busy,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _run(c.pause);
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text(
            'AI 단어장 스캔',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            IconButton(
              onPressed: c.busy ? null : _settings,
              tooltip: 'AI 설정',
              icon: const Icon(Icons.tune),
            ),
          ],
        ),
        body:
            !c.loaded
                ? const Center(child: CircularProgressIndicator())
                : SafeArea(
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      if (c.error != null)
                        _card([
                          Text(
                            c.error!,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ]),
                      if (j != null && !_entered)
                        _card([
                          Text(
                            '진행 중인 작업이 있어요',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            '${j.name} · 사진 ${j.pages.length}장 · 단어 ${j.savedCount}개 저장',
                          ),
                          Text(
                            '확인 대기 ${j.pages.where((p) => p.status == PhotoPageStatus.review).length}장',
                          ),
                          const SizedBox(height: 16),
                          FilledButton(
                            onPressed:
                                c.busy
                                    ? null
                                    : () => _run(() async {
                                      await c.reconcile();
                                      if (mounted) {
                                        setState(() => _entered = true);
                                      }
                                      await manager.refreshAfterPhotoImport(
                                        j.dbFileName,
                                      );
                                    }),
                            child: const Text('이어하기'),
                          ),
                          TextButton(
                            onPressed:
                                c.busy
                                    ? null
                                    : () => _run(() async {
                                      if (await _confirm(
                                        '새로 시작할까요?',
                                        '임시 사진과 미확인 결과를 정리합니다. 이미 단어장에 저장한 단어는 유지됩니다.',
                                      )) {
                                        await c.clear();
                                        if (mounted) {
                                          setState(() => _entered = false);
                                        }
                                      }
                                    }),
                            child: const Text('새로 시작'),
                          ),
                        ])
                      else if (j == null)
                        _setup(c, manager)
                      else
                        ..._work(c, manager, j),
                    ],
                  ),
                ),
      ),
    );
  }

  Widget _setup(PhotoImportController c, WordbookManager manager) {
    if (c.recoveryFailed) {
      return _card([
        const Text('보관된 작업을 먼저 확인해주세요. 앱을 다시 열어 복구를 시도할 수 있습니다.'),
        TextButton(
          onPressed:
              () => _run(() async {
                if (await _confirm(
                  '임시 작업을 정리할까요?',
                  '읽지 못한 임시 결과를 정리합니다. 이미 저장한 단어는 유지됩니다.',
                )) {
                  await c.clear();
                }
              }),
          child: const Text('임시 작업 정리'),
        ),
      ]);
    }
    final books = manager.wordbooks;
    final target = books.where((b) => b.dbFileName == _targetFile).firstOrNull;
    return _card([
      Text('사진 한 장으로, 나만의 단어장', style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 8),
      const Text('사진 속 단어·뜻·예문을 골라 저장하세요.'),
      const SizedBox(height: 20),
      SeparatedChoiceButtons<bool>(
        showSelectedIcon: false,
        segments: const [
          ButtonSegment(
            value: true,
            label: Text('새 단어장 만들기', textAlign: TextAlign.center),
          ),
          ButtonSegment(
            value: false,
            label: Text('기존 단어장에 추가', textAlign: TextAlign.center),
          ),
        ],
        selected: {_newBook},
        onSelectionChanged: (s) => setState(() => _newBook = s.first),
      ),
      const SizedBox(height: 12),
      if (_newBook)
        TextField(
          controller: _name,
          maxLength: 80,
          decoration: const InputDecoration(
            labelText: '단어장 이름',
            // 글자 수 표시가 별도 줄을 차지하면 저장 대상 전환 시 카드 높이가 바뀝니다.
            counterText: '',
            border: OutlineInputBorder(),
          ),
        )
      else
        DropdownButtonFormField<String>(
          initialValue: target?.dbFileName,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: '저장할 단어장',
            border: OutlineInputBorder(),
          ),
          items:
              books
                  .map(
                    (b) => DropdownMenuItem(
                      value: b.dbFileName,
                      child: Text(b.name, overflow: TextOverflow.ellipsis),
                    ),
                  )
                  .toList(),
          onChanged: (v) => setState(() => _targetFile = v),
        ),
      const SizedBox(height: 16),
      SeparatedChoiceButtons<bool>(
        showSelectedIcon: false,
        segments: const [
          ButtonSegment(value: false, label: Text('한 장씩 추출')),
          ButtonSegment(value: true, label: Text('여러 장 추출')),
        ],
        selected: {_batch},
        onSelectionChanged: (s) => setState(() => _batch = s.first),
      ),
      const SizedBox(height: 8),
      const Text('내용은 자동 보관됩니다. 확인 후 저장하세요.'),
      const SizedBox(height: 20),
      FilledButton(
        onPressed:
            c.busy
                ? null
                : () => _run(() async {
                  final name = _name.text.trim();
                  if ((_newBook &&
                          (name.isEmpty ||
                              books.any(
                                (b) =>
                                    b.name.toLowerCase() == name.toLowerCase(),
                              ))) ||
                      (!_newBook && target == null)) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('중복되지 않는 단어장 이름 또는 저장할 단어장을 선택해주세요.'),
                      ),
                    );
                    return;
                  }
                  await c.start(
                    name: name,
                    target: _newBook ? null : target,
                    batch: _batch,
                  );
                  if (mounted) setState(() => _entered = true);
                }),
        child: const Text('사진 가져오기 시작'),
      ),
    ]);
  }

  List<Widget> _work(
    PhotoImportController c,
    WordbookManager manager,
    PhotoImportJob j,
  ) {
    final options = c.options;
    final pending = j.pages.any(
      (p) =>
          p.status == PhotoPageStatus.pending ||
          p.status == PhotoPageStatus.failed,
    );
    return [
      _card([
        Text(j.name, style: Theme.of(context).textTheme.titleLarge),
        Text('${j.batch ? '여러 장 추출' : '한 장씩 추출'} · ${j.savedCount}개 저장'),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed:
                  c.busy || c.analyzing
                      ? null
                      : () => _run(
                        () => c.capture(
                          () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => const PhotoCaptureScreen(),
                            ),
                          ),
                        ),
                      ),
              icon: const Icon(Icons.camera_alt_outlined),
              label: const Text('사진 촬영'),
            ),
            OutlinedButton.icon(
              onPressed:
                  c.busy || c.analyzing
                      ? null
                      : () => _run(() => c.pick(camera: false)),
              icon: const Icon(Icons.photo_library_outlined),
              label: const Text('사진 선택'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (options.isEmpty) ...[
          const Text('사진을 분석할 수 있는 모델이 없습니다. AI 설정에서 사진 지원 모델과 키를 선택해주세요.'),
          TextButton(onPressed: _settings, child: const Text('AI 설정 열기')),
        ] else ...[
          Text(
            options
                .map((o) => '${o.provider.shortLabel} · ${o.modelName}')
                .join('\n'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 6),
          Text(
            '사진은 위 AI에 전송됩니다. 자동 대체 ${c.settings.autoFallbackEnabled ? '켜짐: 실패 시 다음 업체로 전송' : '꺼짐'}. 업체 정책과 API 사용량이 적용됩니다.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
        const SizedBox(height: 12),
        if (c.analyzing) ...[
          const LinearProgressIndicator(),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: () => _run(c.pause),
            child: const Text('분석 중단 · 진행 내용 보관'),
          ),
        ] else
          FilledButton.icon(
            onPressed:
                c.busy || !pending || options.isEmpty
                    ? null
                    : () => _run(c.analyze),
            icon: const Icon(Icons.auto_awesome_outlined),
            label: const Text('남은 사진 분석'),
          ),
        const SizedBox(height: 6),
        const Text(
          '단어·뜻·예문을 모두 읽은 뒤 저장할 내용을 고를 수 있습니다. 없는 뜻과 예문 빈칸 보완은 확인해주세요.',
          style: TextStyle(fontSize: 12),
        ),
      ]),
      for (var i = 0; i < j.pages.length; i++) _page(c, manager, j.pages[i], i),
      if (c.busy) const LinearProgressIndicator(),
      const SizedBox(height: 10),
      OutlinedButton(
        onPressed:
            c.busy || c.analyzing
                ? null
                : () => _run(() async {
                  final unfinished = j.pages.any((p) => !p.finished);
                  if (await _confirm(
                    unfinished ? '미완료 작업을 정리할까요?' : '작업을 완료할까요?',
                    unfinished
                        ? '미확인 결과와 임시 사진은 삭제됩니다. 저장한 단어는 유지됩니다. 나중에 이어가려면 취소 후 뒤로 가세요.'
                        : '임시 사진을 정리합니다. 저장한 단어는 유지됩니다.',
                  )) {
                    await c.clear();
                    if (mounted) setState(() => _entered = false);
                  }
                }),
        child: const Text('작업 완료 · 임시 사진 정리'),
      ),
    ];
  }

  Widget _page(
    PhotoImportController c,
    WordbookManager manager,
    PhotoImportPage page,
    int index,
  ) {
    const labels = {
      PhotoPageStatus.pending: '분석 대기',
      PhotoPageStatus.analyzing: '분석 중',
      PhotoPageStatus.review: '확인 대기',
      PhotoPageStatus.saved: '저장 완료',
      PhotoPageStatus.excluded: '제외',
      PhotoPageStatus.failed: '다시 시도 필요',
    };
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: ExpansionTile(
        key: ValueKey('${page.id}_${page.status.name}'),
        initiallyExpanded:
            page.status == PhotoPageStatus.review ||
            page.status == PhotoPageStatus.failed,
        title: Text('사진 ${index + 1} · ${labels[page.status]}'),
        subtitle: Text(
          page.status == PhotoPageStatus.saved
              ? '${page.savedCount}개 저장'
              : '${page.entries.length}개 추출',
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          InkWell(
            onTap: () => _preview(page),
            child: SizedBox(
              height: 180,
              width: double.infinity,
              child: Image.file(
                File(page.path),
                cacheWidth: 600,
                fit: BoxFit.contain,
                errorBuilder:
                    (_, __, ___) => const Center(
                      child: Text('사진을 읽을 수 없습니다. JPG·PNG로 다시 선택해주세요.'),
                    ),
              ),
            ),
          ),
          const Text('사진을 누르면 확대할 수 있습니다.'),
          if (page.usedAi.isNotEmpty)
            Text(page.usedAi, style: Theme.of(context).textTheme.bodySmall),
          if (page.error.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                page.error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (page.status == PhotoPageStatus.review) ...[
            const Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '가져올 내용 선택',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            const Align(
              alignment: Alignment.centerLeft,
              child: Text('단어·대표 뜻은 필수입니다. 여러 예문은 단어별로 대표 예문을 선택하세요.'),
            ),
            if (page.entries.any((e) => e.finalMeanings.length > 1))
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('추가 뜻'),
                value: page.saveAdditionalMeanings,
                onChanged:
                    c.busy
                        ? null
                        : (v) => _run(
                          () => c.editPageOptions(page, additionalMeanings: v),
                        ),
              ),
            if (page.entries.any((e) => e.examples.isNotEmpty)) ...[
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('예문 · 플래시카드에 표시'),
                value: page.saveExamples,
                onChanged:
                    c.busy
                        ? null
                        : (v) =>
                            _run(() => c.editPageOptions(page, examples: v)),
              ),
              if (page.entries.any(
                (e) => e.examples.any((s) => s.translation.isNotEmpty),
              ))
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('예문 해석'),
                  value: page.saveTranslations && page.saveExamples,
                  onChanged:
                      c.busy || !page.saveExamples
                          ? null
                          : (v) => _run(
                            () => c.editPageOptions(page, translations: v),
                          ),
                ),
            ],
            for (var i = 0; i < page.entries.length; i++)
              _entry(c, page, page.entries[i], i),
            const SizedBox(height: 10),
            FilledButton(
              onPressed:
                  c.busy
                      ? null
                      : () => _run(() async {
                        final count =
                            page.entries
                                .where(
                                  (e) => e.included && !c.duplicate(page, e),
                                )
                                .length;
                        if (await _confirm(
                          '확인한 단어를 저장할까요?',
                          '선택한 $count개 항목을 저장합니다. AI 제안과 철자·뜻을 확인해주세요. 중복은 제외됩니다.',
                        )) {
                          await c.save(page);
                          await manager.refreshAfterPhotoImport(
                            c.job!.dbFileName,
                          );
                        }
                      }),
              child: const Text('이 사진의 선택한 단어 저장'),
            ),
          ],
          if (!page.finished)
            TextButton(
              onPressed:
                  c.busy || c.analyzing
                      ? null
                      : () => _run(() async {
                        if (await _confirm(
                          '이 사진을 제외할까요?',
                          '이 사진의 미확인 단어는 저장하지 않습니다.',
                        )) {
                          await c.exclude(page);
                        }
                      }),
              child: const Text('이 사진 제외'),
            ),
        ],
      ),
    );
  }

  Widget _entry(
    PhotoImportController c,
    PhotoImportPage page,
    PhotoImportEntry entry,
    int index,
  ) {
    final duplicate = c.duplicate(page, entry);
    return CheckboxListTile(
      contentPadding: EdgeInsets.zero,
      controlAffinity: ListTileControlAffinity.leading,
      value: entry.included && !duplicate,
      onChanged:
          duplicate || c.busy
              ? null
              : (v) => _run(() => c.editEntry(page, entry, included: v)),
      title: Text(entry.word.isEmpty ? '(단어 확인 필요)' : entry.word),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(entry.meanings.isEmpty ? '(뜻 확인 필요)' : entry.meanings),
          if (entry.selectedExample != null) ...[
            const SizedBox(height: 6),
            Text(entry.selectedExample!.sentence),
            if (page.saveTranslations &&
                entry.selectedExample!.translation.isNotEmpty)
              Text(
                entry.selectedExample!.translation,
                style: Theme.of(context).textTheme.bodySmall,
              ),
          ],
          Wrap(
            spacing: 6,
            children: [
              if (duplicate)
                const Text(
                  '중복 · 기본 제외',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              if (entry.uncertain ||
                  !entry.valid ||
                  (entry.selectedExample?.needsReview ?? false))
                Text(
                  '확인 필요',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              if (entry.suggestedMeanings.isNotEmpty)
                const Text(
                  'AI 제안 포함',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              if (entry.selectedExample?.hadBlank ?? false)
                Text(
                  PhotoImportExample.blankPattern.hasMatch(
                        entry.selectedExample!.sentence,
                      )
                      ? '빈칸 확인 필요'
                      : '빈칸 보완 · 확인 필요',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              if (entry.examples.length > 1)
                Text('예문 ${entry.examples.length}개 · 대표 선택 가능'),
              if (!page.saveExamples && entry.examples.isNotEmpty)
                const Text('예문 저장 제외'),
            ],
          ),
          if (entry.suggestedMeanings.isNotEmpty)
            Text(
              'AI 제안: ${entry.suggestedMeanings.join(' / ')}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
        ],
      ),
      secondary: IconButton(
        onPressed: c.busy ? null : () => _edit(c, page, entry),
        icon: const Icon(Icons.edit_outlined),
        tooltip: '가져올 내용 선택·수정',
      ),
    );
  }

  Future<void> _preview(PhotoImportPage page) => showDialog<void>(
    context: context,
    builder:
        (ctx) => Dialog(
          child: Stack(
            children: [
              InteractiveViewer(
                maxScale: 5,
                child: Image.file(
                  File(page.path),
                  cacheWidth: 2400,
                  errorBuilder:
                      (_, __, ___) => const Padding(
                        padding: EdgeInsets.all(24),
                        child: Text('사진을 읽을 수 없습니다. 다시 선택해주세요.'),
                      ),
                ),
              ),
              Positioned(
                right: 0,
                top: 0,
                child: IconButton(
                  onPressed: () => Navigator.pop(ctx),
                  icon: const Icon(Icons.close),
                  tooltip: '닫기',
                ),
              ),
            ],
          ),
        ),
  );

  Future<void> _edit(
    PhotoImportController c,
    PhotoImportPage page,
    PhotoImportEntry entry,
  ) async {
    final word = TextEditingController(text: entry.word);
    final meanings = TextEditingController(text: entry.meanings);
    final examples =
        entry.examples
            .map((e) => PhotoImportExample.fromJson(e.toJson()))
            .toList();
    var selected =
        entry.selectedExample == null ? -1 : entry.selectedExampleIndex;
    final sentence = TextEditingController(
      text: entry.selectedExample?.sentence ?? '',
    );
    final translation = TextEditingController(
      text: entry.selectedExample?.translation ?? '',
    );
    void keepExampleEdits() {
      if (selected >= 0) {
        examples[selected].sentence = sentence.text.trim();
        examples[selected].translation = translation.text.trim();
      }
    }

    final result = await showDialog<bool>(
      context: context,
      builder:
          (ctx) => StatefulBuilder(
            builder:
                (ctx, setDialogState) => AlertDialog(
                  title: const Text('단어·뜻·예문 확인'),
                  content: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TextField(
                          controller: word,
                          decoration: const InputDecoration(labelText: '단어'),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: meanings,
                          minLines: 2,
                          maxLines: 8,
                          decoration: const InputDecoration(
                            labelText: '저장할 뜻 · 줄마다 하나',
                          ),
                        ),
                        if (entry.printedMeanings.isNotEmpty)
                          Text('원문: ${entry.printedMeanings.join(' / ')}'),
                        if (entry.suggestedMeanings.isNotEmpty)
                          Text('AI 제안: ${entry.suggestedMeanings.join(' / ')}'),
                        if (examples.isNotEmpty) ...[
                          const SizedBox(height: 20),
                          DropdownButtonFormField<int>(
                            initialValue: selected,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: '플래시카드 대표 예문',
                            ),
                            items: [
                              const DropdownMenuItem(
                                value: -1,
                                child: Text('예문 가져오지 않기'),
                              ),
                              for (var i = 0; i < examples.length; i++)
                                DropdownMenuItem(
                                  value: i,
                                  child: Text(
                                    '예문 ${i + 1} · ${examples[i].sentence}',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: (v) {
                              if (v == null) return;
                              keepExampleEdits();
                              setDialogState(() {
                                selected = v;
                                sentence.text =
                                    v < 0 ? '' : examples[v].sentence;
                                translation.text =
                                    v < 0 ? '' : examples[v].translation;
                              });
                            },
                          ),
                          if (selected >= 0) ...[
                            const SizedBox(height: 12),
                            TextField(
                              controller: sentence,
                              minLines: 2,
                              maxLines: 6,
                              decoration: const InputDecoration(
                                labelText: '저장할 예문',
                              ),
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: translation,
                              minLines: 1,
                              maxLines: 4,
                              decoration: const InputDecoration(
                                labelText: '예문 해석',
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              '원문 예문: ${examples[selected].originalSentence}',
                            ),
                            if (examples[selected].hadBlank)
                              Text(
                                PhotoImportExample.blankPattern.hasMatch(
                                      examples[selected].sentence,
                                    )
                                    ? '빈칸이 남아 있습니다. 직접 채우거나 이 예문을 제외해주세요.'
                                    : '빈칸은 학습 단어로 보완했습니다. 형태와 문맥을 확인해주세요.',
                              ),
                            if (!page.saveExamples)
                              const Text('현재 이 사진의 예문 저장은 꺼져 있습니다.'),
                          ],
                        ],
                      ],
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('취소'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('반영'),
                    ),
                  ],
                ),
          ),
    );
    if (result == true) {
      keepExampleEdits();
      await _run(
        () => c.editEntry(
          page,
          entry,
          word: word.text.trim(),
          meanings: meanings.text.trim(),
          examples: examples,
          selectedExampleIndex: selected,
        ),
      );
    }
    // 다이얼로그 종료 애니메이션 동안 TextField가 controller를 참조할 수 있습니다.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    word.dispose();
    meanings.dispose();
    sentence.dispose();
    translation.dispose();
  }
}
