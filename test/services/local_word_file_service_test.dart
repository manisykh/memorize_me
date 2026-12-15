import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memorize_app/services/local_word_file_service.dart';
import 'package:xml/xml.dart';

List<int> _workbook() {
  final workbook = Excel.createExcel();
  workbook['단어장'].appendRow([TextCellValue('단어'), TextCellValue('뜻')]);
  workbook['단어장'].appendRow([TextCellValue('apple'), TextCellValue('사과')]);
  workbook.delete('Sheet1');
  return workbook.save()!;
}

List<int> _retarget(
  List<int> bytes, {
  String prefix = '/xl/',
  bool includeStylesAndStrings = false,
}) {
  final archive = ZipDecoder().decodeBytes(bytes);
  const name = 'xl/_rels/workbook.xml.rels';
  final file = archive.findFile(name)!;
  final xml = XmlDocument.parse(utf8.decode(file.content as List<int>));
  for (final relation in xml.findAllElements('Relationship')) {
    final target = relation.getAttribute('Target');
    final type = relation.getAttribute('Type')?.split('/').last;
    if (target != null &&
        (type == 'worksheet' ||
            (includeStylesAndStrings &&
                const {'styles', 'sharedStrings'}.contains(type)))) {
      relation.setAttribute('Target', '$prefix$target');
    }
  }
  final content = utf8.encode(xml.toXmlString());
  archive.addFile(ArchiveFile(name, content.length, content));
  return ZipEncoder().encode(archive)!;
}

void main() {
  test('통합문서 루트 경로를 사용하는 XLSX에서 단어를 읽는다', () {
    final bytes = _retarget(_workbook());
    final original = List<int>.of(bytes);
    final sheets = const LocalWordFileService().parseXlsx(bytes);
    expect(sheets['단어장']![1], ['apple', '사과']);
    expect(bytes, original);
  });

  test('기존 상대 경로 XLSX도 같은 셀 데이터로 읽는다', () {
    final sheets = const LocalWordFileService().parseXlsx(_workbook());
    expect(sheets['단어장'], [
      ['단어', '뜻'],
      ['apple', '사과'],
    ]);
  });

  test('서식과 공유 문자열도 절대 경로인 XLSX를 읽는다', () {
    final sheets = const LocalWordFileService().parseXlsx(
      _retarget(_workbook(), includeStylesAndStrings: true),
    );
    expect(sheets['단어장']![1], ['apple', '사과']);
  });

  test('상위 폴더를 거치는 상대 시트 경로를 읽는다', () {
    final sheets = const LocalWordFileService().parseXlsx(
      _retarget(_workbook(), prefix: '../xl/'),
    );
    expect(sheets['단어장']![1], ['apple', '사과']);
  });

  test('없는 시트를 참조하면 null 오류 대신 파일 오류를 안내한다', () {
    expect(
      () => const LocalWordFileService().parseXlsx(
        _retarget(_workbook(), prefix: '/missing/'),
      ),
      throwsFormatException,
    );
  });
}
