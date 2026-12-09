import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';

import '../models/photo_import_job.dart';
import '../models/wordbook_model.dart';
import '../services/custom_api_exception.dart';
import '../services/database_service.dart';
import '../services/photo_import_service.dart';
import '../services/photo_word_ai_service.dart';
import '../services/api_key_service.dart';
import 'ai_settings_provider.dart';

class PhotoImportController extends ChangeNotifier {
  PhotoImportController(this.db, this.ai, this.files, this.settings);
  final DatabaseService db;
  final PhotoWordAiService ai;
  final PhotoImportService files;
  final AiSettingsProvider settings;
  PhotoImportJob? job;
  String? error;
  bool analyzing = false;
  bool busy = false;
  bool loaded = false;
  bool recoveryFailed = false;
  bool _disposed = false;
  int _generation = 0;
  Future<void> _writes = Future.value();
  Future<void>? _initialization;
  final Set<String> knownWords = {};

  List<AiRequestOption> get options =>
      settings
          .requestOptions(fallbackEnabled: settings.autoFallbackEnabled)
          .where(ai.supportsOption)
          .toList();

  // 화면 수정·네트워크 응답이 한 개의 JSON을 덮어쓰지 않도록 DB 쓰기를 직렬화합니다.
  Future<void> _persist() {
    final snapshot = job == null ? null : PhotoImportJob.decode(job!.encode());
    final next = _writes.then((_) async {
      if (snapshot == null) {
        await db.clearPhotoImportJob();
      } else {
        await db.storePhotoImportJob(snapshot);
      }
    });
    _writes = next.catchError((Object _) {});
    return next;
  }

  Future<void> initialize() => _initialization ??= _initialize();
  Future<void> _initialize() async {
    try {
      job = await db.loadPhotoImportJob();
      if (job != null) {
        await reconcile();
        for (final page in job!.pages) {
          if (page.status == PhotoPageStatus.analyzing) {
            page.status = PhotoPageStatus.pending;
          }
        }
        await _persist();
      }
      final recovered = await files.recover();
      if (job != null && recovered.isNotEmpty) await _append(recovered);
    } catch (_) {
      recoveryFailed = true;
      error = '보관된 작업을 불러오지 못했습니다. 기존 결과를 보존했습니다. 다시 열거나 새로 시작해주세요.';
    } finally {
      loaded = true;
      notifyListeners();
    }
  }

  Future<void> reconcile() async {
    final j = job;
    if (j == null) return;
    final receipts = await db.photoImportReceipts(j);
    for (final page in j.pages) {
      if (receipts.containsKey(page.id)) {
        page.status = PhotoPageStatus.saved;
        page.savedCount = receipts[page.id]!;
      }
    }
    await db.registerPhotoImportTarget(j);
    knownWords.clear();
    if ((await db.getWordbooks()).any((b) => b.dbFileName == j.dbFileName)) {
      knownWords.addAll(
        (await db.getAllWords(j.dbFileName)).map((w) => photoWordKey(w.word)),
      );
    }
  }

  Future<void> start({
    required String name,
    Wordbook? target,
    required bool batch,
  }) async {
    if (busy) return;
    busy = true;
    notifyListeners();
    try {
      await _clear();
      final id = DateTime.now().microsecondsSinceEpoch.toString();
      job = PhotoImportJob(
        id: id,
        name: target?.name ?? name.trim(),
        dbFileName: target?.dbFileName ?? 'wordbook_photo_$id.db',
        isNew: target == null,
        batch: batch,
      );
      error = null;
      await reconcile();
      await _persist();
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> pick({required bool camera}) async {
    await _acquire(() => files.pick(camera: camera, multiple: job!.batch));
  }

  Future<void> capture(Future<XFile?> Function() takePicture) =>
      _acquire(() async {
        final photo = await takePicture();
        return photo == null ? [] : [photo];
      });

  Future<void> _acquire(Future<List<XFile>> Function() acquire) async {
    if (busy || analyzing || job == null) return;
    busy = true;
    error = null;
    notifyListeners();
    try {
      // 카메라가 앱을 종료시켜도 어느 작업에 붙일지 먼저 기록합니다.
      await _persist();
      await _append(await acquire());
    } catch (e) {
      error = _message(e);
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> _append(List<XFile> picked) async {
    final j = job!;
    for (final file in picked) {
      final id = '${DateTime.now().microsecondsSinceEpoch}_${j.pages.length}';
      final path = await files.keep(j.id, id, file);
      j.pages.add(PhotoImportPage(id: id, path: path));
      await _persist();
    }
  }

  Future<void> analyze() async {
    if (analyzing || busy || job == null) return;
    final j = job!;
    final generation = ++_generation;
    final candidates = options;
    analyzing = true;
    error = null;
    notifyListeners();
    try {
      for (final page in j.pages.toList()) {
        if (_generation != generation) break;
        if (page.finished || page.status == PhotoPageStatus.review) continue;
        page.status = PhotoPageStatus.analyzing;
        page.error = '';
        await _persist();
        notifyListeners();
        try {
          final bytes = await files.prepare(page.path);
          if (_generation != generation) break;
          final result = await ai.extract(
            bytes,
            candidates,
            isCurrent: () => _generation == generation,
          );
          if (_generation != generation) break;
          page.entries = result.value;
          page.usedAi =
              '${result.usedOption.provider.label} · ${result.usedOption.modelName}';
          page.status = PhotoPageStatus.review;
          final seen = {...knownWords};
          for (final entry in page.entries) {
            if (entry.word.trim().isNotEmpty &&
                !seen.add(photoWordKey(entry.word))) {
              entry.included = false;
            }
          }
          await _persist();
          notifyListeners();
          if (!j.batch) break;
        } catch (e) {
          if (_generation != generation) break;
          page.status = PhotoPageStatus.failed;
          page.error = _message(e);
          error = page.error;
          await _persist();
          break;
        }
      }
    } catch (e) {
      if (_generation == generation) error = _message(e);
    } finally {
      if (_generation == generation) {
        analyzing = false;
        notifyListeners();
      }
    }
  }

  Future<void> pause() async {
    _generation++;
    analyzing = false;
    for (final page in job?.pages ?? <PhotoImportPage>[]) {
      if (page.status == PhotoPageStatus.analyzing) {
        page.status = PhotoPageStatus.pending;
      }
    }
    await _persist();
    notifyListeners();
  }

  bool duplicate(PhotoImportPage page, PhotoImportEntry entry) {
    final key = photoWordKey(entry.word);
    if (knownWords.contains(key)) return true;
    final index = page.entries.indexOf(entry);
    return page.entries.take(index).any((e) => photoWordKey(e.word) == key);
  }

  Future<void> editEntry(
    PhotoImportPage page,
    PhotoImportEntry entry, {
    String? word,
    String? meanings,
    bool? included,
    List<PhotoImportExample>? examples,
    int? selectedExampleIndex,
  }) async {
    if (busy || page.finished) return;
    entry.word = word ?? entry.word;
    entry.meanings = meanings ?? entry.meanings;
    entry.included = included ?? entry.included;
    if (examples != null) {
      entry.examples
        ..clear()
        ..addAll(examples);
    }
    entry.selectedExampleIndex =
        selectedExampleIndex ?? entry.selectedExampleIndex;
    await _persist();
    notifyListeners();
  }

  Future<void> editPageOptions(
    PhotoImportPage page, {
    bool? examples,
    bool? translations,
    bool? additionalMeanings,
  }) async {
    if (busy || page.finished) return;
    page.saveExamples = examples ?? page.saveExamples;
    page.saveTranslations = translations ?? page.saveTranslations;
    page.saveAdditionalMeanings =
        additionalMeanings ?? page.saveAdditionalMeanings;
    await _persist();
    notifyListeners();
  }

  Future<void> save(PhotoImportPage page) async {
    if (busy || job == null || page.status != PhotoPageStatus.review) return;
    busy = true;
    error = null;
    notifyListeners();
    try {
      await reconcile();
      if (page.status == PhotoPageStatus.saved) return;
      final selected =
          page.entries.where((e) => e.included && !duplicate(page, e)).toList();
      if (selected.any(
        (e) => !e.validForImport(includeExamples: page.saveExamples),
      )) {
        throw StateError('단어·뜻과 예문의 빈칸을 확인하거나 해당 항목을 제외해주세요.');
      }
      if (selected.isEmpty) {
        page.status = PhotoPageStatus.excluded;
      } else {
        page.savedCount = await db.savePhotoImportPage(
          job!,
          page,
          selected
              .map(
                (e) => e.toWord(
                  includeExamples: page.saveExamples,
                  includeTranslations: page.saveTranslations,
                  includeAdditionalMeanings: page.saveAdditionalMeanings,
                ),
              )
              .toList(),
        );
        page.status = PhotoPageStatus.saved;
        await db.registerPhotoImportTarget(job!);
        await reconcile();
      }
      await _persist();
    } catch (e) {
      error = _message(e);
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> exclude(PhotoImportPage page) async {
    if (busy || analyzing || page.finished) return;
    page.status = PhotoPageStatus.excluded;
    await _persist();
    notifyListeners();
  }

  Future<void> clear() async {
    if (busy) return;
    busy = true;
    notifyListeners();
    try {
      await _clear();
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> _clear() async {
    await pause();
    final old = job;
    if (old != null) {
      await reconcile();
      await db.removeEmptyPhotoImportDatabase(old);
      await files.clean(old.id);
    }
    job = null;
    knownWords.clear();
    error = null;
    recoveryFailed = false;
    await _persist();
    notifyListeners();
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    ai.close();
    super.dispose();
  }

  static String _message(Object e) {
    if (e is CustomApiException) return e.message;
    if (e is FormatException) return e.message;
    if (e is StateError) return e.message.toString();
    return '작업을 완료하지 못했습니다. 보관된 결과를 확인하고 다시 시도해주세요.';
  }
}
