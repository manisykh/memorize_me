import 'package:flutter/services.dart';

class AppSettingsService {
  static const channel = MethodChannel('memorize_me/app_settings');

  static Future<bool> open() async {
    try {
      return await channel.invokeMethod<bool>('openAppSettings') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}
