import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'douyin_api.dart';
import 'douyin_emoji.dart';

/// 抖音表情表：`[赞]` → 网页版表情贴纸图片地址；拉不到时退回系统 Emoji 字符。
/// 接口：/aweme/v1/web/emoji/list/（返回限时签名 URL，定期刷新）。
class EmojiCatalog extends ChangeNotifier {
  EmojiCatalog._();

  static final EmojiCatalog instance = EmojiCatalog._();

  final Map<String, String> _urls = <String, String>{};
  DateTime? _loadedAt;
  bool _loading = false;
  bool _loadedOnce = false;
  bool _warmed = false;

  bool get hasStickers => _urls.isNotEmpty;
  int get count => _urls.length;

  /// 贴纸地址：名字（不带方括号，如「赞」）→ 图片 URL。
  String? stickerUrl(String name) => _urls[name];

  /// 首次调用会去拉一次表情表；之后 12 小时内复用缓存，过期后台刷新。
  Future<void> ensureLoaded() async {
    if (_loading) return;
    final now = DateTime.now();
    if (_loadedAt != null && now.difference(_loadedAt!).inHours < 12) return;
    _loading = true;
    try {
      final raw = await DouyinApi.fetchEmojiList();
      if (raw != null && raw.isNotEmpty) {
        final n = _parse(raw);
        _loadedAt = DateTime.now();
        _loadedOnce = true;
        final first = _urls.isEmpty
            ? ''
            : '${_urls.keys.first}=${_urls.values.first.length > 150 ? _urls.values.first.substring(0, 150) : _urls.values.first}';
        debugPrint('EmojiCatalog loaded n=$n total=${_urls.length} sample=$first');
        if (!_warmed && _urls.isNotEmpty) {
          _warmed = true;
          // 启动时预下载一张验证贴纸链路（结果会打 emojiImg 日志）。
          loadEmojiImage(_urls.values.first);
        }
        if (n > 0) notifyListeners();
      }
    } catch (_) {
      // 网络失败：下次再试。
    } finally {
      _loading = false;
      if (!_loadedOnce) _loadedOnce = true;
    }
  }

  int _parse(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return 0;
      dynamic list;
      for (final k in ['emoji_list', 'emojis', 'data', 'sticker_list']) {
        final v = decoded[k];
        if (v is List && v.isNotEmpty) {
          list = v;
          break;
        }
      }
      if (list is! List) return 0;
      var n = 0;
      for (final e in list) {
        if (e is! Map) continue;
        final name = '${e['display_name'] ?? e['name'] ?? ''}';
        if (name.isEmpty) continue;
        final url = _pickUrl(e);
        if (url.isEmpty) continue;
        _urls[name] = url;
        n++;
      }
      return n;
    } catch (_) {
      return 0;
    }
  }

  String _pickUrl(Map e) {
    String fromList(dynamic v) {
      if (v is List) {
        for (final x in v) {
          if (x is String && x.startsWith('http')) return x;
          if (x is Map) {
            final u = '${x['url'] ?? x['url_list'] ?? ''}';
            if (u.startsWith('http')) return u;
          }
        }
      }
      return '';
    }

    for (final k in [
      'emoji_url',
      'url',
      'static_url',
      'url_list',
      'image',
      'anim_url',
      'uri',
    ]) {
      final v = e[k];
      if (v is String && v.startsWith('http')) return v;
      if (v is Map) {
        final u = '${v['url_list'] ?? v['url'] ?? ''}';
        if (u.startsWith('http')) return u;
        final u2 = fromList(v['url_list']);
        if (u2.isNotEmpty) return u2;
      }
      final u = fromList(v);
      if (u.isNotEmpty) return u;
    }
    return '';
  }
}

int _emojiImgLog = 0;
void _emojiImgDebug(String msg) {
  if (_emojiImgLog >= 6) return;
  _emojiImgLog++;
  debugPrint('emojiImg $msg');
}

final Map<String, Uint8List> _emojiImageCache = <String, Uint8List>{};
final Map<String, Future<Uint8List?>> _emojiImageTasks =
    <String, Future<Uint8List?>>{};

/// 下载表情贴纸图片（内存缓存，同一会话里只下一次；失败返回 null 由调用方回退 Emoji）。
Future<Uint8List?> loadEmojiImage(String url) {
  if (url.isEmpty) return SynchronousFuture<Uint8List?>(null);
  final cached = _emojiImageCache[url];
  if (cached != null) return SynchronousFuture<Uint8List?>(cached);
  final existing = _emojiImageTasks[url];
  if (existing != null) return existing;
  final task = () async {
    HttpClient? client;
    try {
      client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 8);
      final req = await client.getUrl(Uri.parse(url));
      req.headers.set('Referer', 'https://www.douyin.com/');
      req.headers.set(
        'User-Agent',
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
            '(KHTML, like Gecko) Chrome/155.0.0.0 Safari/537.36',
      );
      final res = await req.close();
      if (res.statusCode != 200) {
        _emojiImgDebug('http=${res.statusCode} url=${url.substring(0, url.length > 110 ? 110 : url.length)}');
        return null;
      }
      final bytes = await consolidateHttpClientResponseBytes(res);
      if (bytes.isEmpty) return null;
      _emojiImageCache[url] = bytes;
      _emojiImgDebug('ok len=${bytes.length}');
      return bytes;
    } catch (e) {
      _emojiImgDebug('err ${e.toString().length > 90 ? e.toString().substring(0, 90) : e}')
      ;
      return null;
    } finally {
      client?.close(force: true);
      _emojiImageTasks.remove(url);
    }
  }();
  _emojiImageTasks[url] = task;
  return task;
}

/// 用来渲染一段抖音文本时切出来的片段：普通文字 / 表情名（不含方括号）。
class EmojiToken {
  const EmojiToken.text(this.value) : isEmoji = false;
  const EmojiToken.emoji(this.value) : isEmoji = true;

  final String value;
  final bool isEmoji;
}

final RegExp kEmojiTokenPattern = RegExp(r'\[([^\[\]]{1,8})\]');

/// 把文本切成普通文字 / 表情记号；认不出的 [xxx] 当普通文字。
List<EmojiToken> splitEmojiTokens(String text) {
  if (!text.contains('[')) return <EmojiToken>[EmojiToken.text(text)];
  final out = <EmojiToken>[];
  var last = 0;
  for (final m in kEmojiTokenPattern.allMatches(text)) {
    final name = m.group(1) ?? '';
    final known = kDouyinEmojiMap.containsKey(name) ||
        EmojiCatalog.instance.stickerUrl(name) != null;
    if (!known) continue;
    if (m.start > last) {
      out.add(EmojiToken.text(text.substring(last, m.start)));
    }
    out.add(EmojiToken.emoji(name));
    last = m.end;
  }
  if (last < text.length) out.add(EmojiToken.text(text.substring(last)));
  if (out.isEmpty) out.add(EmojiToken.text(text));
  return out;
}

/// 表情名字 → 兜底 Emoji 字符（拉不到贴纸或图片加载失败时用）。
String emojiFallbackChar(String name) => kDouyinEmojiMap[name] ?? '[$name]';
