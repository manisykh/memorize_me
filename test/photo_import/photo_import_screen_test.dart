import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:memorize_app/providers/ai_settings_provider.dart';
import 'package:memorize_app/providers/photo_import_controller.dart';
import 'package:memorize_app/providers/word_list_provider.dart';
import 'package:memorize_app/providers/wordbook_manager.dart';
import 'package:memorize_app/screens/photo_word_import_screen.dart';
import 'package:memorize_app/models/photo_import_job.dart';

import 'photo_import_controller_test.dart'
    show MemoryPhotoDb, MemoryPhotos, ControlledPhotoAi;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AiSettingsProvider settings;
  late PhotoImportController controller;
  late WordbookManager manager;
  late ControlledPhotoAi ai;
  Future<void> prepare() async {
    SharedPreferences.setMockInitialValues({
      'ai_model_gemini': 'gemini-2.5-flash',
    });
    settings = AiSettingsProvider();
    await settings.loadSettings();
    final db = MemoryPhotoDb();
    ai = ControlledPhotoAi();
    controller = PhotoImportController(db, ai, MemoryPhotos(), settings);
    await controller.initialize();
    manager = WordbookManager(db, WordListNotifier(db));
  }

  tearDown(() {
    controller.dispose();
    manager.dispose();
    settings.dispose();
  });

  Future<void> show(WidgetTester tester, {double textScale = 1}) async {
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AiSettingsProvider>.value(value: settings),
          ChangeNotifierProvider<PhotoImportController>.value(
            value: controller,
          ),
          ChangeNotifierProvider<WordbookManager>.value(value: manager),
        ],
        child: MaterialApp(
          builder:
              (_, child) => MediaQuery(
                data: MediaQueryData(
                  size: tester.view.physicalSize,
                  textScaler: TextScaler.linear(textScale),
                ),
                child: child!,
              ),
          home: const PhotoWordImportScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('좁은 화면과 큰 글자에서도 초기 화면이 넘치지 않는다', (tester) async {
    await prepare();
    tester.view.physicalSize = const Size(320, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await show(tester, textScale: 1.5);
    expect(find.text('한 장씩 추출'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.enterText(find.byType(TextField).first, '사진 단어장');
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).first, const Offset(0, -500));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('사진 가져오기 시작'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('사진 가져오기 시작'));
    await tester.pumpAndSettle();
    expect(controller.job!.batch, isFalse);
    expect(find.text('사진 촬영'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('저장 대상 전환 시 입력 영역과 아래 버튼 위치가 유지된다', (tester) async {
    await prepare();
    await show(tester);
    final nameRect = tester.getRect(find.byType(TextField));
    final buttonRect = tester.getRect(
      find.widgetWithText(FilledButton, '사진 가져오기 시작'),
    );

    await tester.tap(find.text('기존 단어장에 추가'));
    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.byType(DropdownButtonFormField<String>)).height,
      closeTo(nameRect.height, 0.1),
    );
    expect(
      tester.getRect(find.widgetWithText(FilledButton, '사진 가져오기 시작')),
      buttonRect,
    );

    await tester.tap(find.text('새 단어장 만들기'));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byType(TextField)), nameRect);
    expect(tester.takeException(), isNull);
  });

  testWidgets('기능 재진입 때 안내하고 이어하기만으로 AI를 호출하지 않는다', (tester) async {
    await prepare();
    await controller.start(name: '보관한 단어장', batch: true);
    final jobId = controller.job!.id;
    await show(tester);
    expect(find.text('진행 중인 작업이 있어요'), findsOneWidget);
    await tester.tap(find.text('새로 시작'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('취소'));
    await tester.pumpAndSettle();
    expect(controller.job!.id, jobId);
    await tester.tap(find.text('이어하기'));
    await tester.pumpAndSettle();
    expect(ai.calls, 0);
    expect(find.text('사진 촬영'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('가져올 예문을 끄거나 대표 예문을 바꿔도 추출 원문을 유지한다', (tester) async {
    Future<void> reveal(Finder finder) async {
      for (var i = 0; i < 12 && finder.hitTestable().evaluate().isEmpty; i++) {
        await tester.drag(find.byType(ListView).first, const Offset(0, -180));
        await tester.pumpAndSettle();
      }
      expect(finder.hitTestable(), findsOneWidget);
    }

    await prepare();
    await controller.start(name: '예문 선택', batch: false);
    final entry = PhotoImportEntry(
      word: 'go',
      printedMeanings: ['가다'],
      suggestedMeanings: [],
      examples: [
        PhotoImportExample(
          originalSentence: 'He ____ to school.',
          word: 'go',
          blankAnswer: 'goes',
        ),
        PhotoImportExample(originalSentence: 'We go home.', word: 'go'),
      ],
    );
    final page = PhotoImportPage(
      id: 'p',
      path: 'missing-fixture.jpg',
      status: PhotoPageStatus.review,
      entries: [entry],
    );
    controller.job!.pages.add(page);
    await show(tester);
    await tester.tap(find.text('이어하기'));
    await tester.pumpAndSettle();
    await reveal(find.text('예문 · 플래시카드에 표시'));
    await tester.tap(find.text('예문 · 플래시카드에 표시'));
    await tester.pumpAndSettle();
    expect(page.saveExamples, isFalse);
    expect(entry.examples, hasLength(2));
    await reveal(find.byTooltip('가져올 내용 선택·수정'));
    await tester.tap(find.byTooltip('가져올 내용 선택·수정'));
    await tester.pumpAndSettle();
    final dropdown = find.byType(DropdownButtonFormField<int>);
    await tester.ensureVisible(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.text('예문 2 · We go home.').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('반영'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 500));
    expect(entry.selectedExampleIndex, 1);
    expect(entry.examples.first.originalSentence, 'He ____ to school.');
    expect(tester.takeException(), isNull);
  });
}
