import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:memorize_app/providers/ai_settings_provider.dart';
import 'package:memorize_app/screens/ai_provider_setup_screen.dart';
import 'package:memorize_app/services/ai_model_service.dart';
import 'package:memorize_app/services/ai_service.dart';
import 'package:memorize_app/services/api_key_service.dart';
import 'package:memorize_app/services/app_config_service.dart';
import 'package:memorize_app/themes/app_theme.dart';

import '../services/ai_model_service_test.dart' show MemoryAiKeys;

class PendingConnectionAi extends AiService {
  PendingConnectionAi(super.keys);
  final pending = Completer<AiRequestOption>();
  int calls = 0;
  @override
  Future<AiRequestOption> connect({
    required AiProvider provider,
    required String apiKey,
    required bool freeOnly,
    bool automatic = true,
    String modelName = '',
    String? endpoint,
  }) {
    calls++;
    expect(apiKey, 'new-key');
    expect(automatic, isTrue);
    return pending.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Future<void> capture(WidgetTester tester, String name) async {
    if (!const bool.fromEnvironment('UI_PREVIEW')) return;
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tester.drag(
      find.byType(SingleChildScrollView).first,
      const Offset(0, 1000),
    );
    await tester.pumpAndSettle();
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('preview')),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File('build/ui-previews/$name.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(png!.buffer.asUint8List());
      image.dispose();
    });
  }

  Future<
    (AiSettingsProvider, MemoryAiKeys, PendingConnectionAi, AiModelService)
  >
  show(WidgetTester tester, {double width = 390, double scale = 1}) async {
    SharedPreferences.setMockInitialValues({
      'ai_model_gemini': 'previous-model',
    });
    final settings = AiSettingsProvider();
    await settings.loadSettings();
    final keys = MemoryAiKeys()..values[AiProvider.gemini] = 'previous-key';
    final ai = PendingConnectionAi(keys);
    final models = AiModelService(
      client: MockClient(
        (_) async => http.Response(
          jsonEncode({
            'models': [
              {
                'name': 'models/gemini-3.1-flash-lite',
                'supportedGenerationMethods': ['generateContent'],
              },
            ],
          }),
          200,
        ),
      ),
    );
    tester.view.physicalSize = Size(width, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(settings.dispose);
    addTearDown(ai.close);
    addTearDown(models.close);
    if (const bool.fromEnvironment('UI_PREVIEW')) {
      await tester.runAsync(() async {
        final font =
            FontLoader('NotoSansKR')
              ..addFont(rootBundle.load('assets/fonts/NotoSansKR-Regular.ttf'))
              ..addFont(rootBundle.load('assets/fonts/NotoSansKR-Bold.ttf'));
        await font.load();
        final defaultFont =
            FontLoader('Ahem')
              ..addFont(rootBundle.load('assets/fonts/NotoSansKR-Regular.ttf'))
              ..addFont(rootBundle.load('assets/fonts/NotoSansKR-Bold.ttf'));
        await defaultFont.load();
        final icons = FontLoader('MaterialIcons')
          ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
        await icons.load();
        final cupertino = FontLoader(
          'packages/cupertino_icons/CupertinoIcons',
        )..addFont(
          rootBundle.load('packages/cupertino_icons/assets/CupertinoIcons.ttf'),
        );
        await cupertino.load();
      });
    }
    final baseTheme = AppTheme.lightGreenTheme;
    const fontName = bool.fromEnvironment('UI_PREVIEW') ? 'NotoSansKR' : null;
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AiSettingsProvider>.value(value: settings),
          ChangeNotifierProvider<AppConfigService>(
            create: (_) => AppConfigService(),
          ),
          Provider<ApiKeyService>.value(value: keys),
          Provider<AiService>.value(value: ai),
          Provider<AiModelService>.value(value: models),
        ],
        child: MaterialApp(
          theme: baseTheme.copyWith(
            appBarTheme: baseTheme.appBarTheme.copyWith(
              titleTextStyle: baseTheme.appBarTheme.titleTextStyle?.copyWith(
                fontFamily: fontName,
              ),
            ),
            filledButtonTheme: FilledButtonThemeData(
              style: baseTheme.filledButtonTheme.style?.copyWith(
                textStyle: const WidgetStatePropertyAll(
                  TextStyle(fontFamily: fontName),
                ),
              ),
            ),
            textButtonTheme: TextButtonThemeData(
              style: baseTheme.textButtonTheme.style?.copyWith(
                textStyle: const WidgetStatePropertyAll(
                  TextStyle(fontFamily: fontName),
                ),
              ),
            ),
            textTheme: AppTheme.lightGreenTheme.textTheme.apply(
              fontFamily:
                  const bool.fromEnvironment('UI_PREVIEW')
                      ? 'NotoSansKR'
                      : null,
            ),
          ),
          builder:
              (_, child) => MediaQuery(
                data: MediaQueryData(
                  size: Size(width, 844),
                  textScaler: TextScaler.linear(scale),
                ),
                child: RepaintBoundary(
                  key: const ValueKey('preview'),
                  child: child!,
                ),
              ),
          home: const AiProviderSetupScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Google Gemini'));
    await tester.tap(find.text('Google Gemini'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Gemini로 계속'));
    await tester.pumpAndSettle();
    return (settings, keys, ai, models);
  }

  testWidgets('키 입력만으로 연결하고 성공 후에만 키와 실제 모델을 저장한다', (tester) async {
    final (settings, keys, ai, _) = await show(tester);
    expect(find.byType(DropdownButtonFormField<String>), findsNothing);
    expect(find.text('모델 자동 선택'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'new-key');
    await tester.pumpAndSettle();
    await capture(tester, 'ai-api-key');
    await tester.tap(find.text('자동 연결 확인'));
    await tester.pump();
    await tester.pump();
    expect(keys.values[AiProvider.gemini], 'previous-key');
    expect(settings.selectedModelFor(AiProvider.gemini), 'previous-model');
    expect(ai.calls, 1);
    ai.pending.complete(
      const AiRequestOption(
        provider: AiProvider.gemini,
        modelName: 'gemini-3.1-flash-lite',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Gemini 연결 완료'), findsOneWidget);
    expect(keys.values[AiProvider.gemini], 'new-key');
    expect(
      settings.selectedModelFor(AiProvider.gemini),
      'gemini-3.1-flash-lite',
    );
    expect(settings.usesAutomaticModel(AiProvider.gemini), isTrue);
    await capture(tester, 'ai-api-connected');
    expect(tester.takeException(), isNull);
  });

  testWidgets('연결 실패 시 이전 연결을 보존하고 키 입력 화면에서 수정한다', (tester) async {
    final (settings, keys, ai, _) = await show(tester);
    await tester.enterText(find.byType(TextField).first, 'new-key');
    await tester.pumpAndSettle();
    await tester.tap(find.text('자동 연결 확인'));
    await tester.pump();
    await tester.pump();
    expect(ai.calls, 1);
    ai.pending.completeError(
      CustomApiException('api_key_invalid', '키를 다시 확인해주세요.'),
    );
    await tester.pumpAndSettle();
    expect(find.text('키를 다시 확인해주세요.'), findsOneWidget);
    expect(keys.values[AiProvider.gemini], 'previous-key');
    expect(settings.selectedModelFor(AiProvider.gemini), 'previous-model');
    expect(find.text('키만 입력하면 준비 끝'), findsOneWidget);
  });

  testWidgets('좁은 화면·큰 글자에서 고급 설정을 열고 목록을 갱신한다', (tester) async {
    final (_, _, ai, _) = await show(tester, width: 320, scale: 1.4);
    await tester.enterText(find.byType(TextField).first, 'new-key');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('고급 설정'));
    await tester.tap(find.text('고급 설정'));
    await tester.pumpAndSettle();
    expect(find.text('gemini-3.1-flash-lite'), findsOneWidget);
    expect(ai.calls, 0);
    await tester.ensureVisible(find.text('새로고침'));
    await tester.tap(find.text('새로고침'));
    await tester.pumpAndSettle();
    expect(ai.calls, 0);
    expect(tester.takeException(), isNull);
  });
}
