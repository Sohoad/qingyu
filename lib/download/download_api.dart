import 'dart:async';

import 'package:flutter/services.dart';

/// 一个下载文件项（由下载页组装后交给原生前台服务）。
class DownloadTaskItem {
  const DownloadTaskItem({
    required this.url,
    required this.name,
    required this.subdir,
    required this.mime,
  });

  final String url;
  final String name;

  /// video / audio / image
  final String subdir;
  final String mime;

  Map<String, Object?> toMap() => <String, Object?>{
        'url': url,
        'name': name,
        'subdir': subdir,
        'mime': mime,
      };
}

/// 下载桥（Kotlin 侧 qingyu/download）：前台服务下载 + 通知进度 + 事件回传。
class DownloadApi {
  static const MethodChannel _ch = MethodChannel('qingyu/download');
  static final StreamController<Map<String, dynamic>> _events =
      StreamController<Map<String, dynamic>>.broadcast();
  static bool _attached = false;

  static Stream<Map<String, dynamic>> get events => _events.stream;

  static void attach() {
    if (_attached) return;
    _attached = true;
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'downloadEvent' && call.arguments is Map) {
        _events.add(Map<String, dynamic>.from(call.arguments as Map));
      }
      return null;
    });
  }

  static Future<bool> notificationPermission() async {
    try {
      return (await _ch.invokeMethod<bool>('notificationPermission')) ?? false;
    } catch (_) {
      return true;
    }
  }

  static Future<bool> requestNotificationPermission() async {
    try {
      return (await _ch.invokeMethod<bool>('requestNotificationPermission')) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<String?> enqueue(
    List<DownloadTaskItem> items, {
    required String title,
    required String taskId,
  }) async {
    try {
      return await _ch.invokeMethod<String>('enqueue', {
        'items': items.map((e) => e.toMap()).toList(),
        'title': title,
        'taskId': taskId,
      });
    } catch (_) {
      return null;
    }
  }
}