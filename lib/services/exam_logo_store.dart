import 'dart:convert';
import 'dart:typed_data';

import 'package:image/image.dart' as image;
import 'package:shared_preferences/shared_preferences.dart';

abstract final class ExamLogoStore {
  static const _key = 'exam_pdf_logo';
  static const _maxBytes = 1024 * 1024;

  static Future<Uint8List?> read() async {
    final stored = (await SharedPreferences.getInstance()).getString(_key);
    return stored == null ? null : base64Decode(stored);
  }

  static Future<void> save(Uint8List bytes) async {
    if (bytes.length > _maxBytes) {
      throw const FormatException('1 MB 이하의 로고 이미지를 선택해주세요.');
    }
    // 파일 확장자만 바꾼 이미지나 지나치게 큰 이미지는 저장 전에 걸러낸다.
    if (!_isSupportedLogo(bytes)) {
      throw const FormatException('가로·세로 2048px 이하의 PNG 또는 JPG 이미지를 선택해주세요.');
    }
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(_key, base64Encode(bytes))) {
      throw StateError('Could not save exam logo');
    }
  }

  static bool _isSupportedLogo(Uint8List bytes) {
    try {
      final decoder = image.findDecoderForData(bytes);
      if (decoder is! image.PngDecoder && decoder is! image.JpegDecoder) {
        return false;
      }
      final info = decoder!.startDecode(bytes);
      return info != null &&
          info.width <= 2048 &&
          info.height <= 2048 &&
          decoder.decodeFrame(0) != null;
    } on Exception {
      return false;
    } on RangeError {
      return false;
    }
  }

  static Future<void> reset() async {
    if (!await (await SharedPreferences.getInstance()).remove(_key)) {
      throw StateError('Could not reset exam logo');
    }
  }
}
