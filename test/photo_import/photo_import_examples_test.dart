import 'dart:convert';

import 'package:camera/camera.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memorize_app/models/photo_import_job.dart';
import 'package:memorize_app/screens/photo_capture_screen.dart';
import 'package:memorize_app/services/photo_word_ai_service.dart';

List<PhotoImportEntry> exampleEntries() => PhotoWordAiService.parse(
  jsonEncode({
    'entries': [
      {
        'word': 'go',
        'printed_meanings': ['가다', '이동하다'],
        'suggested_meanings': [],
        'uncertain': false,
        'examples': [
          {
            'original_sentence': 'He ____ to school.',
            'translation': '그는 학교에 간다.',
            'blank_answer': 'goes',
            'uncertain': false,
          },
          {
            'original_sentence': 'We go home.',
            'translation': '우리는 집에 간다.',
            'blank_answer': '',
            'uncertain': false,
          },
        ],
      },
    ],
  }),
);

void main() {
  test('전면 카메라가 먼저 나열되어도 실제 후면 카메라를 선택한다', () {
    const front = CameraDescription(
      name: 'front',
      lensDirection: CameraLensDirection.front,
      sensorOrientation: 90,
    );
    const rear = CameraDescription(
      name: 'rear',
      lensDirection: CameraLensDirection.back,
      sensorOrientation: 90,
    );
    expect(rearPhotoCamera([front, rear]), rear);
    expect(rearPhotoCamera([front]), isNull);
  });

  test('인쇄된 뜻과 모든 예문·해석을 가져오고 단일 빈칸은 알맞은 형태로 채운다', () {
    final entry = exampleEntries().single;
    expect(entry.printedMeanings, ['가다', '이동하다']);
    expect(entry.examples, hasLength(2));
    expect(entry.examples.first.originalSentence, 'He ____ to school.');
    expect(entry.examples.first.sentence, 'He goes to school.');
    final word = entry.toWord();
    expect(word.exampleSentence, 'He goes to school.');
    expect(word.exampleSentenceTranslation, '그는 학교에 간다.');
    expect(word.sentenceBlankAnswer, 'goes');
  });

  test('여러 빈칸이나 불확실한 빈칸을 동일한 단어로 무조건 채우지 않는다', () {
    final multi = PhotoImportExample(
      originalSentence: '____ and ____',
      word: 'go',
      blankAnswer: 'go',
    );
    expect(multi.sentence, '____ and ____');
    final uncertain = PhotoImportExample(
      originalSentence: 'He ____ to school.',
      word: 'go',
      uncertain: true,
    );
    expect(uncertain.sentence, 'He ____ to school.');
    final entry = PhotoImportEntry(
      word: 'go',
      printedMeanings: ['가다'],
      suggestedMeanings: [],
      examples: [multi],
    );
    expect(entry.validForImport(includeExamples: true), isFalse);
    expect(entry.validForImport(includeExamples: false), isTrue);
  });

  test('대표 예문 선택과 추가 뜻·예문·해석 저장 옵션을 적용한다', () {
    final entry = exampleEntries().single..selectedExampleIndex = 1;
    final selected = entry.toWord(
      includeTranslations: false,
      includeAdditionalMeanings: false,
    );
    expect(selected.meaning, '가다');
    expect(selected.additionalMeanings, isEmpty);
    expect(selected.exampleSentence, 'We go home.');
    expect(selected.exampleSentenceTranslation, isNull);
    final without = entry.toWord(includeExamples: false);
    expect(without.exampleSentence, isNull);
    expect(without.exampleSentenceTranslation, isNull);
    expect(without.sentenceBlankAnswer, isNull);
    entry.selectedExampleIndex = -1;
    expect(entry.toWord().exampleSentence, isNull);
    expect(entry.examples, hasLength(2));
  });

  test('예문 수정·대표 선택·사진별 저장 옵션을 재시작 후 복원한다', () {
    final entry = exampleEntries().single..selectedExampleIndex = 1;
    entry.examples[1].sentence = 'We go home together.';
    final page = PhotoImportPage(
      id: 'p',
      path: 'a.jpg',
      entries: [entry],
      saveTranslations: false,
      saveAdditionalMeanings: false,
    );
    final job = PhotoImportJob(
      id: 'j',
      name: '예문',
      dbFileName: 'j.db',
      isNew: true,
      pages: [page],
    );
    final restored = PhotoImportJob.decode(job.encode()).pages.single;
    expect(restored.entries.single.selectedExampleIndex, 1);
    expect(
      restored.entries.single.selectedExample!.sentence,
      'We go home together.',
    );
    expect(
      restored.entries.single.examples.first.originalSentence,
      'He ____ to school.',
    );
    expect(restored.saveTranslations, isFalse);
    expect(restored.saveAdditionalMeanings, isFalse);
  });

  test('업데이트 전에 보관한 예문 없는 작업도 읽을 수 있다', () {
    final entry = PhotoImportEntry.fromJson({
      'word': 'apple',
      'printedMeanings': ['사과'],
      'suggestedMeanings': [],
      'uncertain': false,
      'included': true,
      'meanings': '사과',
    });
    expect(entry.examples, isEmpty);
    expect(entry.toWord().exampleSentence, isNull);
    final pageJson =
        PhotoImportPage(id: 'p', path: 'a.jpg').toJson()
          ..remove('saveExamples')
          ..remove('saveTranslations')
          ..remove('saveAdditionalMeanings');
    expect(PhotoImportPage.fromJson(pageJson).saveExamples, isTrue);
  });

  test('예문을 수정해 단어가 사라지면 과거 빈칸 정답을 저장하지 않는다', () {
    final entry = exampleEntries().single;
    entry.examples.first.sentence = 'He walks to school.';
    expect(entry.toWord().sentenceBlankAnswer, isNull);
  });
}
