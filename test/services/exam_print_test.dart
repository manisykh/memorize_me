import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memorize_app/models/word_model.dart';
import 'package:memorize_app/models/ai_quiz_model.dart';
import 'package:memorize_app/providers/settings_provider.dart';
import 'package:memorize_app/services/ai_quiz_pdf.dart';
import 'package:memorize_app/services/test_sheet_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final twoColumnPdf in [false, true]) {
    test('${twoColumnPdf ? '2단' : '1단'} 일반·AI 시험지와 정답지를 출력한다', () async {
      SharedPreferences.setMockInitialValues({});
      final dir = await Directory.systemTemp.createTemp('exam_print_');
      addTearDown(() => dir.delete(recursive: true));
      const title = '중등 영어   ·   Week 04';
      final words = {
        'approach': '접근하다',
        'curious': '호기심이 많은',
        'describe': '묘사하다',
        'environment': '환경',
        'familiar': '익숙한',
        'generous': '관대한',
        'improve': '개선하다',
        'journey': '여행',
        'knowledge': '지식',
        'opportunity': '기회',
        'patient': '참을성 있는',
        'recognize': '알아보다',
        'valley': '골짜기',
      };
      await TestSheetService().exportPdf(
        allWords:
            words.entries
                .map((e) => Word(word: e.key, meaning: e.value))
                .toList(),
        settings: AppSettings(
          testTypes: {SelfTestType.wordToMeaning},
          twoColumnPdf: twoColumnPdf,
        ),
        title: title,
        share: false,
        savePath: dir.path,
        openAfterSave: false,
      );
      final bytes = File('${dir.path}/$title.pdf').readAsBytesSync();
      expect(String.fromCharCodes(bytes.take(4)), '%PDF');
      if (twoColumnPdf) {
        await TestSheetService().exportPdf(
          allWords: List.generate(
            101,
            (i) => Word(word: 'word$i', meaning: '뜻 $i'),
          ),
          settings: AppSettings(
            wordCount: 101,
            testTypes: {SelfTestType.wordToMeaning},
            twoColumnPdf: true,
          ),
          title: '여러 페이지',
          share: false,
          savePath: dir.path,
          openAfterSave: false,
        );
        final pdf = latin1.decode(
          File('${dir.path}/여러 페이지.pdf').readAsBytesSync(),
        );
        expect(
          RegExp(r'/Type\s*/Page\b').allMatches(pdf).length,
          greaterThan(2),
        );
      }
      final files = await generateAiQuizPdfPart(
        AiQuizPdfRequest(
          title: '영문법   ·   현재완료',
          part: AiQuizPdfPart([
            AiQuestion(
              type: 'grammar',
              question: 'They have ___ the assignment.',
              options: ['finish', 'finishing', 'finished', 'finishes'],
              answer: 'finished',
            ),
            AiQuestion(
              type: 'grammar',
              question: 'She ___ in Seoul since 2019.',
              options: ['lives', 'has lived', 'is living', 'live'],
              answer: 'has lived',
              explanation: '과거부터 지금까지 계속되는 상태입니다.',
            ),
          ], 0),
          regularFont: await rootBundle.load(
            'assets/fonts/NotoSansKR-Regular.ttf',
          ),
          boldFont: await rootBundle.load('assets/fonts/NotoSansKR-Bold.ttf'),
          includeAnswers: true,
          twoColumnPdf: twoColumnPdf,
          school: 'JH 영어학원',
          logoBytes:
              (await rootBundle.load(
                'assets/icons/icon_1.png',
              )).buffer.asUint8List(),
        ),
      );
      expect(files, hasLength(2));
      for (final file in files) {
        expect(String.fromCharCodes(file.bytes.take(4)), '%PDF');
      }
    });
  }
}
