import 'dart:convert';
import 'public_sheets_service.dart';

import 'package:archive/archive.dart';
import 'package:csv/csv.dart';
import 'package:excel/excel.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

import '../models/word_model.dart';
import '../widgets/word_import_mapping_dialog.dart';
import 'word_data_parser.dart';

class LocalWordFileImport {
  const LocalWordFileImport({
    required this.fileName,
    required this.fileType,
    required this.words,
  });

  final String fileName;
  final String fileType;
  final List<Word> words;
}

class LocalWordFileService {
  const LocalWordFileService();

  Future<LocalWordFileImport?> pickAndPreview(BuildContext context) async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['csv', 'xlsx'],
      withData: true,
    );
    if (picked == null || picked.files.isEmpty || !context.mounted) return null;

    final file = picked.files.single;
    final extension = p.extension(file.name).toLowerCase();
    final bytes = file.bytes;
    if (bytes == null) throw StateError('선택한 파일을 읽을 수 없습니다.');

    final sheets = <String, List<List<Object?>>>{};
    if (extension == '.csv') {
      final source = await _decodeCsv(bytes);
      sheets['CSV'] = const CsvToListConverter(eol: '\n').convert(source);
    } else {
      sheets.addAll(parseXlsx(bytes));
    }

    if (!context.mounted) return null;
    return preview(context,sheets,p.basenameWithoutExtension(file.name),extension == '.xlsx' ? 'xlsx' : 'csv');
  }

  Future<LocalWordFileImport?> publicSheet(BuildContext context, String url) async {
    final rows = await PublicSheetsService.read(url);
    if (!context.mounted) return null;
    return preview(context, {'Sheet':rows},'Google Sheets','publicSheet');
  }

  Future<LocalWordFileImport?> preview(BuildContext context,Map<String,List<List<Object?>>> sheets,String name,String type) async {
    if (sheets.isEmpty) throw StateError('가져올 수 있는 데이터가 없습니다.');
    if (!context.mounted) return null;
    final selection = await showWordImportMappingDialog(context, sheets: sheets);
    if (selection == null) return null;

    final rows = sheets[selection.sheetName] ?? const <List<Object?>>[];
    final words = WordDataParser.parseMappedRows(
      rows,
      wordColumn: selection.mapping.wordColumn,
      primaryMeaningColumn: selection.mapping.primaryMeaningColumn,
      additionalMeaningColumns: selection.mapping.additionalMeaningColumns,
      skipHeader: selection.mapping.skipHeader,
    );

    return LocalWordFileImport(
      fileName: name,
      fileType: type,
      words: words,
    );
  }

  Map<String, List<List<Object?>>> parseXlsx(List<int> bytes) {
    final workbook = Excel.decodeBytes(_normalizeWorkbookTargets(bytes));
    return {
      for (final entry in workbook.tables.entries)
        if (entry.value.rows.isNotEmpty)
          entry.key:
              entry.value.rows
                  .map(
                    (row) =>
                        row
                            .map<Object?>((cell) => cell?.value?.toString())
                            .toList(),
                  )
                  .toList(),
    };
  }

  List<int> _normalizeWorkbookTargets(List<int> bytes) {
    final archive = ZipDecoder().decodeBytes(bytes);
    const relationsPath = 'xl/_rels/workbook.xml.rels';
    final relations = archive.findFile(relationsPath);
    if (relations == null) {
      throw const FormatException('XLSX 통합문서 정보를 찾을 수 없습니다.');
    }
    final document = XmlDocument.parse(
      utf8.decode(relations.content as List<int>),
    );
    var changed = false;
    for (final relation in document.findAllElements('Relationship')) {
      final type = relation.getAttribute('Type')?.split('/').last;
      if (!const {'worksheet', 'styles', 'sharedStrings'}.contains(type) ||
          relation.getAttribute('TargetMode') == 'External') {
        continue;
      }
      final target = relation.getAttribute('Target');
      if (target == null) continue;
      // excel 4.x는 시트 경로 앞에 xl/을 붙여 절대 경로를 잘못 읽습니다.
      // 파일의 셀·서식은 그대로 두고 관계 경로만 라이브러리가 읽는 형태로 바꿉니다.
      final absolute = p.posix.normalize(
        target.startsWith('/')
            ? target.substring(1)
            : p.posix.join('xl', target),
      );
      if (archive.findFile(absolute) == null) {
        throw const FormatException('XLSX에서 참조하는 시트 또는 서식 파일을 찾을 수 없습니다.');
      }
      final relative = p.posix.relative(absolute, from: 'xl');
      if (relative == target) continue;
      relation.setAttribute('Target', relative);
      changed = true;
    }
    if (!changed) return bytes;
    final content = utf8.encode(document.toXmlString());
    archive.addFile(ArchiveFile(relationsPath, content.length, content));
    return ZipEncoder().encode(archive) ??
        (throw const FormatException('XLSX 시트 정보를 처리하지 못했습니다.'));
  }

  Future<String> _decodeCsv(List<int> bytes) async {
    try {
      return utf8.decode(bytes);
    } catch (_) {
      return utf8.decode(bytes, allowMalformed: true);
    }
  }
}
