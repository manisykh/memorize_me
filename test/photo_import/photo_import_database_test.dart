import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:memorize_app/models/photo_import_job.dart';
import 'package:memorize_app/models/word_model.dart';
import 'package:memorize_app/models/wordbook_model.dart';
import 'package:memorize_app/services/database_service.dart';

class TestPaths extends PathProviderPlatform {
  TestPaths(this.path);
  final String path;
  @override
  Future<String?> getApplicationDocumentsPath() async => path;
  @override
  Future<String?> getApplicationSupportPath() async => path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late DatabaseService db;
  late PhotoImportJob job;
  late PhotoImportPage page;
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('photo_word_db_');
    PathProviderPlatform.instance = TestPaths(directory.path);
    db = DatabaseService();
    page = PhotoImportPage(
      id: 'p1',
      path: 'photo.jpg',
      status: PhotoPageStatus.review,
    );
    job = PhotoImportJob(
      id: 'job1',
      name: '사진 단어장',
      dbFileName: 'photo.db',
      isNew: true,
      pages: [page],
    );
  });
  tearDown(() async {
    await db.close();
    await directory.delete(recursive: true);
  });

  test('같은 페이지 재시도·동시 탭에도 단어가 한 번만 저장된다', () async {
    final counts = await Future.wait([
      db.savePhotoImportPage(job, page, [Word(word: 'apple', meaning: '사과')]),
      db.savePhotoImportPage(job, page, [Word(word: 'apple', meaning: '사과')]),
    ]);
    expect(counts, [1, 1]);
    expect(await db.getAllWords(job.dbFileName), hasLength(1));
    expect(await db.photoImportReceipts(job), {'p1': 1});
  });

  test('대소문자·공백 중복과 페이지 내 중복을 제외하고 SRS를 보존한다', () async {
    final book = await db.addWordbook(
      Wordbook(
        name: '기존',
        dbFileName: 'existing.db',
        source: WordbookSource.manual,
      ),
    );
    final original = Word(
      word: 'Apple',
      meaning: '기존 뜻',
      srsLevel: 4,
      incorrectCount: 3,
      correctStreak: 2,
    );
    await db.addWord(book.dbFileName, original);
    final existingJob = PhotoImportJob(
      id: 'j',
      name: book.name,
      dbFileName: book.dbFileName,
      isNew: false,
    );
    expect(
      await db.savePhotoImportPage(existingJob, page, [
        Word(word: ' apple ', meaning: '변경된 뜻'),
        Word(word: 'banana', meaning: '바나나'),
        Word(word: 'BANANA', meaning: '중복'),
      ]),
      1,
    );
    final words = await db.getAllWords(book.dbFileName);
    final apple = words.singleWhere((w) => w.word == 'Apple');
    expect(apple.meaning, '기존 뜻');
    expect(apple.srsLevel, 4);
    expect(apple.incorrectCount, 3);
    expect(apple.correctStreak, 2);
    expect(words, hasLength(2));
  });

  test('DB 삽입 도중 실패하면 단어와 영수증이 함께 롤백된다', () async {
    await db.ensureWordbookDatabase(job.dbFileName);
    final sql = await databaseFactory.openDatabase(
      p.join(directory.path, job.dbFileName),
    );
    await sql.execute(
      "CREATE TRIGGER fail_photo BEFORE INSERT ON words WHEN NEW.word = 'fail' BEGIN SELECT RAISE(ABORT, 'fixture'); END",
    );
    await expectLater(
      db.savePhotoImportPage(job, page, [
        Word(word: 'apple', meaning: '사과'),
        Word(word: 'fail', meaning: '실패'),
      ]),
      throwsA(anything),
    );
    expect(await db.getAllWords(job.dbFileName), isEmpty);
    expect(await db.photoImportReceipts(job), isEmpty);
    await sql.execute('DROP TRIGGER fail_photo');
    expect(
      await db.savePhotoImportPage(job, page, [
        Word(word: 'apple', meaning: '사과'),
      ]),
      1,
    );
  });

  test('단어 확정 후 meta 갱신 전 종료해도 새 단어장 등록을 복구한다', () async {
    await db.storePhotoImportJob(job);
    await db.savePhotoImportPage(job, page, [
      Word(word: 'apple', meaning: '사과'),
    ]);
    expect(await db.getWordbooks(), isEmpty);
    await db.close();
    db = DatabaseService();
    final restored = (await db.loadPhotoImportJob())!;
    final receipts = await db.photoImportReceipts(restored);
    restored.pages.single.status = PhotoPageStatus.saved;
    restored.pages.single.savedCount = receipts['p1']!;
    await db.registerPhotoImportTarget(restored);
    await db.registerPhotoImportTarget(restored);
    expect(await db.getWordbooks(), hasLength(1));
    expect((await db.loadPhotoImportJob())!.savedCount, 1);
    expect(
      await db.savePhotoImportPage(restored, restored.pages.single, [
        Word(word: 'apple', meaning: '사과'),
      ]),
      1,
    );
  });

  test('작업 삭제는 기존 단어장과 저장한 단어를 삭제하지 않는다', () async {
    await db.savePhotoImportPage(job, page, [
      Word(word: 'apple', meaning: '사과'),
    ]);
    await db.registerPhotoImportTarget(job);
    await db.clearPhotoImportJob();
    await db.removeEmptyPhotoImportDatabase(job);
    expect(await db.getAllWords(job.dbFileName), hasLength(1));
    expect(await db.getWordbooks(), hasLength(1));
  });

  test('빈칸을 채운 예문과 해석을 플래시카드 필드에 저장한다', () async {
    final entry = PhotoImportEntry(
      word: 'go',
      printedMeanings: ['가다'],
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
    await db.savePhotoImportPage(job, page, [entry.toWord()]);
    final saved = (await db.getAllWords(job.dbFileName)).single;
    expect(saved.exampleSentence, 'He goes to school.');
    expect(saved.exampleSentenceTranslation, '그는 학교에 간다.');
    expect(saved.sentenceBlankAnswer, 'goes');
  });

  test('기존 v6/v9 DB에서 새 테이블만 추가하고 학습 데이터를 유지한다', () async {
    await db.storePhotoImportJob(job);
    await db.addWord(
      job.dbFileName,
      Word(word: 'apple', meaning: '사과', srsLevel: 3),
    );
    await db.close();
    final meta = await databaseFactory.openDatabase(
      p.join(directory.path, 'meta.db'),
    );
    await meta.execute('DROP TABLE photo_import_draft');
    await meta.setVersion(6);
    await meta.close();
    final words = await databaseFactory.openDatabase(
      p.join(directory.path, job.dbFileName),
    );
    await words.execute('DROP TABLE photo_import_commits');
    await words.setVersion(9);
    await words.close();
    db = DatabaseService();
    expect(await db.loadPhotoImportJob(), isNull);
    expect((await db.getAllWords(job.dbFileName)).single.srsLevel, 3);
    expect(
      await db.savePhotoImportPage(job, page, [
        Word(word: 'banana', meaning: '바나나'),
      ]),
      1,
    );
  });
}
