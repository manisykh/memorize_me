import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

const examInk = PdfColor.fromInt(0xff172e43);
const examAccent = PdfColor.fromInt(0xff12665f);
const examMargin = 36.0;
const examFooterHeight = 26.0;

String examNumber(int n) => n.toString().padLeft(2, '0');

// 일반·AI 시험지에서 같은 인쇄 영역을 쓰도록 머리말을 한곳에서 구성한다.
pw.Widget examHeader(
  String title,
  String date,
  bool answers,
  pw.MemoryImage? logo,
  String school,
) {
  pw.Widget label(String value, double size, {PdfColor color = examInk}) =>
      pw.Text(
        value,
        maxLines: 2,
        overflow: pw.TextOverflow.clip,
        style: pw.TextStyle(
          fontSize: size,
          color: color,
          fontWeight: pw.FontWeight.bold,
        ),
      );
  return pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      pw.Row(
        children: [
          pw.Container(width: 4, height: 12, color: examAccent),
          pw.SizedBox(width: 7),
          label(answers ? 'ANSWER KEY' : 'ASSESSMENT', 9, color: examAccent),
          pw.SizedBox(width: 12),
          pw.Expanded(
            child: pw.Align(
              alignment: pw.Alignment.centerRight,
              child: label(school, 10),
            ),
          ),
          if (logo != null) ...[
            pw.SizedBox(width: 7),
            pw.Image(logo, width: 22, height: 22, fit: pw.BoxFit.contain),
          ],
        ],
      ),
      pw.SizedBox(height: 7),
      label(title, 19),
      pw.SizedBox(height: 9),
      pw.Container(height: 1.6, color: examInk),
      if (!answers)
        pw.Padding(
          padding: const pw.EdgeInsets.symmetric(vertical: 10),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              label(date, 10),
              label('반   ______________', 10),
              label('이름   ___________________', 10),
              label('점수   ______ / ______', 10),
            ],
          ),
        ),
      if (!answers) pw.Container(height: .5, color: PdfColors.grey400),
      pw.SizedBox(height: 12),
    ],
  );
}

pw.Widget examFooter(pw.Context context) => pw.Container(
  height: examFooterHeight,
  alignment: pw.Alignment.bottomRight,
  child: pw.Text(
    '${examNumber(context.pageNumber)}   /   ${examNumber(context.pagesCount)}',
    style: const pw.TextStyle(fontSize: 9, color: examInk),
  ),
);

const examColumnPadding = 10.0;

// 실제 글꼴로 높이를 재어 한 페이지의 왼쪽 열부터 순서대로 채운다.
List<pw.Widget> examColumnPages(
  List<pw.Widget> items,
  pw.Context context,
  double contentWidth,
  double contentHeight,
) {
  final columnWidth = contentWidth / 2;
  final heights = [
    for (final item in items)
      (item..layout(
                context,
                pw.BoxConstraints(
                  maxWidth: columnWidth - examColumnPadding * 2,
                ),
              ))
              .box!
              .height +
          8,
  ];
  final pages = <pw.Widget>[];
  var start = 0;
  final capacity = contentHeight - examColumnPadding * 2 - 2;
  while (start < items.length) {
    var end = start;
    var leftHeight = 0.0;
    while (end < items.length && leftHeight + heights[end] <= capacity) {
      leftHeight += heights[end++];
    }
    if (end == start) {
      // 한 열보다 긴 문항은 전체 너비에서 페이지를 나눌 수 있게 한다.
      if (pages.isNotEmpty) pages.add(pw.NewPage());
      pages.add(items[start++]);
      continue;
    }
    var rightHeight = 0.0;
    while (end < items.length && rightHeight + heights[end] <= capacity) {
      rightHeight += heights[end++];
    }
    var split = start;
    var balance = 0.0;
    final total = leftHeight + rightHeight;
    while (split < end && balance + heights[split] <= total / 2) {
      balance += heights[split++];
    }
    if (split < end &&
        balance + heights[split] <= capacity &&
        (split == start ||
            (total / 2 - balance) > (balance + heights[split] - total / 2))) {
      balance += heights[split++];
    }
    while (total - balance > capacity && split < end) {
      balance += heights[split++];
    }
    if (pages.isNotEmpty) pages.add(pw.NewPage());
    pw.Widget column(int from, int to) => pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        for (var i = from; i < to; i++) ...[items[i], pw.SizedBox(height: 8)],
      ],
    );
    pages.add(examColumnRow(column(start, split), column(split, end)));
    start = end;
  }
  return pages;
}

// 표의 한 행으로 묶으면 페이지가 넘어가도 두 문항과 가운데 선이 함께 이동한다.
pw.Widget examColumnRow(pw.Widget left, pw.Widget? right) => pw.Table(
  defaultColumnWidth: const pw.FlexColumnWidth(),
  border: const pw.TableBorder(
    verticalInside: pw.BorderSide(color: PdfColors.grey500, width: .6),
    bottom: pw.BorderSide(color: PdfColors.grey300, width: .4),
  ),
  children: [
    pw.TableRow(
      children: [
        pw.Padding(
          padding: const pw.EdgeInsets.all(examColumnPadding),
          child: left,
        ),
        pw.Padding(
          padding: const pw.EdgeInsets.all(examColumnPadding),
          child: right ?? pw.SizedBox(),
        ),
      ],
    ),
  ],
);
