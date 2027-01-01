import 'package:flutter/services.dart';

/// 百度移动统计（Android 侧 StatPlugin：qingyu/stat）。
class AppStat {
  static const MethodChannel _channel = MethodChannel('qingyu/stat');

  static Future<void> setAuthorized(bool authorized) async {
    try {
      await _channel.invokeMethod<void>('setAuthorized', {'authorized': authorized});
    } catch (_) {}
  }

  static Future<void> start() async {
    try {
      await _channel.invokeMethod<void>('start');
    } catch (_) {}
  }

  static Future<void> event(String name, [String label = '']) async {
    try {
      await _channel.invokeMethod<void>('onEvent', {'name': name, 'label': label});
    } catch (_) {}
  }
}
