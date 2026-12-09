import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:memorize_app/models/photo_import_job.dart';
import 'package:memorize_app/models/word_model.dart';
import 'package:memorize_app/models/wordbook_model.dart';
import 'package:memorize_app/providers/ai_settings_provider.dart';
import 'package:memorize_app/providers/photo_import_controller.dart';
import 'package:memorize_app/services/ai_service.dart';
import 'package:memorize_app/services/api_key_service.dart';
import 'package:memorize_app/services/database_service.dart';
import 'package:memorize_app/services/photo_import_service.dart';
import 'package:memorize_app/services/photo_word_ai_service.dart';

class MemoryPhotoDb extends DatabaseService {
  PhotoImportJob? draft;
  final words = <String, List<Word>>{};
  final receipts = <String, int>{};
  final books = <Wordbook>[];
  @override
  Future<PhotoImportJob?> loadPhotoImportJob() async =>
      draft == null ? null : PhotoImportJob.decode(draft!.encode());
  @override
  Future<void> storePhotoImportJob(PhotoImportJob job) async {
    draft = PhotoImportJob.decode(job.encode());
  }

  @override
  Future<void> clearPhotoImportJob() async {
    draft = null;
  }

  @override
  Future<Map<String, int>> photoImportReceipts(PhotoImportJob job) async =>
      Map.of(receipts);
  @override
  Future<void> registerPhotoImportTarget(PhotoImportJob job) async {}
  @override
  Future<void> removeEmptyPhotoImportDatabase(PhotoImportJob job) async {}
  @override
  Future<List<Wordbook>> getWordbooks() async => books;
  @override
  Future<List<Word>> getAllWords(String file) async => words[file] ?? [];
  @override
  Future<int> savePhotoImportPage(
    PhotoImportJob job,
    PhotoImportPage page,
    List<Word> values,
  ) async {
    words.putIfAbsent(job.dbFileName, () => []).addAll(values);
    receipts[page.id] = values.length;
    return values.length;
  }
}

class MemoryPhotos extends PhotoImportService {
  List<XFile> picked = [];
  List<XFile> lost = [];
  final cleaned = <String>[];
  @override
  Future<List<XFile>> pick({
    required bool camera,
    required bool multiple,
  }) async => picked;
  @override
  Future<List<XFile>> recover() async => lost;
  @override
  Future<String> keep(String jobId, String pageId, XFile file) async =>
      file.path;
  @override
  Future<Uint8List> prepare(String path) async => Uint8List.fromList([1]);
  @override
  Future<void> clean(String jobId) async {
    cleaned.add(jobId);
  }
}

class ControlledPhotoAi extends PhotoWordAiService {
  ControlledPhotoAi() : super(ApiKeyService());
  int calls = 0;
  Future<List<PhotoImportEntry>> Function(int)? respond;
  final called = Completer<void>();
  @override
  Future<AiFallbackResult<List<PhotoImportEntry>>> extract(
    Uint8List jpeg,
    List<AiRequestOption> options, {
    bool Function()? isCurrent,
  }) async {
    calls++;
    if (!called.isCompleted) called.complete();
    final entries =
        await (respond?.call(calls) ??
            Future.value([
              PhotoImportEntry(
                word: 'word$calls',
                printedMeanings: ['뜻$calls'],
                suggestedMeanings: [],
              ),
            ]));
    return AiFallbackResult(
      value: entries,
      usedOption: options.first,
      attempts: [],
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late MemoryPhotoDb db;
  late MemoryPhotos files;
  late ControlledPhotoAi ai;
  late AiSettingsProvider settings;
  late PhotoImportController c;
  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'ai_model_gemini': 'gemini-2.5-flash',
    });
    db = MemoryPhotoDb();
    files = MemoryPhotos();
    ai = ControlledPhotoAi();
    settings = AiSettingsProvider();
    await settings.loadSettings();
    c = PhotoImportController(db, ai, files, settings);
    await c.initialize();
  });
  tearDown(() {
    c.dispose();
    settings.dispose();
  });

  test('한 장 모드는 첫 사진만 분석하고 확인 전 단어를 저장하지 않는다', () async {
    await c.start(name: '단어장', batch: false);
    files.picked = [XFile('a.jpg'), XFile('b.jpg')];
    await c.pick(camera: false);
    await c.analyze();
    expect(ai.calls, 1);
    expect(db.words, isEmpty);
    expect(db.draft!.pages[0].status, PhotoPageStatus.review);
    expect(db.draft!.pages[1].status, PhotoPageStatus.pending);
    await c.editEntry(
      c.job!.pages.first,
      c.job!.pages.first.entries.first,
      meanings: '수정한 뜻',
    );
    await c.save(c.job!.pages.first);
    expect(db.words.values.single.single.meaning, '수정한 뜻');
    await c.analyze();
    expect(ai.calls, 2);
  });

  test('여러 장 중 한도 실패해도 앞 페이지 결과와 수정은 보관된다', () async {
    await c.start(name: '여러 장', batch: true);
    files.picked = [XFile('a.jpg'), XFile('b.jpg'), XFile('c.jpg')];
    ai.respond = (n) async {
      if (n == 2) throw CustomApiException('quota_exceeded', '한도 초과');
      return [
        PhotoImportEntry(
          word: 'apple',
          printedMeanings: ['사과'],
          suggestedMeanings: [],
        ),
      ];
    };
    await c.pick(camera: false);
    await c.analyze();
    expect(db.draft!.pages.map((p) => p.status), [
      PhotoPageStatus.review,
      PhotoPageStatus.failed,
      PhotoPageStatus.pending,
    ]);
    expect(c.error, '한도 초과');
    expect(db.words, isEmpty);
    final restored = PhotoImportController(
      db,
      ControlledPhotoAi(),
      files,
      settings,
    );
    await restored.initialize();
    expect(restored.job!.pages.first.entries.single.word, 'apple');
    restored.dispose();
  });

  test('작업 교체 후 늦게 도착한 AI 응답은 새 작업을 덮어쓰지 않는다', () async {
    final result = Completer<List<PhotoImportEntry>>();
    ai.respond = (_) => result.future;
    await c.start(name: '이전', batch: false);
    files.picked = [XFile('a.jpg')];
    await c.pick(camera: false);
    final running = c.analyze();
    await ai.called.future;
    final previousId = c.job!.id;
    await c.start(name: '새 작업', batch: false);
    result.complete([
      PhotoImportEntry(
        word: 'late',
        printedMeanings: ['늦음'],
        suggestedMeanings: [],
      ),
    ]);
    await running;
    expect(c.job!.name, '새 작업');
    expect(c.job!.pages, isEmpty);
    expect(db.draft!.name, '새 작업');
    expect(files.cleaned, contains(previousId));
  });

  test('새 작업 버튼을 연속 탭해도 한 개의 작업만 생성한다', () async {
    await Future.wait([
      c.start(name: '첫 작업', batch: false),
      c.start(name: '중복 탭', batch: true),
    ]);
    expect(c.job!.name, '첫 작업');
    expect(db.draft!.name, '첫 작업');
  });

  test('저장 영수증과 촬영 중 종료 결과를 재시작 때 복구한다', () async {
    db.draft = PhotoImportJob(
      id: 'j',
      name: '복구',
      dbFileName: 'j.db',
      isNew: true,
      pages: [
        PhotoImportPage(
          id: 'p',
          path: 'a.jpg',
          status: PhotoPageStatus.analyzing,
        ),
      ],
    );
    db.receipts['p'] = 4;
    files.lost = [XFile('recovered.jpg')];
    final restored = PhotoImportController(
      db,
      ControlledPhotoAi(),
      files,
      settings,
    );
    await restored.initialize();
    expect(restored.job!.savedCount, 4);
    expect(restored.job!.pages.first.status, PhotoPageStatus.saved);
    expect(restored.job!.pages.last.path, 'recovered.jpg');
    expect(restored.analyzing, isFalse);
    restored.dispose();
  });

  test('앱 내 촬영 전에 작업을 보관하고 촬영 취소와 결과를 처리한다', () async {
    await c.start(name: '촬영', batch: false);
    await c.capture(() async {
      expect(db.draft!.id, c.job!.id);
      expect(c.busy, isTrue);
      return null;
    });
    expect(c.job!.pages, isEmpty);
    await c.capture(() async => XFile('rear-camera.jpg'));
    expect(db.draft!.pages.single.path, 'rear-camera.jpg');
    expect(c.busy, isFalse);
  });

  test('사진별 선택 옵션으로 예문은 저장하고 추가 뜻·해석은 제외한다', () async {
    await c.start(name: '예문 선택', batch: false);
    final entry = PhotoImportEntry(
      word: 'go',
      printedMeanings: ['가다', '이동하다'],
      suggestedMeanings: [],
      examples: [
        PhotoImportExample(
          originalSentence: 'He ____ to school.',
          word: 'go',
          originalTranslation: '그는 학교에 간다.',
          blankAnswer: 'goes',
        ),
      ],
    );
    final page = PhotoImportPage(
      id: 'p',
      path: 'a.jpg',
      status: PhotoPageStatus.review,
      entries: [entry],
    );
    c.job!.pages.add(page);
    await c.editPageOptions(
      page,
      examples: true,
      translations: false,
      additionalMeanings: false,
    );
    await c.save(page);
    final word = db.words.values.single.single;
    expect(word.exampleSentence, 'He goes to school.');
    expect(word.sentenceBlankAnswer, 'goes');
    expect(word.exampleSentenceTranslation, isNull);
    expect(word.additionalMeanings, isEmpty);
    expect(db.draft!.pages.single.saveTranslations, isFalse);
  });

  test('미완성 필드를 제외하기 전에는 확정 저장하지 않는다', () async {
    await c.start(name: '검토', batch: false);
    final invalid = PhotoImportEntry(
      word: '',
      printedMeanings: [],
      suggestedMeanings: [],
      uncertain: true,
    );
    final page = PhotoImportPage(
      id: 'p',
      path: 'a.jpg',
      entries: [invalid],
      status: PhotoPageStatus.review,
    );
    c.job!.pages.add(page);
    await c.save(page);
    expect(db.words, isEmpty);
    expect(c.error, isNotNull);
    await c.editEntry(page, invalid, included: false);
    await c.save(page);
    expect(page.status, PhotoPageStatus.excluded);
    expect(db.words, isEmpty);
  });
}
