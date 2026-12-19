import 'dart:js_interop';
import 'dart:typed_data';
import 'package:web/web.dart' as web;
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi_web/sqflite_ffi_web.dart';

void configureDatabase() => databaseFactory = databaseFactoryFfiWeb;

void download(String name, Uint8List bytes) {
  final url = web.URL.createObjectURL(web.Blob([bytes.toJS].toJS));
  final link =
      web.HTMLAnchorElement()
        ..href = url
        ..download = name;
  web.document.body!.append(link);
  link.click();
  link.remove();
  Future.delayed(
    const Duration(seconds: 30),
    () => web.URL.revokeObjectURL(url),
  );
}
