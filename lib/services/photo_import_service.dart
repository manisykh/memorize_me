import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

Uint8List preparePhotoForAi(Uint8List bytes) {
  try {
    return _preparePhotoForAi(bytes);
  } on FormatException {
    rethrow;
  } catch (_) {
    throw const FormatException('사진을 읽을 수 없습니다. JPG·PNG로 다시 선택해주세요.');
  }
}

Uint8List _preparePhotoForAi(Uint8List bytes) {
  final decoder = img.findDecoderForData(bytes);
  final info = decoder?.startDecode(bytes);
  if (info == null || info.width * info.height > 40000000) {
    throw const FormatException(
      '사진을 읽을 수 없거나 해상도가 너무 큽니다. JPG·PNG로 다시 촬영해주세요.',
    );
  }
  final decoded = decoder!.decode(bytes);
  if (decoded == null) throw const FormatException('사진을 읽을 수 없습니다.');
  var image = img.bakeOrientation(decoded);
  if (image.width > 3200 || image.height > 3200) {
    image = img.copyResize(
      image,
      width: image.width >= image.height ? 3200 : null,
      height: image.height > image.width ? 3200 : null,
    );
  }
  // 위치·기기 정보는 분석에 필요 없으므로 전송 사본에서 제거합니다.
  image.exif = img.ExifData();
  image.iccProfile = null;
  var jpeg = Uint8List.fromList(img.encodeJpg(image, quality: 90));
  if (jpeg.length > 4 * 1024 * 1024) {
    jpeg = Uint8List.fromList(img.encodeJpg(image, quality: 75));
  }
  if (jpeg.length > 4 * 1024 * 1024) {
    throw const FormatException('사진을 두 부분으로 나누어 촬영해주세요.');
  }
  return jpeg;
}

class PhotoImportService {
  PhotoImportService({ImagePicker? picker}) : picker = picker ?? ImagePicker();
  final ImagePicker picker;
  Future<Directory> directory(String jobId) async => Directory(
    p.join(
      (await getApplicationSupportDirectory()).path,
      'photo_import',
      jobId,
    ),
  );

  Future<List<XFile>> pick({
    required bool camera,
    required bool multiple,
  }) async {
    if (camera) {
      final photo = await picker.pickImage(
        source: ImageSource.camera,
        preferredCameraDevice: CameraDevice.rear,
        requestFullMetadata: false,
      );
      return photo == null ? [] : [photo];
    }
    if (multiple) return picker.pickMultiImage(requestFullMetadata: false);
    final photo = await picker.pickImage(
      source: ImageSource.gallery,
      requestFullMetadata: false,
    );
    return photo == null ? [] : [photo];
  }

  Future<List<XFile>> recover() async {
    if (!Platform.isAndroid) return [];
    final recovered = await picker.retrieveLostData();
    if (recovered.exception != null) {
      throw const FormatException('촬영 결과를 복구하지 못했습니다. 다시 선택해주세요.');
    }
    return recovered.files ?? [];
  }

  Future<String> keep(String jobId, String pageId, XFile file) async {
    if (await file.length() > 25 * 1024 * 1024) {
      throw const FormatException('사진은 한 장당 25MB 이하로 선택해주세요.');
    }
    final dir = await directory(jobId);
    await dir.create(recursive: true);
    final target = p.join(dir.path, '$pageId.photo');
    await file.saveTo(target);
    return target;
  }

  Future<Uint8List> prepare(String path) async {
    final converted = Platform.isIOS
        ? await const MethodChannel('memorize_me/photo_import')
            .invokeMethod<Uint8List>('decodeHeif', {'path': path})
        : null;
    return compute(
      preparePhotoForAi,
      converted ?? await File(path).readAsBytes(),
    );
  }

  Future<void> clean(String jobId) async {
    final dir = await directory(jobId);
    // 사용자 원본이 아닌 이 기능의 작업 사본 폴더만 정리합니다.
    if (await dir.exists()) await dir.delete(recursive: true);
  }
}
