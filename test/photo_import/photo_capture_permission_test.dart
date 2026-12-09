import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:memorize_app/screens/photo_capture_screen.dart';
import 'package:memorize_app/services/app_settings_service.dart';

class DeniedCameraPlatform extends CameraPlatform {
  bool denied = true;
  int calls = 0;

  @override
  Future<List<CameraDescription>> availableCameras() async {
    calls++;
    if (denied) throw CameraException('CameraAccessDenied', 'Denied');
    return [];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(AppSettingsService.channel, null);
  });

  testWidgets('권한 거부 시 설정 버튼을 제공하고 복귀하면 카메라를 다시 확인한다', (tester) async {
    final original = CameraPlatform.instance;
    final camera = DeniedCameraPlatform();
    CameraPlatform.instance = camera;
    addTearDown(() => CameraPlatform.instance = original);
    int settingsCalls = 0;
    messenger.setMockMethodCallHandler(AppSettingsService.channel, (
      call,
    ) async {
      expect(call.method, 'openAppSettings');
      settingsCalls++;
      return true;
    });

    await tester.pumpWidget(const MaterialApp(home: PhotoCaptureScreen()));
    await tester.pumpAndSettle();
    expect(find.text('기기 설정 열기'), findsOneWidget);
    expect(settingsCalls, 0);
    await tester.tap(find.text('기기 설정 열기'));
    await tester.pumpAndSettle();
    expect(settingsCalls, 1);

    camera.denied = false;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(camera.calls, 2);
    expect(find.text('기기 설정 열기'), findsNothing);
    expect(find.textContaining('사용 가능한 후면 카메라가 없습니다.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });

  testWidgets('설정을 열 수 없으면 수동 경로를 안내한다', (tester) async {
    final original = CameraPlatform.instance;
    CameraPlatform.instance = DeniedCameraPlatform();
    addTearDown(() => CameraPlatform.instance = original);
    messenger.setMockMethodCallHandler(AppSettingsService.channel, (_) async {
      throw PlatformException(code: 'unavailable');
    });
    await tester.pumpWidget(const MaterialApp(home: PhotoCaptureScreen()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('기기 설정 열기'));
    await tester.pumpAndSettle();
    expect(
      find.text('기기 설정의 앱 → Memorize Me → 권한에서 카메라를 허용해주세요.'),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });
}
