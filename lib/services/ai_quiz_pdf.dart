import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/ai_quiz_model.dart';
import 'exam_pdf_layout.dart';

/// One bounded export part. Reading sections larger than the limit repeat their
/// passage in the next part, without dropping or duplicating any questions.
class AiQuizPdfPart {
  const AiQuizPdfPart(this.questions, this.questionOffset);

  final List<AiQuestion> questions;
  final int questionOffset;
}

List<AiQuizPdfPart> splitAiQuizPdfParts(
  List<AiQuestion> questions, {
  int questionsPerPart = 40,
}) {
  if (questionsPerPart < 1) {
    throw ArgumentError.value(questionsPerPart, 'questionsPerPart');
  }
  final parts = <AiQuizPdfPart>[];
  var chunk = <AiQuestion>[];
  var chunkCount = 0;
  var offset = 0;

  void flush() {
    if (chunk.isEmpty) return;
    parts.add(AiQuizPdfPart(chunk, offset));
    offset += chunkCount;
    chunk = [];
    chunkCount = 0;
  }

  void add(AiQuestion question, int count) {
    if (chunkCount + count > questionsPerPart) flush();
    chunk.add(question);
    chunkCount += count;
  }

  for (final question in questions) {
    if (question.type != 'reading_section') {
      add(question, 1);
      continue;
    }
    final children = question.questions ?? const <AiReadingSubQuestion>[];
    if (children.length <= questionsPerPart) {
      if (children.isNotEmpty) add(question, children.length);
      continue;
    }
    for (var start = 0; start < children.length; start += questionsPerPart) {
      final end = (start + questionsPerPart).clamp(0, children.length);
      final section = AiQuestion.fromJson({
        ...question.toJson(),
        'questions':
            children.sublist(start, end).map((q) => q.toJson()).toList(),
      });
      add(section, end - start);
    }
  }
  flush();
  if (parts.isEmpty) throw ArgumentError('PDF로 내보낼 문제가 없습니다.');
  return parts;
}

/// Contains only isolate-sendable data. Fonts are loaded on the UI isolate;
/// layout, font subsetting and PDF encoding run on a worker isolate.
class AiQuizPdfRequest {
  const AiQuizPdfRequest({
    required this.title,
    required this.part,
    required this.regularFont,
    required this.boldFont,
    required this.includeAnswers,
    this.twoColumnPdf = false,
  });

  final String title;
  final AiQuizPdfPart part;
  final ByteData regularFont;
  final ByteData boldFont;
  final bool includeAnswers;
  final bool twoColumnPdf;
}

class AiQuizPdfFile {
  const AiQuizPdfFile(this.name, this.bytes);

  final String name;
  final Uint8List bytes;
}

/// Top-level compute callback: no rootBundle, platform channels or UI objects.
Future<List<AiQuizPdfFile>> generateAiQuizPdfPart(
  AiQuizPdfRequest request,
) async {
  final cleanedTitle = request.title.trim();
  final title = cleanedTitle.isEmpty ? 'AI 퀴즈' : cleanedTitle;
  final fileName = title.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
  final files = <AiQuizPdfFile>[
    AiQuizPdfFile('$fileName.pdf', await _render(request, title, false)),
  ];
  if (request.includeAnswers) {
    files.add(
      AiQuizPdfFile(
        '${fileName}_answers.pdf',
        await _render(request, '$title - 정답', true),
      ),
    );
  }
  return files;
}

Future<Uint8List> _render(
  AiQuizPdfRequest request,
  String title,
  bool answers,
) async {
  final pdf = pw.Document();
  const margin = 36.0;
  const footerHeight = 18.0;
  final contentWidth = PdfPageFormat.a4.width - margin * 2;

  pw.Widget header() => pw.Padding(
    padding: const pw.EdgeInsets.only(bottom: 12),
    child: pw.Text(
      title,
      maxLines: 2,
      overflow: pw.TextOverflow.clip,
      style: pw.TextStyle(fontSize: 17, fontWeight: pw.FontWeight.bold),
    ),
  );

  pdf.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(margin),
      theme: pw.ThemeData.withFont(
        base: pw.Font.ttf(request.regularFont),
        bold: pw.Font.ttf(request.boldFont),
      ),
      header: (_) => header(),
      footer:
          (context) => pw.SizedBox(
            height: footerHeight,
            child: pw.Align(
              alignment: pw.Alignment.bottomRight,
              child: pw.Text(
                '${context.pageNumber} / ${context.pagesCount}',
                style: const pw.TextStyle(
                  fontSize: 9,
                  color: PdfColors.grey600,
                ),
              ),
            ),
          ),
      build: (context) {
        final measuredHeader =
            header()
              ..layout(context, pw.BoxConstraints(maxWidth: contentWidth));
        final contentHeight =
            PdfPageFormat.a4.height -
            margin * 2 -
            measuredHeader.box!.height -
            footerHeight;
        return _content(
          request.part,
          answers,
          context,
          contentWidth,
          contentHeight,
          request.twoColumnPdf,
        );
      },
    ),
  );
  return pdf.save();
}

List<pw.Widget> _content(
  AiQuizPdfPart part,
  bool answers,
  pw.Context context,
  double contentWidth,
  double contentHeight,
  bool twoColumnPdf,
) {
  final widgets = <pw.Widget>[];
  var number = part.questionOffset;

  void addBlock(List<pw.Widget> destination, List<pw.Widget> children) {
    // Measure with the same font, width and header/footer allowance as the real
    // page. Only blocks that fit a completely fresh page may be inseparable.
    // Oversized blocks remain direct, spanning MultiPage children.
    final column = pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: children,
    )..layout(context, pw.BoxConstraints(maxWidth: contentWidth));
    if (column.box!.height <= contentHeight - 1) {
      destination.add(pw.Inseparable(child: column));
    } else {
      destination.addAll(children);
    }
  }

  final columnItems = <pw.Widget>[];
  void flushColumn() {
    if (columnItems.isEmpty) return;
    if (widgets.isNotEmpty) widgets.add(pw.NewPage());
    widgets.addAll(
      examColumnPages(columnItems, context, contentWidth, contentHeight),
    );
    columnItems.clear();
  }

  void addQuestion({
    required String question,
    required List<String> options,
    required String answer,
    String? explanation,
    String? script,
    List<pw.Widget>? section,
  }) {
    number++;
    void append(
      List<pw.Widget> target,
      void Function(List<pw.Widget>, List<pw.Widget>) keepTogether,
    ) {
      _appendQuestion(
        target,
        number: number,
        question: question,
        options: options,
        answer: answer,
        explanation: explanation,
        answers: answers,
        script: script,
        keepTogether: keepTogether,
      );
    }

    if (twoColumnPdf) {
      final parts = <pw.Widget>[];
      append(parts, (target, children) => target.addAll(children));
      final column = pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: parts,
      )..layout(
        context,
        pw.BoxConstraints(maxWidth: contentWidth / 2 - examColumnPadding * 2),
      );
      if (column.box!.height + examColumnPadding * 2 < contentHeight - 1) {
        columnItems.add(column);
        return;
      }
      flushColumn();
    }
    append(section ?? widgets, addBlock);
  }

  for (final question in part.questions) {
    if (question.type == 'reading_section') {
      // 여러 문제가 공유하는 독해 지문은 한 줄 전체 너비를 사용한다.
      flushColumn();
      final section = twoColumnPdf ? widgets : <pw.Widget>[];
      if (question.passage?.isNotEmpty ?? false) {
        addBlock(section, [
          pw.Text(
            '읽기 지문',
            style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 6),
          _text(question.passage!),
          pw.SizedBox(height: 12),
        ]);
      }
      for (final child in question.questions ?? <AiReadingSubQuestion>[]) {
        addQuestion(
          question: child.question,
          options: child.options,
          answer: child.answer,
          explanation: child.explanation,
          section: section,
        );
      }
      if (twoColumnPdf) {
        flushColumn();
      } else {
        // 짧은 독해는 지문과 문제를 같은 페이지에서 볼 수 있게 한다.
        addBlock(widgets, section);
      }
    } else {
      addQuestion(
        question: question.question ?? '',
        options: question.options ?? const [],
        answer: question.answer ?? '',
        explanation: question.explanation,
        script: question.script,
      );
    }
  }
  flushColumn();
  return widgets;
}

void _appendQuestion(
  List<pw.Widget> widgets, {
  required int number,
  required String question,
  required List<String> options,
  required String answer,
  required String? explanation,
  required bool answers,
  required void Function(List<pw.Widget>, List<pw.Widget>) keepTogether,
  String? script,
}) {
  final core = <pw.Widget>[
    _text('${examNumber(number)}    $question', bold: true),
    pw.SizedBox(height: 6),
  ];
  for (var index = 0; index < options.length; index++) {
    final correct = answers && options[index] == answer;
    core.add(
      _text(
        '${index + 1}) ${options[index]}${correct ? ' (정답)' : ''}',
        color: correct ? examAccent : PdfColors.black,
      ),
    );
    core.add(pw.SizedBox(height: 3));
  }
  core.add(pw.SizedBox(height: 6));
  core.add(
    _text(
      answers ? '정답: $answer' : '정답: ________________',
      color: answers ? examAccent : PdfColors.grey700,
    ),
  );
  final block = <pw.Widget>[];
  if (script?.isNotEmpty ?? false) {
    keepTogether(block, [_text('듣기 지문: $script'), pw.SizedBox(height: 8)]);
  }
  // Even if an explanation or listening script spans several pages, preserve
  // the question and its choices as a separate bounded unit whenever it fits.
  keepTogether(block, core);
  if (answers && (explanation?.isNotEmpty ?? false)) {
    keepTogether(block, [
      pw.SizedBox(height: 4),
      _text('해설: $explanation', color: PdfColors.blueGrey),
    ]);
  }
  block.add(pw.Divider(height: 20, color: PdfColors.grey400));
  keepTogether(widgets, block);
}

// When a block is taller than a complete page these remain direct MultiPage
// children. Spanning text lets a long passage, option or explanation continue
// instead of being forced into an oversized inseparable table cell.
pw.Widget _text(
  String value, {
  bool bold = false,
  PdfColor color = PdfColors.black,
}) => pw.Text(
  value,
  overflow: pw.TextOverflow.span,
  style: pw.TextStyle(
    fontSize: 11,
    lineSpacing: 3,
    fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
    color: color,
  ),
);
