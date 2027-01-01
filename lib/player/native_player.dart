import 'dart:async';

import 'package:flutter/services.dart';

/// Kotlin 端多实例 ExoPlayer 的 Dart 桥（外部纹理版）。
///
/// - 每个播放器由 `create()` 创建，返回 `{playerId, textureId}`；
/// - 画面用 Flutter 的 `Texture(textureId: …)` 渲染，滚动/手势全部在 Flutter 渲染树里；
/// - 方法通道：`qingyu/player`（所有方法都带 playerId）；
/// - 事件通道：`qingyu/player_events`（status / position / error，带 playerId、textureId）。
class NativeVideoPlayer {
  NativeVideoPlayer._();

  static final NativeVideoPlayer instance = NativeVideoPlayer._();

  static const MethodChannel _methods = MethodChannel('qingyu/player');
  static const EventChannel _eventsChannel = EventChannel('qingyu/player_events');

  final StreamController<Map<String, Object?>> _events =
      StreamController<Map<String, Object?>>.broadcast();

  Stream<Map<String, Object?>> get events => _events.stream;

  StreamSubscription<dynamic>? _subscription;

  /// 悬浮小窗上的操作（action + 附加参数，如 expand 的 index/positionMs）。
  void Function(String action, Map<String, Object?> args)? onMiniAction;

  void attachEventStream() {
    _methods.setMethodCallHandler((call) async {
      if (call.method == 'miniAction') {
        final raw = call.arguments;
        final args = raw is Map
            ? raw.map((k, v) => MapEntry<String, Object?>('$k', v))
            : <String, Object?>{};
        final action = '${args['action'] ?? ''}';
        if (action.isNotEmpty) onMiniAction?.call(action, args);
      }
      return null;
    });
    _subscription ??= _eventsChannel.receiveBroadcastStream().listen(
      (dynamic event) {
        if (event is Map) {
          _events.add(Map<String, Object?>.from(event));
        }
      },
      onError: (Object error) {
        _events.add(<String, Object?>{
          'type': 'error',
          'playerId': -1,
          'message': error.toString(),
        });
      },
    );
  }

  /// 新建一个原生播放器，返回 `{playerId, textureId}`；失败返回 null。
  Future<Map<String, Object?>?> create() async {
    try {
      final result = await _methods.invokeMapMethod<String, Object?>('create');
      if (result == null) return null;
      final playerId = (result['playerId'] as num?)?.toInt();
      final textureId = (result['textureId'] as num?)?.toInt();
      if (playerId == null || textureId == null) return null;
      return <String, Object?>{'playerId': playerId, 'textureId': textureId};
    } on MissingPluginException {
      return null;
    } on PlatformException catch (error) {
      _events.add(<String, Object?>{
        'type': 'error',
        'playerId': -1,
        'message': error.message ?? error.code,
      });
      return null;
    }
  }

  Future<void> dispose(int playerId) =>
      _invoke('dispose', {'playerId': playerId});

  Future<void> prepare(
    int playerId,
    String url, {
    bool autoPlay = false,
    int videoWidth = 0,
    int videoHeight = 0,
  }) =>
      _invoke('prepare', {
        'playerId': playerId,
        'url': url,
        'autoPlay': autoPlay,
        'videoWidth': videoWidth,
        'videoHeight': videoHeight,
      });

  Future<void> play(int playerId) => _invoke('play', {'playerId': playerId});

  Future<void> pause(int playerId) => _invoke('pause', {'playerId': playerId});

  Future<void> seekTo(int playerId, Duration position) => _invoke('seekTo', {
        'playerId': playerId,
        'positionMs': position.inMilliseconds,
      });

  Future<void> setLoop(int playerId, bool loop) =>
      _invoke('setLoop', {'playerId': playerId, 'loop': loop});

  Future<void> setSpeed(int playerId, double speed) =>
      _invoke('setSpeed', {'playerId': playerId, 'speed': speed});

  /// 用系统 Intent 打开外部链接（酷安 / Telegram / QQ 频道等）。
  Future<void> openUrl(String url) =>
      _invoke('openUrl', {'url': url});

  /// 估算当前网速（bit/s，-1 表示不可用）。
  Future<int> getBandwidthEstimate() async {
    try {
      final v = await _methods.invokeMethod<num>('getBandwidth');
      return v?.toInt() ?? -1;
    } on MissingPluginException {
      return -1;
    } on PlatformException {
      return -1;
    }
  }

  /// 取视频指定时刻的一帧（JPEG 字节），给进度条拖动预览。
  Future<Uint8List?> fetchThumbnail(String url, Duration position, {int maxWidth = 320}) async {
    try {
      return await _methods.invokeMethod<Uint8List>('thumbnail', {
        'url': url,
        'positionMs': position.inMilliseconds,
        'maxWidth': maxWidth,
      });
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// 是否已授予「显示在其他应用上层」权限（系统悬浮窗）。
  Future<bool> hasOverlayPermission() async {
    try {
      return (await _methods.invokeMethod<bool>('hasOverlayPermission')) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 取走「小窗被收起时正在播哪一条/什么进度」（回 App 后对齐用），没有返回 null。
  Future<Map<String, Object?>?> consumeMiniExpand() async {
    try {
      return await _methods.invokeMapMethod<String, Object?>('consumeMiniExpand');
    } catch (_) {
      return null;
    }
  }

  /// 打开系统悬浮窗权限设置页。
  Future<void> requestOverlayPermission() async {
    try {
      await _methods.invokeMethod<void>('requestOverlayPermission');
    } catch (_) {}
  }

  /// 显示后台悬浮小窗播放器（PlayerView 官方控件）；无权限/失败返回 false。
  /// [items] 从当前视频开始的播放列表（url/title）；[loop] = 单个视频循环，否则播完自动下一条。
  Future<bool> showMiniPlayer({
    required List<Map<String, String>> items,
    int startIndex = 0,
    required int positionMs,
    bool autoPlay = true,
    bool loop = true,
    double aspect = 16 / 9,
  }) async {
    try {
      return (await _methods.invokeMethod<bool>('showMiniPlayer', {
            'items': items,
            'startIndex': startIndex,
            'positionMs': positionMs,
            'autoPlay': autoPlay,
            'loop': loop,
            'aspect': aspect,
          })) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<void> hideMiniPlayer() async {
    try {
      await _methods.invokeMethod<void>('hideMiniPlayer');
    } catch (_) {}
  }

  /// 悬浮小窗当前是否已经显示。
  Future<bool> isMiniPlayerShown() async {
    try {
      return (await _methods.invokeMethod<bool>('isMiniPlayerShown')) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 开关「后台悬浮小窗」设置（原生 onPause 秒弹小窗用）。
  Future<void> setMiniEnabled(bool enabled) async {
    try {
      await _methods.invokeMethod<void>('setMiniEnabled', {'enabled': enabled});
    } catch (_) {}
  }

  /// 缓存小窗播放列表/循环/宽高比：退后台时原生直接用它秒弹小窗，不等 Dart 异步。
  Future<void> updateMiniSource({
    required List<Map<String, String>> items,
    required bool loop,
    required double aspect,
  }) async {
    try {
      await _methods.invokeMethod<void>('updateMiniSource', {
        'items': items,
        'loop': loop,
        'aspect': aspect,
      });
    } catch (_) {}
  }

  /// 评论图片/表情包预览：原生下载并解码（支持 HEIF/AVIF/HDR 转 JPEG；GIF/WebP 原样返回保留动画）。
  Future<Uint8List?> decodeImage(String url) async {
    try {
      return await _methods.invokeMethod<Uint8List>('decodeImage', {'url': url});
    } catch (_) {
      return null;
    }
  }

  /// 原生 logcat 打点（tag qingyuFeed），release 包也能看到。
  void log(String message) {
    _methods.invokeMethod<void>('log', {'message': message}).catchError((_) {});
  }

  Future<void> _invoke(String method, Map<String, Object?> args) async {
    try {
      await _methods.invokeMethod<void>(method, args);
    } on MissingPluginException {
      // 非 Android 环境直接忽略。
    } on PlatformException catch (error) {
      _events.add(<String, Object?>{
        'type': 'error',
        'playerId': args['playerId'],
        'message': error.message ?? error.code,
      });
    }
  }
}
