import 'dart:convert';
import '../../models/word_model.dart';
import '../../models/wordbook_model.dart';
import '../../services/database_service.dart';

typedef BackupBook = ({String name, List<Word> words});

abstract interface class LmsRepository {
  Future<List<BackupBook>> readBooks(List<Wordbook> books);
  Future<void> restoreBooks(List<BackupBook> books);
}

class LocalLmsRepository implements LmsRepository {
  final DatabaseService db;
  LocalLmsRepository(this.db);

  @override
  Future<List<BackupBook>> readBooks(List<Wordbook> books) async => [
    for (final book in books)
      (name: book.name, words: await db.getAllWords(book.dbFileName)),
  ];

  @override
  Future<void> restoreBooks(List<BackupBook> books) async {
    final created = <Wordbook>[];
    try {
      for (final item in books) {
        final book = await db.addWordbook(
          Wordbook(
            name: item.name,
            source: WordbookSource.manual,
            dbFileName:
                'restore_${DateTime.now().microsecondsSinceEpoch}_${created.length}.db',
          ),
        );
        created.add(book);
        await db.addWordsInBatch(book.dbFileName, item.words);
      }
    } catch (_) {
      // 기존 사용자 단어장에는 손대지 않고 이번에 만든 DB만 정리한다.
      for (final book in created.reversed) {
        await db.deleteWordbook(book.id!, book.dbFileName);
      }
      rethrow;
    }
  }
}

String encodeBooks(List<BackupBook> books) => jsonEncode({
  'version': 1,
  'createdAt': DateTime.now().toUtc().toIso8601String(),
  'books': [
    for (final book in books)
      {
        'name': book.name,
        'words': [for (final w in book.words) w.toMapForInsert()],
      },
  ],
});

List<BackupBook> decodeBooks(String input, Set<String> existing) {
  final names = {...existing};
  try {
    final data = jsonDecode(input) as Map<String, dynamic>;
    if (data['version'] != 1 || (data['books'] as List).isEmpty) {
      throw const FormatException();
    }
    return (data['books'] as List).map((book) {
      final name = (book['name'] as String).trim();
      if (name.isEmpty) throw const FormatException();
      var next = name;
      var i = 1;
      while (!names.add(next)) {
        next = i == 1 ? '$name (복원)' : '$name (복원 $i)';
        i++;
      }
      final words =
          (book['words'] as List).map((row) {
            if (row['additionalMeanings'] != null) {
              (jsonDecode(row['additionalMeanings']) as List).cast<String>().toList();
            }
            return Word.fromMap(row as Map<String, dynamic>);
          }).toList();
      return (name: next, words: words);
    }).toList();
  } catch (_) {
    throw const FormatException('손상되었거나 지원하지 않는 백업입니다.');
  }
}
