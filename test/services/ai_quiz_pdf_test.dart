import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memorize_app/models/ai_quiz_model.dart';
import 'package:memorize_app/services/ai_quiz_pdf.dart';
import 'package:memorize_app/services/test_sheet_service.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:share_plus_platform_interface/share_plus_platform_interface.dart';

AiQuestion reading(int count, {String? passage}) => AiQuestion(
  type: 'reading_section',
  passage: passage ?? 'A short reading passage.',
  questions: List.generate(
    count,
    (index) => AiReadingSubQuestion(
      question: 'Reading question ${index + 1}',
      options: const ['apple', 'book', 'cat', 'dog'],
      answer: 'apple',
      explanation: '사과를 뜻하는 단어입니다.',
    ),
  ),
);

AiQuestion vocabulary(int index) => AiQuestion(
  type: 'vocabulary',
  question: 'Vocabulary question $index',
  options: const ['apple', 'book', 'cat', 'dog'],
  answer: 'apple',
);

int countQuestions(AiQuizPdfPart part) =>
    AiQuizResponse(questions: part.questions).answerableQuestionCount;

class _Paths extends PathProviderPlatform {
  _Paths(this.path);
  final String path;
  @override
  Future<String?> getTemporaryPath() async => path;
}

class _Share extends SharePlatform {
  ShareParams? received;
  @override
  Future<ShareResult> share(ShareParams params) async {
    received = params;
    return const ShareResult('', ShareResultStatus.success);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ByteData regular;
  late ByteData bold;
  setUpAll(() async {
    regular = await rootBundle.load('assets/fonts/NotoSansKR-Regular.ttf');
    bold = await rootBundle.load('assets/fonts/NotoSansKR-Bold.ttf');
  });

  test('병합한 일반 문제와 독해는 누락 없이 40문항 이내로 분할한다', () {
    final questions = [
      ...List.generate(35, vocabulary),
      reading(10),
      ...List.generate(40, (i) => vocabulary(i + 35)),
    ];
    final parts = splitAiQuizPdfParts(questions);
    expect(parts.map(countQuestions), [35, 40, 10]);
    expect(parts.map((part) => part.questionOffset), [0, 35, 75]);
    expect(parts.expand((part) => part.questions), orderedEquals(questions));
  });

  test('40문항이 넘는 단일 독해도 지문을 유지하고 모든 하위 문항을 보존한다', () {
    final source = reading(85);
    final parts = splitAiQuizPdfParts([source]);
    expect(parts.map(countQuestions), [40, 40, 5]);
    expect(parts.map((part) => part.questionOffset), [0, 40, 80]);
    expect(
      parts.every((part) => part.questions.single.passage == source.passage),
      isTrue,
    );
    expect(
      parts
          .expand((part) => part.questions.single.questions!)
          .map((q) => q.question),
      source.questions!.map((q) => q.question),
    );
  });

  test('빈 퀴즈는 PDF 공유를 시작하기 전에 거부한다', () {
    expect(() => splitAiQuizPdfParts([]), throwsArgumentError);
    expect(() => splitAiQuizPdfParts([reading(0)]), throwsArgumentError);
  });

  test('한 페이지보다 긴 독해와 하위 30문항을 문제지와 정답지로 생성한다', () async {
    final passage = List.filled(
      140,
      'The researchers analyzed the results carefully.',
    ).join(' ');
    final files = await generateAiQuizPdfPart(
      AiQuizPdfRequest(
        title: '병합한 AI 독해 퀴즈',
        twoColumnPdf: true,
        part: splitAiQuizPdfParts([reading(30, passage: passage)]).single,
        regularFont: regular,
        boldFont: bold,
        includeAnswers: true,
      ),
    ).timeout(const Duration(seconds: 30));
    expect(files, hasLength(2));
    expect(files.last.name, endsWith('_answers.pdf'));
    for (final file in files) {
      final raw = latin1.decode(file.bytes);
      expect(raw, startsWith('%PDF-'));
      expect(RegExp(r'/Type\s*/Page\b').allMatches(raw).length, greaterThan(2));
    }
  });

  test('긴 개별 문제·선택지·해설도 페이지를 넘겨 출력한다', () async {
    final longText = List.filled(180, '설명이 길어도 내용이 잘리면 안 됩니다.').join(' ');
    final files = await generateAiQuizPdfPart(
      AiQuizPdfRequest(
        title: '긴 문항',
        twoColumnPdf: true,
        part: AiQuizPdfPart([
          AiQuestion(
            type: 'grammar',
            script: longText,
            question: longText,
            options: [longText, 'short option'],
            answer: 'short option',
            explanation: longText,
          ),
        ], 40),
        regularFont: regular,
        boldFont: bold,
        includeAnswers: true,
      ),
    ).timeout(const Duration(seconds: 30));
    expect(files, hasLength(2));
    expect(files.every((file) => file.bytes.isNotEmpty), isTrue);
  });

  test('문제만 내보내기는 정답지 파일을 생성하지 않는다', () async {
    final files = await generateAiQuizPdfPart(
      AiQuizPdfRequest(
        title: '문제/연습',
        part: AiQuizPdfPart([vocabulary(1)], 0),
        regularFont: regular,
        boldFont: bold,
        includeAnswers: false,
      ),
    );
    expect(files.single.name, '문제_연습.pdf');
  });

  test('두 줄 제목과 페이지 높이 근처의 문항도 페이지 나누기가 반복되지 않는다', () async {
    final files = await generateAiQuizPdfPart(
      AiQuizPdfRequest(
        title: List.filled(8, '긴 제목이 두 줄에 걸쳐 표시되는 독해 퀴즈').join(' '),
        part: AiQuizPdfPart([
          AiQuestion(
            type: 'grammar',
            question: List.generate(
              42,
              (i) => 'Line $i: 어휘와 문법을 확인하세요.',
            ).join('\n'),
            options: const ['first', 'second', 'third', 'fourth'],
            answer: 'first',
          ),
          vocabulary(2),
        ], 0),
        regularFont: regular,
        boldFont: bold,
        includeAnswers: true,
      ),
    ).timeout(const Duration(seconds: 30));
    expect(files, hasLength(2));
    for (final file in files) {
      final raw = latin1.decode(file.bytes);
      expect(RegExp(r'/Type\s*/Page\b').allMatches(raw).length, greaterThan(1));
    }
  });

  test('미리 보기에서 분할 문제지와 정답지를 공유 없이 읽을 수 있다', () async {
    final directory = await Directory.systemTemp.createTemp('ai-pdf-preview-');
    final previousPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(directory.path);
    addTearDown(() async {
      PathProviderPlatform.instance = previousPaths;
      await directory.delete(recursive: true);
    });

    final files = await TestSheetService()
        .generateAiQuizPdfFiles(
          questions: [reading(41)],
          title: '미리 보기',
          twoColumnPdf: true,
          exportType: PdfExportType.withAnswers,
        )
        .toList();

    expect(files.map((file) => file.name), [
      '미리 보기 (1_2).pdf',
      '미리 보기 (1_2)_answers.pdf',
      '미리 보기 (2_2).pdf',
      '미리 보기 (2_2)_answers.pdf',
    ]);
    for (final file in files) {
      expect(String.fromCharCodes((await file.readAsBytes()).take(4)), '%PDF');
    }
  });

  test('단독 독해의 두 내보내기 옵션과 병합 PDF 공유 중에도 UI 이벤트를 처리한다', () async {
    final directory = await Directory.systemTemp.createTemp('ai-pdf-test-');
    final previousPaths = PathProviderPlatform.instance;
    final previousShare = SharePlatform.instance;
    final share = _Share();
    PathProviderPlatform.instance = _Paths(directory.path);
    SharePlatform.instance = share;
    var ticks = 0;
    final timer = Timer.periodic(
      const Duration(milliseconds: 5),
      (_) => ticks++,
    );
    try {
      final standalone = AiQuizResponse.fromJson(
        AiQuizResponse(
          questions: [
            reading(
              10,
              passage: List.filled(
                140,
                'The researchers analyzed the results carefully.',
              ).join(' '),
            ),
          ],
        ).toJson(),
      );
      for (final mode in PdfExportType.values) {
        share.received = null;
        await TestSheetService()
            .exportAiQuizAsPdf(
              questions: standalone.questions,
              title: '단독 독해 퀴즈',
              exportType: mode,
              share: true,
            )
            .timeout(const Duration(seconds: 40));
        final files = share.received!.files!;
        expect(files, hasLength(mode == PdfExportType.withAnswers ? 2 : 1));
        expect(files.first.name, '단독 독해 퀴즈.pdf');
        for (final file in files) {
          final raw = latin1.decode(await File(file.path).readAsBytes());
          expect(
            RegExp(r'/Type\s*/Page\b').allMatches(raw).length,
            greaterThan(1),
          );
        }
      }
      share.received = null;
      await TestSheetService()
          .exportAiQuizAsPdf(
            questions: [reading(41)],
            title: '합친 퀴즈',
            exportType: PdfExportType.withAnswers,
            share: true,
          )
          .timeout(const Duration(seconds: 40));
      expect(ticks, greaterThan(0));
      expect(share.received!.files, hasLength(4));
      expect(share.received!.files!.map((f) => f.name), [
        '합친 퀴즈 (1_2).pdf',
        '합친 퀴즈 (1_2)_answers.pdf',
        '합친 퀴즈 (2_2).pdf',
        '합친 퀴즈 (2_2)_answers.pdf',
      ]);
      for (final file in share.received!.files!) {
        expect(await File(file.path).length(), greaterThan(100));
      }
    } finally {
      timer.cancel();
      PathProviderPlatform.instance = previousPaths;
      SharePlatform.instance = previousShare;
      await directory.delete(recursive: true);
    }
  });
}
