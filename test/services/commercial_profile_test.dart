import 'dart:io';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:memorize_app/services/database_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memorize_app/config/app_config.dart';
import 'package:memorize_app/services/public_sheets_service.dart';
import 'package:memorize_app/lms/repositories/lms_repository.dart';
import 'package:memorize_app/models/word_model.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.path);
  final String path;
  @override
  Future<String?> getApplicationDocumentsPath() async => path;
}

class _FailSecond extends DatabaseService {
  int calls = 0;
  @override
  Future<void> addWordsInBatch(String dbFileName, List<Word> words) async {
    if (++calls == 2) throw StateError('disk full');
    await super.addWordsInBatch(dbFileName, words);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('SQLite 복원 도중 오류가 발생하면 새 단어장만 되돌린다', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final dir = await Directory.systemTemp.createTemp('restore_test_');
    final prev = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(dir.path);
    final db = DatabaseService();
    final failing = _FailSecond();
    try {
      final repo = LocalLmsRepository(db);
      final book = (
        name: 'test',
        words: [Word(word: 'word', meaning: '단어', srsLevel: 4)],
      );
      await repo.restoreBooks([book]);
      await expectLater(
        LocalLmsRepository(failing).restoreBooks([book, book]),
        throwsStateError,
      );
      final books = await repo.readBooks(await db.getWordbooks());
      expect(books.single.words.single.srsLevel, 4);
    } finally {
      await failing.close();
      await db.close();
      PathProviderPlatform.instance = prev;
      await dir.delete(recursive: true);
    }
  });
  test('기본 상품의 기능 조합', () {
    AppConfig.validate();
    if (AppConfig.profile == 'basic') {
      expect(
        AppConfig.enableGoogleOAuth ||
            AppConfig.enableExamExport ||
            AppConfig.enableAiQuiz,
        isFalse,
      );
    }
    if (AppConfig.profile == 'standard') {
      expect(AppConfig.enableExamExport && !AppConfig.enableAiQuiz, isTrue);
    }
    if (AppConfig.profile == 'premium') expect(AppConfig.enableAiQuiz, isTrue);
  });
  test('링크 종류와 시트 탭 유지', () {
    final link = PublicSheetsService.csvUri(
      'https://docs.google.com/spreadsheets/d/ABC/edit#gid=23',
    );
    expect(link.path, '/spreadsheets/d/ABC/export');
    expect(link.queryParameters['gid'], '23');
    final pub = PublicSheetsService.csvUri(
      'https://docs.google.com/spreadsheets/d/e/ABC/pubhtml?gid=42',
    );
    expect(pub.path, '/spreadsheets/d/e/ABC/pub');
    expect(pub.queryParameters['output'], 'csv');
    expect(
      () =>
          PublicSheetsService.csvUri('https://example.org/spreadsheets/d/ABC'),
      throwsFormatException,
    );
  });
  test('복원 시 기존 단어장을 유지하고 복습 상태와 추가 뜻을 보존', () {
    final word = Word(
      id: 42,
      word: 'test',
      meaning: '시험',
      additionalMeanings: ['검사'],
      srsLevel: 3,
      incorrectCount: 4,
    );
    final output = decodeBooks(
      encodeBooks([
        (name: 'A', words: [word]),
      ]),
      {'A'},
    );
    expect(output.single.name, 'A (복원)');
    expect(output.single.words.single.toMapForInsert(), word.toMapForInsert());
    expect(output.single.words.single.id, isNull);
    expect(() => decodeBooks('{}', {}), throwsFormatException);
    expect(
      () => decodeBooks('{"version":1,"books":[{}]}', {}),
      throwsFormatException,
    );
  });
}
