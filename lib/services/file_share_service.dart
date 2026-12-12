import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:share_plus/share_plus.dart';

Future<ShareResult> shareStudyFiles(List<XFile> files, String text) {
  Rect? origin;
  if (defaultTargetPlatform == TargetPlatform.iOS) {
    final view = PlatformDispatcher.instance.implicitView;
    if (view != null) {
      final size = view.physicalSize / view.devicePixelRatio;
      // iPad의 시스템 공유 팝오버에는 화면 안의 기준점이 필요합니다.
      origin = Rect.fromCenter(
        center: size.center(Offset.zero),
        width: 1,
        height: 1,
      );
    }
  }
  return SharePlus.instance.share(
    ShareParams(files: files, text: text, sharePositionOrigin: origin),
  );
}
