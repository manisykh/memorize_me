import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../config/app_config.dart';
import '../services/exam_logo_store.dart';

class ExamLogoSetting extends StatefulWidget {
  const ExamLogoSetting({super.key});

  @override
  State<ExamLogoSetting> createState() => _ExamLogoSettingState();
}

class _ExamLogoSettingState extends State<ExamLogoSetting> {
  late Future<Uint8List?> _logo = ExamLogoStore.read();
  bool _busy = false;

  Future<void> _update({required bool reset}) async {
    setState(() => _busy = true);
    try {
      if (reset) {
        await ExamLogoStore.reset();
      } else {
        final files = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: const ['png', 'jpg', 'jpeg'],
          withData: true,
        );
        if (files == null || !mounted) return;
        final bytes = files.files.single.bytes;
        if (bytes == null) throw const FormatException('이미지를 읽을 수 없습니다.');
        await ExamLogoStore.save(bytes);
      }
      if (mounted) setState(() => _logo = ExamLogoStore.read());
    } catch (error) {
      if (!mounted) return;
      final message =
          error is FormatException ? error.message : '로고 설정을 저장하지 못했습니다.';
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List?>(
    future: _logo,
    builder: (context, snapshot) {
      final logo = snapshot.data;
      final enabled =
          !_busy && snapshot.connectionState == ConnectionState.done;
      return ListTile(
        leading: SizedBox.square(
          dimension: 40,
          child:
              logo == null
                  ? Image.asset(AppConfig.logoAssetPath, fit: BoxFit.contain)
                  : Image.memory(logo, fit: BoxFit.contain),
        ),
        title: const Text('PDF 시험지 로고'),
        subtitle: Text(
          logo == null ? '기본 로고 사용 · 눌러서 이미지 선택' : '선택한 이미지 사용 · 눌러서 변경',
        ),
        enabled: enabled,
        onTap: () => _update(reset: false),
        trailing:
            logo == null
                ? const Icon(Icons.image_outlined)
                : IconButton(
                  tooltip: '기본 로고로 되돌리기',
                  onPressed: enabled ? () => _update(reset: true) : null,
                  icon: const Icon(Icons.restart_alt),
                ),
      );
    },
  );
}
