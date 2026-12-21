import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:memorize_app/config/app_config.dart';
import 'package:memorize_app/models/word_model.dart';
import 'package:memorize_app/providers/settings_provider.dart';
import 'package:memorize_app/services/exam_logo_store.dart';
import 'package:memorize_app/services/test_sheet_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  final logo = image.encodeJpg(image.Image(width: 31, height: 17));

  test('로고 저장과 초기화, 잘못된 이미지가 기존 로고를 덮지 않는지 확인', () async {
    await ExamLogoStore.save(logo);
    await expectLater(
      ExamLogoStore.save(Uint8List.fromList([1, 2, 3])),
      throwsFormatException,
    );
    expect(await ExamLogoStore.read(), orderedEquals(logo));
    await ExamLogoStore.reset();
    expect(await ExamLogoStore.read(), isNull);
  });

  test('PDF 시험지에 저장한 JPEG 로고를 삽입한다', () async {
    final directory = await Directory.systemTemp.createTemp('exam_logo_test_');
    addTearDown(() => directory.delete(recursive: true));
    await ExamLogoStore.save(logo);
    await TestSheetService().exportPdf(
      allWords: [Word(word: 'apple', meaning: '사과')],
      settings: AppSettings(wordCount: 1, exportOption: ExportOption.both),
      title: 'logo-test',
      share: false,
      savePath: directory.path,
      openAfterSave: false,
    );
    final bytes = await File('${directory.path}/logo-test.pdf').readAsBytes();
    expect(
      latin1.decode(bytes).contains(latin1.decode(logo)),
      AppConfig.enableCustomExamHeader,
    );
  });
}
