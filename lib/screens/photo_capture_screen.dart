import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import '../services/app_settings_service.dart';

CameraDescription? rearPhotoCamera(List<CameraDescription> cameras) =>
    cameras
        .where((c) => c.lensDirection == CameraLensDirection.back)
        .firstOrNull;

class PhotoCaptureScreen extends StatefulWidget {
  const PhotoCaptureScreen({super.key});
  @override
  State<PhotoCaptureScreen> createState() => _PhotoCaptureScreenState();
}

class _PhotoCaptureScreenState extends State<PhotoCaptureScreen>
    with WidgetsBindingObserver {
  CameraController? _camera;
  String? _error;
  bool _accessDenied = false;
  bool _waitingForSettings = false;
  bool _active = true;
  bool _taking = false;
  int _generation = 0;
  Future<void> _release = Future.value();

  Future<void> _releaseCamera() {
    final old = _camera;
    _camera = null;
    // 권한 안내창에서 복귀할 때 이전 장치를 닫기 전에 다시 열면 카메라가 충돌합니다.
    _release = _release.catchError((Object _) {}).then((_) async {
      await old?.dispose();
    });
    return _release;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _open();
  }

  Future<void> _open() async {
    final generation = ++_generation;
    if (mounted) {
      setState(() {
        _error = null;
        _accessDenied = false;
      });
    }
    try {
      await _releaseCamera();
      if (!mounted || !_active || generation != _generation) return;
      final rear = rearPhotoCamera(await availableCameras());
      if (!mounted || !_active || generation != _generation) return;
      if (rear == null) {
        setState(() => _error = '사용 가능한 후면 카메라가 없습니다. 사진 선택으로 가져와주세요.');
        return;
      }
      // 외부 카메라 앱은 렌즈 힌트를 무시할 수 있어 실제 후면 장치를 직접 엽니다.
      final controller = CameraController(
        rear,
        ResolutionPreset.ultraHigh,
        enableAudio: false,
      );
      _camera = controller;
      await controller.initialize();
      if (!mounted || !_active || generation != _generation) return;
      setState(() {});
    } catch (e) {
      if (!mounted || !_active || generation != _generation) return;
      _accessDenied = e is CameraException && e.code.startsWith('CameraAccess');
      setState(
        () =>
            _error =
                _accessDenied
                    ? '카메라 접근 권한이 필요합니다. 기기 설정에서 카메라 권한을 허용하거나 사진 선택을 이용해주세요.'
                    : '후면 카메라를 열지 못했습니다. 다시 시도하거나 사진 선택을 이용해주세요.',
      );
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 초기 권한 안내창의 inactive/resumed는 초기화를 재시작하지 않아 중복 요청을 막습니다.
    if (state == AppLifecycleState.inactive &&
        !(_camera?.value.isInitialized ?? false)) {
      return;
    }
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      _active = false;
      _generation++;
      unawaited(_releaseCamera().catchError((Object _) {}));
    } else if (state == AppLifecycleState.resumed &&
        (!_active || _waitingForSettings)) {
      _active = true;
      _waitingForSettings = false;
      _open();
    }
  }

  Future<void> _openSettings() async {
    if (_waitingForSettings) return;
    _waitingForSettings = true;
    final opened = await AppSettingsService.open();
    if (!opened) {
      _waitingForSettings = false;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('기기 설정의 앱 → Memorize Me → 권한에서 카메라를 허용해주세요.'),
          ),
        );
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _generation++;
    unawaited(_releaseCamera().catchError((Object _) {}));
    super.dispose();
  }

  Future<void> _take() async {
    final camera = _camera;
    if (_taking || camera == null || !camera.value.isInitialized) return;
    setState(() => _taking = true);
    try {
      final photo = await camera.takePicture();
      if (mounted) Navigator.of(context).pop(photo);
    } catch (_) {
      if (mounted) setState(() => _error = '촬영하지 못했습니다. 다시 시도해주세요.');
    } finally {
      if (mounted) setState(() => _taking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final camera = _camera;
    final ready = camera != null && camera.value.isInitialized;
    return PopScope(
      canPop: !_taking,
      child: Scaffold(
        appBar: AppBar(title: const Text('단어장 촬영')),
        body: SafeArea(
          child: Column(
            children: [
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('단어·뜻·예문이 모두 보이게 맞춰주세요.'),
              ),
              Expanded(
                child: Center(
                  child:
                      _error != null
                          ? Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(_error!),
                          )
                          : ready
                          ? CameraPreview(camera)
                          : const CircularProgressIndicator(),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(20),
                child:
                    _accessDenied
                        ? Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            FilledButton.icon(
                              onPressed: _openSettings,
                              icon: const Icon(Icons.settings_outlined),
                              label: const Text('기기 설정 열기'),
                            ),
                            TextButton(
                              onPressed: _open,
                              child: const Text('다시 확인'),
                            ),
                          ],
                        )
                        : _error != null
                        ? OutlinedButton(
                          onPressed: _open,
                          child: const Text('다시 시도'),
                        )
                        : FilledButton.icon(
                          onPressed: ready && !_taking ? _take : null,
                          icon: const Icon(Icons.camera_alt),
                          label: Text(_taking ? '촬영 중…' : '촬영하기'),
                        ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
