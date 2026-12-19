// services/csv_service.dart

import 'dart:convert';
import 'dart:io';
import 'platform_files.dart';
import 'package:flutter/foundation.dart' show kIsWeb, Uint8List;
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:csv/csv.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'file_share_service.dart';
import 'database_service.dart';
import 'word_data_parser.dart';

enum ImportOption { append, replace }

class CsvService {
  final DatabaseService _dbService;
  CsvService(this._dbService);

  // importCsv 메서드가 dbFileName을 인자로 받도록 수정
  Future<bool> importCsv(BuildContext context, String dbFileName) async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['csv'],
    );

    if (result != null) {
      final path = result.files.single.path!;
      final csvString = await File(path).readAsString();

      if (context.mounted) {
        final option = await showDialog<ImportOption>(
          context: context,
          builder:
              (context) => AlertDialog(
                title: const Text('가져오기 옵션'),
                content: const Text('기존 단어장을 어떻게 처리할까요?'),
                actions: [
                  OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(ImportOption.append),
                    child: const Text('추가하기'),
                  ),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.error,
                      foregroundColor: Theme.of(context).colorScheme.onError,
                    ),
                    onPressed: () => Navigator.of(context).pop(ImportOption.replace),
                    child: const Text('새로 교체하기'),
                  ),
                ],
              ),
        );

        if (option != null) {
          if (option == ImportOption.replace) {
            // deleteAllWords 호출 시 dbFileName 전달
            await _dbService.deleteAllWords(dbFileName);
          }
          final words = WordDataParser.parseCsv(csvString);

          for (final word in words) {
            // addWord 호출 시 dbFileName 전달
            await _dbService.addWord(dbFileName, word);
          }
          return true;
        }
      }
    }
    return false;
  }

  // exportCsv 메서드가 dbFileName을 인자로 받도록 수정
  Future<void> exportCsv(String dbFileName) async {
    // getAllWords 호출 시 dbFileName 전달
    final words = await _dbService.getAllWords(dbFileName);
    if (words.isEmpty) {
      return;
    }
    final maxAdditionalMeaningCount = words.fold<int>(
      0,
      (max, word) => word.additionalMeanings.length > max ? word.additionalMeanings.length : max,
    );
    final List<List<dynamic>> data = [
      [
        'word',
        'meaning',
        ...List.generate(maxAdditionalMeaningCount, (index) => 'additional meaning ${index + 1}'),
      ],
      ...words.map(
        (word) => [
          word.word,
          word.meaning,
          ...List.generate(
            maxAdditionalMeaningCount,
            (index) =>
                index < word.additionalMeanings.length ? word.additionalMeanings[index] : '',
          ),
        ],
      ),
    ];
    final String csvString = const ListToCsvConverter().convert(data);
    if (kIsWeb) {download('words.csv', Uint8List.fromList(utf8.encode(csvString))); return;}
    final path = '${(await getTemporaryDirectory()).path}/words_export.csv';
    await File(path).writeAsString(csvString);
    await shareStudyFiles([XFile(path)], '내보낸 단어장');
  }
}
