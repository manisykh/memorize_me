import 'dart:convert';

import 'word_model.dart';

enum PhotoPageStatus { pending, analyzing, review, saved, excluded, failed }

String photoWordKey(String word) => word.trim().toLowerCase();

class PhotoImportExample {
  PhotoImportExample({
    required this.originalSentence,
    required String word,
    this.originalTranslation = '',
    String blankAnswer = '',
    this.uncertain = false,
    String? editedSentence,
    String? editedTranslation,
  }) : blankAnswer =
           blankAnswer.trim().isEmpty
               ? (uncertain ? '' : word.trim())
               : blankAnswer.trim(),
       sentence =
           editedSentence ??
           completeBlank(
             originalSentence,
             blankAnswer.trim().isEmpty
                 ? (uncertain ? '' : word.trim())
                 : blankAnswer.trim(),
           ),
       translation = editedTranslation ?? originalTranslation;

  // 여러 빈칸에 같은 단어를 넣으면 문장이 망가질 수 있어 한 곳만 확실할 때 채웁니다.
  static final blankPattern = RegExp(r'[_＿]{2,}|\(\s*\)|\[\s*\]|□+');
  static String completeBlank(String source, String answer) {
    final blanks = blankPattern.allMatches(source).toList();
    if (blanks.length != 1 || answer.isEmpty) return source;
    return source.replaceRange(blanks.single.start, blanks.single.end, answer);
  }

  final String originalSentence;
  final String originalTranslation;
  final String blankAnswer;
  final bool uncertain;
  String sentence;
  String translation;
  bool get hadBlank => blankPattern.hasMatch(originalSentence);
  bool get needsReview => uncertain || blankPattern.hasMatch(sentence);
  String? get savedBlankAnswer =>
      hadBlank &&
              blankAnswer.isNotEmpty &&
              RegExp(
                '(?<![A-Za-z])${RegExp.escape(blankAnswer)}(?![A-Za-z])',
                caseSensitive: false,
              ).hasMatch(sentence)
          ? blankAnswer
          : null;

  Map<String, dynamic> toJson() => {
    'originalSentence': originalSentence,
    'originalTranslation': originalTranslation,
    'blankAnswer': blankAnswer,
    'uncertain': uncertain,
    'sentence': sentence,
    'translation': translation,
  };
  factory PhotoImportExample.fromJson(Map<String, dynamic> j) =>
      PhotoImportExample(
        originalSentence: j['originalSentence'] as String,
        word: '',
        originalTranslation: j['originalTranslation'] as String,
        blankAnswer: j['blankAnswer'] as String,
        uncertain: j['uncertain'] as bool,
        editedSentence: j['sentence'] as String,
        editedTranslation: j['translation'] as String,
      );
}

class PhotoImportEntry {
  PhotoImportEntry({
    required this.word,
    required this.printedMeanings,
    required this.suggestedMeanings,
    this.uncertain = false,
    this.included = true,
    String? editedMeanings,
    List<PhotoImportExample>? examples,
    int? selectedExampleIndex,
  }) : meanings =
           editedMeanings ??
           [...printedMeanings, ...suggestedMeanings].join('\n'),
       examples = examples ?? [],
       selectedExampleIndex =
           selectedExampleIndex ?? ((examples?.isNotEmpty ?? false) ? 0 : -1);

  String word;
  final List<String> printedMeanings;
  final List<String> suggestedMeanings;
  final bool uncertain;
  bool included;
  String meanings;
  final List<PhotoImportExample> examples;
  int selectedExampleIndex;
  PhotoImportExample? get selectedExample =>
      selectedExampleIndex >= 0 && selectedExampleIndex < examples.length
          ? examples[selectedExampleIndex]
          : null;

  List<String> get finalMeanings =>
      meanings
          .split('\n')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toSet()
          .toList();
  bool get valid => word.trim().isNotEmpty && finalMeanings.isNotEmpty;
  bool validForImport({required bool includeExamples}) =>
      valid &&
      (!includeExamples ||
          selectedExample == null ||
          (selectedExample!.sentence.trim().isNotEmpty &&
              !PhotoImportExample.blankPattern.hasMatch(
                selectedExample!.sentence,
              )));
  Word toWord({
    bool includeExamples = true,
    bool includeTranslations = true,
    bool includeAdditionalMeanings = true,
  }) => Word(
    word: word.trim(),
    meaning: finalMeanings.first,
    additionalMeanings:
        includeAdditionalMeanings ? finalMeanings.skip(1).toList() : [],
    exampleSentence: includeExamples ? selectedExample?.sentence.trim() : null,
    exampleSentenceTranslation:
        includeExamples &&
                includeTranslations &&
                (selectedExample?.translation.trim().isNotEmpty ?? false)
            ? selectedExample!.translation.trim()
            : null,
    sentenceBlankAnswer:
        includeExamples ? selectedExample?.savedBlankAnswer : null,
  );

  Map<String, dynamic> toJson() => {
    'word': word,
    'printedMeanings': printedMeanings,
    'suggestedMeanings': suggestedMeanings,
    'uncertain': uncertain,
    'included': included,
    'meanings': meanings,
    'examples': examples.map((e) => e.toJson()).toList(),
    'selectedExampleIndex': selectedExampleIndex,
  };
  factory PhotoImportEntry.fromJson(Map<String, dynamic> j) => PhotoImportEntry(
    word: j['word'] as String,
    printedMeanings: List<String>.from(j['printedMeanings'] as List),
    suggestedMeanings: List<String>.from(j['suggestedMeanings'] as List),
    uncertain: j['uncertain'] as bool,
    included: j['included'] as bool,
    editedMeanings: j['meanings'] as String,
    examples:
        (j['examples'] as List? ?? [])
            .map(
              (e) => PhotoImportExample.fromJson(
                Map<String, dynamic>.from(e as Map),
              ),
            )
            .toList(),
    selectedExampleIndex: j['selectedExampleIndex'] as int?,
  );
}

class PhotoImportPage {
  PhotoImportPage({
    required this.id,
    required this.path,
    this.status = PhotoPageStatus.pending,
    List<PhotoImportEntry>? entries,
    this.usedAi = '',
    this.error = '',
    this.savedCount = 0,
    this.saveExamples = true,
    this.saveTranslations = true,
    this.saveAdditionalMeanings = true,
  }) : entries = entries ?? [];
  final String id;
  final String path;
  PhotoPageStatus status;
  List<PhotoImportEntry> entries;
  String usedAi;
  String error;
  int savedCount;
  bool saveExamples;
  bool saveTranslations;
  bool saveAdditionalMeanings;
  bool get finished =>
      status == PhotoPageStatus.saved || status == PhotoPageStatus.excluded;
  Map<String, dynamic> toJson() => {
    'id': id,
    'path': path,
    'status': status.name,
    'entries': entries.map((e) => e.toJson()).toList(),
    'usedAi': usedAi,
    'error': error,
    'savedCount': savedCount,
    'saveExamples': saveExamples,
    'saveTranslations': saveTranslations,
    'saveAdditionalMeanings': saveAdditionalMeanings,
  };
  factory PhotoImportPage.fromJson(Map<String, dynamic> j) => PhotoImportPage(
    id: j['id'] as String,
    path: j['path'] as String,
    status: PhotoPageStatus.values.byName(j['status'] as String),
    entries:
        (j['entries'] as List)
            .map(
              (e) => PhotoImportEntry.fromJson(
                Map<String, dynamic>.from(e as Map),
              ),
            )
            .toList(),
    usedAi: j['usedAi'] as String,
    error: j['error'] as String,
    savedCount: j['savedCount'] as int,
    saveExamples: j['saveExamples'] as bool? ?? true,
    saveTranslations: j['saveTranslations'] as bool? ?? true,
    saveAdditionalMeanings: j['saveAdditionalMeanings'] as bool? ?? true,
  );
}

class PhotoImportJob {
  PhotoImportJob({
    required this.id,
    required this.name,
    required this.dbFileName,
    required this.isNew,
    this.batch = false,
    List<PhotoImportPage>? pages,
  }) : pages = pages ?? [];
  final String id;
  final String name;
  final String dbFileName;
  final bool isNew;
  final bool batch;
  final List<PhotoImportPage> pages;
  int get savedCount => pages.fold(0, (n, p) => n + p.savedCount);
  String encode() => jsonEncode({
    'version': 1,
    'id': id,
    'name': name,
    'dbFileName': dbFileName,
    'isNew': isNew,
    'batch': batch,
    'pages': pages.map((p) => p.toJson()).toList(),
  });
  factory PhotoImportJob.decode(String text) {
    final j = jsonDecode(text) as Map<String, dynamic>;
    if (j['version'] != 1) throw const FormatException('지원하지 않는 작업 형식');
    return PhotoImportJob(
      id: j['id'] as String,
      name: j['name'] as String,
      dbFileName: j['dbFileName'] as String,
      isNew: j['isNew'] as bool,
      batch: j['batch'] as bool,
      pages:
          (j['pages'] as List)
              .map(
                (p) => PhotoImportPage.fromJson(
                  Map<String, dynamic>.from(p as Map),
                ),
              )
              .toList(),
    );
  }
}
