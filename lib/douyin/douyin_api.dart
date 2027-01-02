import 'dart:convert';

import 'package:flutter/services.dart';

import '../feed/feed_item.dart';
import 'douyin_emoji.dart';

/// 一页推荐流（follow/feed 或 tab/feed 的返回）。
class FeedPage {
  const FeedPage({required this.items, required this.cursor, required this.hasMore});

  final List<FeedItem> items;
  final String cursor;
  final bool hasMore;
}

/// 作者主页资料（/aweme/v1/web/user/profile/other/ 的 user 对象）。
class UserProfile {
  const UserProfile({
    required this.uid,
    required this.secUid,
    required this.nickname,
    required this.avatarUrl,
    required this.signature,
    required this.followerCount,
    required this.followingCount,
    required this.totalFavorited,
    required this.awemeCount,
    required this.isFollow,
    this.uniqueId = '',
    this.bannerUrl = '',
  });

  final String uid;
  final String secUid;
  final String nickname;
  final String avatarUrl;
  final String signature;
  final int followerCount;
  final int followingCount;
  final int totalFavorited;
  final int awemeCount;
  final bool isFollow;
  final String uniqueId;
  final String bannerUrl;

  static int _toInt(Object? v) {
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v) ?? 0;
    return 0;
  }

  static UserProfile fromJson(Map<String, dynamic> u, Map<String, dynamic> root) {
    String pickAvatar() {
      for (final k in ['avatar_larger', 'avatar_medium', 'avatar_thumb']) {
        final urls = u[k];
        if (urls is Map && urls['url_list'] is List) {
          for (final x in urls['url_list'] as List) {
            if (x is String && x.startsWith('http')) return x;
          }
        }
      }
      return '';
    }

    return UserProfile(
      uid: '${u['uid'] ?? ''}',
      secUid: '${u['sec_uid'] ?? ''}',
      nickname: '${u['nickname'] ?? '抖音用户'}',
      avatarUrl: pickAvatar(),
      signature: '${u['signature'] ?? ''}',
      followerCount: _toInt(u['follower_count']),
      followingCount: _toInt(u['following_count']),
      totalFavorited: _toInt(u['total_favorited']),
      awemeCount: _toInt(u['aweme_count']),
      isFollow: _toInt(u['follow_status']) >= 1 ||
          _toInt(root['follow_status']) >= 1,
      uniqueId: '${u['unique_id'] ?? u['short_id'] ?? ''}',
    );
  }
}

/// 一页评论（/comment/list/ 或 /comment/list/reply/ 的返回）。
class CommentPage {
  const CommentPage({
    required this.comments,
    required this.cursor,
    required this.hasMore,
    required this.total,
  });

  final List<FeedComment> comments;
  final int cursor;
  final bool hasMore;
  final int total;
}

/// 发评论接口的结果（ok / 服务端原因 / 服务端返回的新评论）。
class PublishResult {
  const PublishResult({required this.ok, this.message = '', this.comment});

  final bool ok;
  final String message;
  final FeedComment? comment;
}

/// 抖音数据层（Kotlin 侧 qingyu/douyin 通道）：Cookie 存取 + 推荐流。
class DouyinApi {
  static const MethodChannel _channel = MethodChannel('qingyu/douyin');

  static Future<void> setCookie(String cookie) =>
      _channel.invokeMethod<void>('setCookie', {'cookie': cookie});

  static Future<String> getCookie() async =>
      (await _channel.invokeMethod<String>('getCookie')) ?? '';

  /// 当前安装包版本名（Android PackageInfo.versionName）。
  static Future<String> getAppVersion() async {
    try {
      return (await _channel.invokeMethod<String>('getVersionName')) ?? '';
    } catch (_) {
      return '';
    }
  }

  /// 是否已登录（Cookie 里有 sessionid / sid_tt，且未过期）。
  static Future<bool> hasLogin() async {
    try {
      return (await _channel.invokeMethod<bool>('hasLogin')) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 登录 Cookie 状态：
  /// {hasSessionCookie, hasLogin, expired, expiresAt(ms), now(ms)}。
  /// 到期时间由 Cookie 里的 sid_guard 解析（抖音登录有效期 60 天）。
  static Future<Map<String, dynamic>> cookieStatus() async {
    try {
      final r = await _channel.invokeMethod<Map>('cookieStatus');
      if (r == null) return const <String, dynamic>{};
      return Map<String, dynamic>.from(r);
    } catch (_) {
      return const <String, dynamic>{};
    }
  }

  /// 让原生层用 WebView CookieStore 里当前有效的 Cookie 合并刷新本地 Cookie，
  /// 并返回最新状态（WebView 只保留未过期项）。
  static Future<Map<String, dynamic>> refreshCookie() async {
    try {
      final r = await _channel.invokeMethod<Map>('refreshCookie');
      if (r == null) return const <String, dynamic>{};
      return Map<String, dynamic>.from(r);
    } catch (_) {
      return const <String, dynamic>{};
    }
  }

  /// 打开抖音网页登录窗口（扫码/验证码），登录成功后返回完整 Cookie 字符串。
  static Future<String?> loginWeb() async {
    try {
      return await _channel.invokeMethod<String>('loginWeb');
    } catch (_) {
      return null;
    }
  }

  static Future<FeedPage> fetchFeed({
    int count = 18,
    int refreshIndex = 1,
    String cursor = '0',
    List<String> watchIds = const <String>[],
    List<String> likeIds = const <String>[],
  }) async {
    final raw = await _channel.invokeMethod<String>('fetchFeed', {
      'count': count,
      'refreshIndex': refreshIndex,
      'cursor': cursor,
      'watchIds': watchIds,
      'likeIds': likeIds,
    });
    return parseFeedPage(raw ?? '');
  }

  /// 作者主页资料：/aweme/v1/web/user/profile/other/
  static Future<UserProfile?> fetchUserProfile(String secUid) async {
    try {
      final raw = await _channel.invokeMethod<String>('fetchUserProfile', {
        'secUid': secUid,
      });
      if (raw == null || raw.isEmpty) return null;
      final d = jsonDecode(raw);
      if (d is! Map) return null;
      final u = d['user'];
      if (u is! Map) return null;
      return UserProfile.fromJson(
          Map<String, dynamic>.from(u), Map<String, dynamic>.from(d));
    } catch (_) {
      return null;
    }
  }

  /// 作者作品列表：/aweme/v1/web/aweme/post/
  static Future<FeedPage> fetchUserPosts(String secUid, {int maxCursor = 0, int count = 18}) async {
    try {
      final raw = await _channel.invokeMethod<String>('fetchUserPosts', {
        'secUid': secUid,
        'maxCursor': maxCursor,
        'count': count,
      });
      if (raw == null || raw.isEmpty) return const FeedPage(items: [], cursor: '0', hasMore: false);
      return parseFeedPage(raw);
    } catch (_) {
      return const FeedPage(items: [], cursor: '0', hasMore: false);
    }
  }

  /// 诊断：启动时让原生层换几组参数各拉一次推荐流，比较横竖屏分布（logcat tag qingyuDouyin）。
  static Future<void> probeFeed(String awemeId) async {
    try {
      await _channel.invokeMethod<void>('probeFeed', {'awemeId': awemeId});
    } catch (_) {}
  }

  /// 最近一次互动失败的原因（服务端 status_msg 或 status_code），用于提示与日志。
  static String lastActionMessage = '';

  /// 互动接口是否成功：HTTP 200 有内容且 status_code == 0（或没有 status_code 字段）。
  static bool _interactionOk(String? raw) {
    lastActionMessage = '';
    if (raw == null || raw.isEmpty) {
      lastActionMessage = '响应为空（可能被风控/缺登录态）';
      return false;
    }
    try {
      final d = jsonDecode(raw);
      if (d is! Map) return false;
      final sc = d['status_code'];
      if (sc == null || sc == 0) return true;
      final sm = d['status_msg'];
      lastActionMessage = (sm is String && sm.isNotEmpty)
          ? sm
          : 'status_code=$sc';
      return false;
    } catch (_) {
      return false;
    }
  }

  /// 不感兴趣：/aweme/v1/web/commit/dislike/item/
  static Future<bool> dislikeAweme(String awemeId) async {
    try {
      final raw = await _channel.invokeMethod<String>('dislikeAweme', {'awemeId': awemeId});
      return _interactionOk(raw);
    } catch (_) {
      return false;
    }
  }

  /// 视频点赞/取消：/aweme/v1/web/commit/item/digg/
  static Future<bool> diggAweme(String awemeId, bool digg) async {
    try {
      final raw = await _channel.invokeMethod<String>('diggAweme', {'awemeId': awemeId, 'digg': digg});
      return _interactionOk(raw);
    } catch (_) {
      return false;
    }
  }

  /// 关注/取消关注作者：/aweme/v1/web/commit/follow/user/
  static Future<bool> followUser(String userId, bool follow) async {
    try {
      final raw = await _channel.invokeMethod<String>('followUser', {
        'userId': userId,
        'follow': follow,
      });
      return _interactionOk(raw);
    } catch (_) {
      return false;
    }
  }

  /// 发表评论/回复：/aweme/v1/web/comment/publish/
  /// 返回 ok / 服务端消息 / 服务端回传的新评论对象（用于本地立即插入评论列表）。
  static Future<PublishResult> publishComment(
    String awemeId,
    String text, {
    String replyId = '',
    String replyToReplyId = '',
  }) async {
    try {
      final raw = await _channel.invokeMethod<String>('publishComment', {
        'awemeId': awemeId,
        'text': text,
        'replyId': replyId,
        'replyToReplyId': replyToReplyId,
      });
      final ok = _interactionOk(raw);
      FeedComment? created;
      if (raw != null && raw.isNotEmpty) {
        try {
          final d = jsonDecode(raw);
          if (d is Map && d['comment'] is Map) {
            created = _parseCommentEntry(Map<String, dynamic>.from(d['comment'] as Map));
          }
        } catch (_) {}
      }
      return PublishResult(
        ok: ok,
        message: lastActionMessage,
        comment: created,
      );
    } catch (_) {
      return const PublishResult(ok: false, message: '请求异常');
    }
  }

  /// 评论点赞/取消：/aweme/v1/web/comment/digg/
  static Future<bool> diggComment(String awemeId, String commentId, bool digg) async {
    try {
      final raw = await _channel.invokeMethod<String>('diggComment', {
        'awemeId': awemeId,
        'commentId': commentId,
        'digg': digg,
      });
      return _interactionOk(raw);
    } catch (_) {
      return false;
    }
  }

  /// 网页版表情列表：/aweme/v1/web/emoji/list/（原始 JSON 字符串，解析在 EmojiCatalog 里）。
  static Future<String?> fetchEmojiList() async {
    try {
      return await _channel.invokeMethod<String>('fetchEmojiList');
    } catch (_) {
      return null;
    }
  }

  /// 作品详情：/aweme/v1/web/aweme/detail/（播放历史重播时重新拿新鲜播放地址）。
  static Future<FeedItem?> fetchAwemeDetail(String awemeId) async {
    try {
      final raw = await _channel.invokeMethod<String>('fetchAwemeDetail', {
        'awemeId': awemeId,
      });
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final detail = decoded['aweme_detail'];
      if (detail is! Map) return null;
      return _parseAweme(Map<String, dynamic>.from(detail));
    } catch (_) {
      return null;
    }
  }

  /// 评论列表：/aweme/v1/web/comment/list/?aweme_id=…&cursor=…&count=…
  static Future<CommentPage> fetchComments(
    String awemeId, {
    int cursor = 0,
    int count = 20,
  }) async {
    final raw = await _channel.invokeMethod<String>('fetchComments', {
      'awemeId': awemeId,
      'cursor': cursor,
      'count': count,
    });
    return parseCommentPage(raw ?? '');
  }

  /// 二级回复：/aweme/v1/web/comment/list/reply/?item_id=commentId&aweme_id=…
  static Future<CommentPage> fetchReplies(
    String awemeId,
    String commentId, {
    int cursor = 0,
    int count = 10,
  }) async {
    final raw = await _channel.invokeMethod<String>('fetchReplies', {
      'awemeId': awemeId,
      'commentId': commentId,
      'cursor': cursor,
      'count': count,
    });
    return parseCommentPage(raw ?? '');
  }

  static CommentPage parseCommentPage(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      return const CommentPage(comments: [], cursor: 0, hasMore: false, total: 0);
    }
    final list = decoded['comments'];
    final result = <FeedComment>[];
    if (list is List) {
      for (final entry in list) {
        if (entry is! Map) continue;
        final m = Map<String, dynamic>.from(entry);
        final c = _parseCommentEntry(m);
        if (c != null) result.add(c);
      }
    }
    final hasMoreRaw = decoded['has_more'];
    final hasMore = hasMoreRaw == 1 || hasMoreRaw == true;
    final cursorRaw = decoded['cursor'];
    final cursor = cursorRaw is num ? cursorRaw.toInt() : _intOf(cursorRaw);
    final totalRaw = decoded['total'];
    final total = totalRaw is num ? totalRaw.toInt() : _intOf(totalRaw);
    return CommentPage(
      comments: result,
      cursor: cursor,
      hasMore: hasMore,
      total: total,
    );
  }

  /// 单条评论 JSON → FeedComment（评论列表 / 回复列表 / 发表评论返回共用）。
  static FeedComment? _parseCommentEntry(Map<String, dynamic> m) {
    final user = _map(m['user']);
    // 保留原始 [表情] 记号，渲染时按表情表显示贴纸 / 回退 Emoji。
    var text = '${m['text'] ?? ''}'.trim();
    final media = _commentMediaList(m);
    // 纯表情包评论：文本只是 [xxx] 占位且有表情包，替换成图片显示。
    if (media.any((e) => e.isSticker) &&
        RegExp(r'^\[[^\[\]]+\]$').hasMatch(text)) {
      text = '';
    }
    // 纯图片/纯表情包评论可能没有文字，不能因此丢弃。
    if (text.isEmpty && media.isEmpty) return null;
    return FeedComment(
      name: '${user['nickname'] ?? '用户'}',
      text: text,
      likes: _intOf(m['digg_count']),
      avatarUrl: _firstUrl(user['avatar_thumb']),
      cid: '${m['cid'] ?? ''}',
      replyTotal: _intOf(m['reply_comment_total']),
      createTime: _intOf(m['create_time']),
      ipLabel: _commentIpLabel(m),
      isAuthor: m['is_author'] == 1 || m['is_author'] == true,
      images: media.map((e) => e.url).toList(),
      media: media,
    );
  }

  /// 评论媒体列表：图片（多级 url_list）、表情包（sticker 动图/静图）、text_extra.image_url、实况图片（带视频）。
  static List<CommentMedia> _commentMediaList(Map m) {
    final out = <CommentMedia>[];
    void add(String u, {bool sticker = false, bool animated = false, String video = ''}) {
      if (u.isEmpty) return;
      if (out.any((e) => e.url == u)) return;
      out.add(CommentMedia(
        url: u,
        videoUrl: video,
        isSticker: sticker,
        isAnimated: animated,
      ));
    }

    for (final k in ['image_list', 'images', 'image_list_v2', 'comment_image']) {
      final v = m[k];
      if (v is! List) continue;
      for (final e in v) {
        if (e is String && e.startsWith('http')) {
          add(e);
          continue;
        }
        if (e is Map) {
          final em = Map<String, dynamic>.from(e);
          final u = _commentImageUrlOf(em);
          final video = _commentVideoUrlOf(em);
          if (u.isNotEmpty) add(u, video: video, animated: video.isNotEmpty);
        }
      }
    }
    final st = m['sticker'];
    if (st is Map) {
      final stm = Map<String, dynamic>.from(st);
      final animate = _firstUrl(stm['animate_url']);
      final staticU = _firstUrl(stm['static_url']);
      final u = animate.isNotEmpty ? animate : staticU;
      if (u.isNotEmpty) {
        add(u, sticker: true, animated: animate.isNotEmpty);
      }
    }
    final te = m['text_extra'];
    if (te is List) {
      for (final e in te) {
        if (e is Map) {
          final u = _firstUrl(e['image_url']);
          if (u.isNotEmpty) add(u, sticker: true);
        }
      }
    }
    return out;
  }

  /// 实况图片/动态媒体的视频地址：在图片对象里找带 video/live/motion/play 语义的字段。
  static String _commentVideoUrlOf(Map e) {
    for (final entry in e.entries) {
      final key = '${entry.key}'.toLowerCase();
      if (!(key.contains('video') ||
          key.contains('live') ||
          key.contains('motion') ||
          key.contains('play'))) {
        continue;
      }
      final u = _firstUrl(entry.value);
      if (u.startsWith('http')) return u;
    }
    for (final v in e.values) {
      if (v is Map) {
        final u = _commentVideoUrlOf(Map<String, dynamic>.from(v));
        if (u.isNotEmpty) return u;
      }
    }
    return '';
  }

  /// 单张评论图片的 URL：抖音结构为 { origin_url/medium_url/thumb_url/crop_url/download_url: { url_list: [...] } }。
  static String _commentImageUrlOf(Map e) {
    for (final k in ['origin_url', 'medium_url', 'thumb_url', 'crop_url', 'download_url']) {
      final u = _firstUrl(e[k]);
      if (u.isNotEmpty) return u;
    }
    return _firstUrl(e);
  }

  /// 评论的 IP 归属地：不同接口字段名不完全一样，能取到哪个用哪个，取不到就空串。
  static String _commentIpLabel(Map m) {
    for (final k in ['ip_label', 'reply_ip_label', 'user_ip_label', 'ip_content']) {
      final v = m[k];
      if (v is String && v.trim().isNotEmpty) return v.trim();
    }
    return '';
  }


  static List<FeedItem> parseFeed(String raw) => parseFeedPage(raw).items;

  /// 解析推荐流：兼容两种返回——
  ///  - /aweme/v1/web/tab/feed/：`aweme_list: [aweme…]`
  ///  - /aweme/v1/web/follow/feed/：`data: [{aweme: aweme}…]` + `cursor` + `has_more`
  /// 最近一次解析时过滤掉的广告条数（日志用）。
  static int lastSkippedAds = 0;

  static FeedPage parseFeedPage(String raw) {
    lastSkippedAds = 0;
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      return const FeedPage(items: [], cursor: '0', hasMore: false);
    }
    final rawItems = <Object?>[];
    final awemeList = decoded['aweme_list'];
    if (awemeList is List) {
      rawItems.addAll(awemeList);
    } else if (decoded['data'] is List) {
      for (final entry in decoded['data'] as List) {
        if (entry is! Map) continue;
        if (entry['aweme'] is Map) {
          rawItems.add(entry['aweme']);
        } else if (entry['aweme_info'] is Map) {
          rawItems.add(entry['aweme_info']);
        }
      }
    }
    final result = <FeedItem>[];
    var skipped = 0;
    for (final entry in rawItems) {
      if (entry is! Map) continue;
      final map = Map<String, dynamic>.from(entry);
      if (_isAd(map)) {
        skipped++;
        continue;
      }
      final item = _parseAweme(map);
      if (item != null) result.add(item);
    }
    lastSkippedAds = skipped;
    final cursorRaw = decoded['cursor'] ?? decoded['max_cursor'];
    final cursor = cursorRaw == null ? '' : '$cursorRaw';
    final hm = decoded['has_more'];
    final hasMore = hm == 1 || hm == true;
    return FeedPage(
      items: result,
      cursor: cursor.isEmpty ? '0' : cursor,
      hasMore: hasMore || awemeList != null,
    );
  }

  static FeedItem? _parseAweme(Map<String, dynamic> m) {
    final id = '${m['aweme_id'] ?? ''}';
    if (id.isEmpty) return null;
    final author = _map(m['author']);
    final stats = _map(m['statistics']);
    final music = _map(m['music']);
    final video = _map(m['video']);
    // 图集（图文）没有可播视频；有 images 也行。
    final gallery = _parseAwemeGallery(m);
    final images = gallery.map((e) => e.url).toList();
    if (video.isEmpty && gallery.isEmpty) return null;

    final qualityUrls = <String, String>{};
    final classBestRate = <String, int>{};
    final variants = <VideoVariant>[];
    var bestScore = -1;
    var bestUrl = '';
    final bitRates = video['bit_rate'];
    if (bitRates is List) {
      for (final b in bitRates) {
        if (b is! Map) continue;
        final bm = Map<String, dynamic>.from(b);
        final url = _pickPlayUrl(bm['play_addr']);
        if (url.isEmpty) continue;
        final gear = '${bm['gear_name'] ?? ''}'.toLowerCase();
        final rate = (bm['bit_rate'] is num) ? (bm['bit_rate'] as num).toInt() : 0;
        final addr = _map(bm['play_addr']);
        var bw = _intOf(addr['width']);
        var bh = _intOf(addr['height']);
        if (bw <= 0 || bh <= 0) {
          bw = _intOf(bm['width']);
          bh = _intOf(bm['height']);
        }
        final isH265 = bm['is_h265'] == 1 ||
            bm['is_bytevc1'] == 1 ||
            '${bm['codec'] ?? ''}'.toLowerCase().contains('265') ||
            '${bm['codec'] ?? ''}'.toLowerCase().contains('bytevc1');
        variants.add(VideoVariant(
          url: url,
          width: bw,
          height: bh,
          bitrate: rate,
          fps: _intOf(bm['fps']),
          gearName: '${bm['gear_name'] ?? ''}',
          codec: '${bm['codec'] ?? bm['format'] ?? ''}',
          isH265: isH265,
          dataSize: _intOf(addr['data_size']) > 0
              ? _intOf(addr['data_size'])
              : _intOf(bm['data_size']),
        ));
        // 画面档位按短边判断（竖屏 1080x1920 和横屏 1920x1080 都是 1080p）
        final short = (bw > 0 && bh > 0) ? (bw < bh ? bw : bh) : 0;
        String? cls;
        if (short > 0) {
          if (short >= 1000) {
            cls = '1080p';
          } else if (short >= 700) {
            cls = '720p';
          } else if (short >= 500) {
            cls = '540p';
          }
        } else {
          if (gear.contains('1080')) {
            cls = '1080p';
          } else if (gear.contains('720')) {
            cls = '720p';
          } else if (gear.contains('540')) {
            cls = '540p';
          }
        }
        if (cls != null && rate >= (classBestRate[cls] ?? -1)) {
          classBestRate[cls] = rate;
          qualityUrls[cls] = url;
        }
        // 最高画质：按像素数（无宽高时按 gear 名里的数字）排序，再比码率
        final pixels = (bw > 0 && bh > 0)
            ? bw * bh
            : _gearShortSide(gear) * _gearShortSide(gear);
        final score = pixels * 100 + rate;
        if (score > bestScore) {
          bestScore = score;
          bestUrl = url;
        }
      }
    }
    var defaultUrl = _pickPlayUrl(video['play_addr']);
    if (defaultUrl.isEmpty) defaultUrl = bestUrl;
    if (defaultUrl.isEmpty && images.isEmpty) return null;

    final comments = <FeedComment>[];
    final accent = _accentFor(id);
    // 发布地点：aweme.poi_info.address_info 里有城市 / 地址 / 行政区划代码（ad_code_v2 / city_code）。
    final poi = _map(m['poi_info']);
    final addrInfo = _map(poi['address_info']);
    String pick(String key) {
      final v = addrInfo[key];
      if (v != null && '$v'.trim().isNotEmpty) return '$v'.trim();
      final v2 = poi[key];
      return (v2 != null && '$v2'.trim().isNotEmpty) ? '$v2'.trim() : '';
    }
    final province = pick('province');
    final city = pick('city');
    final district = pick('district');
    final address = pick('address');
    final poiName = '${poi['poi_name'] ?? ''}'.trim();
    final adCode = pick('ad_code_v2');
    final cityCode = pick('city_code');
    final locParts = <String>[];
    for (final part in <String>[province, city, district]) {
      if (part.isNotEmpty && (locParts.isEmpty || locParts.last != part)) {
        locParts.add(part);
      }
    }
    final tail = poiName.isNotEmpty ? poiName : address;
    if (tail.isNotEmpty && (locParts.isEmpty || locParts.last != tail)) {
      locParts.add(tail);
    }
    var location = locParts.join(' · ');
    if (location.isEmpty && (adCode.isNotEmpty || cityCode.isNotEmpty)) {
      location = '行政区 ${adCode.isNotEmpty ? adCode : cityCode}';
    }
    if (location.isEmpty && m['location'] is String) {
      location = '${m['location']}'.trim();
    }
    return FeedItem(
      id: id,
      author: '${author['nickname'] ?? '抖音用户'}',
      caption: '${m['desc'] ?? ''}',
      music: '${music['title'] ?? ''}',
      likes: _intOf(stats['digg_count']),
      shares: _intOf(stats['share_count']),
      commentCount: _intOf(stats['comment_count']),
      accent: accent,
      comments: comments,
      followers: _intOf(author['follower_count']),
      bio: '${author['signature'] ?? ''}',
      defaultUrl: defaultUrl,
      qualityUrls: qualityUrls,
      avatarUrl: _firstUrl(author['avatar_thumb']),
      bestUrl: bestUrl,
      createTime: _intOf(m['create_time']),
      location: location,
      images: images,
      musicUrl: _pickPlayUrl(music['play_url']),
      playUrls: _playUrlList(video['play_addr']),
      width: _intOf(video['width']),
      height: _intOf(video['height']),
      gallery: gallery,
      variants: variants,
      authorId: '${author['uid'] ?? ''}',
      secUid: '${author['sec_uid'] ?? ''}',
      isDigg: _intOf(m['is_digg']) == 1 ||
          _intOf(m['user_digged']) == 1 ||
          _intOf(m['digg_status']) == 1,
      isFollow: _intOf(author['follow_status']) >= 1,
      totalFavorited: _intOf(author['total_favorited']),
      awemeCount: _intOf(author['aweme_count']),
      musicAuthor: '${music['author'] ?? ''}',
      coverUrl: _coverUrlOf(video),
      durationMs: _intOf(video['duration']) > 0
          ? _intOf(video['duration'])
          : _intOf(m['duration']),
    );
  }

  /// 视频封面：优先 origin_cover / cover / dynamic_cover 的 url_list。
  static String _coverUrlOf(Map video) {
    for (final k in ['origin_cover', 'cover', 'dynamic_cover', 'ai_dynamic_cover']) {
      final u = _firstUrl(video[k]);
      if (u.isNotEmpty) return u;
    }
    return '';
  }

  /// 图集图片（保留原始宽高与实况视频地址）：
  /// 每张图避开缩略图字段，优先原图/下载图/url_list 末位（最优画质）。
  static List<FeedImage> _parseAwemeGallery(Map<String, dynamic> m) {
    final raw = m['images'];
    final out = <FeedImage>[];
    if (raw is! List) return out;
    for (final e in raw) {
      if (e is String && e.startsWith('http')) {
        out.add(FeedImage(url: e));
        continue;
      }
      if (e is! Map) continue;
      final em = Map<String, dynamic>.from(e);
      final url = _pickGalleryImageUrl(em);
      if (url.isEmpty) continue;
      final video = _galleryVideoUrl(em);
      out.add(FeedImage(
        url: url,
        width: _intOf(em['width']),
        height: _intOf(em['height']),
        videoUrl: video,
        isLive: video.isNotEmpty,
        isAnimated: em['is_animated'] == 1 || em['is_animated'] == true,
      ));
    }
    return out;
  }

  /// 图集单图最佳地址：download_url_list / origin_url / url_list（取末位，通常最高清）/ thumb_url。
  static String _pickGalleryImageUrl(Map e) {
    String pickInner(Object? v) {
      if (v is String) return v.startsWith('http') ? v : '';
      if (v is List) {
        final list = v.whereType<String>().where((s) => s.startsWith('http')).toList();
        return list.isEmpty ? '' : list.last;
      }
      if (v is Map) {
        for (final k in ['url_list', 'download_url_list', 'url', 'uri']) {
          final u = pickInner(v[k]);
          if (u.isNotEmpty) return u;
        }
      }
      return '';
    }
    for (final k in ['download_url_list', 'origin_url', 'url_list', 'download_url', 'medium_url', 'thumb_url']) {
      final u = pickInner(e[k]);
      if (u.isNotEmpty) return u;
    }
    return _firstUrl(e);
  }

  /// 实况图视频地址：图片对象里带 video / live / motion 字段时取播放地址。
  static String _galleryVideoUrl(Map e) {
    for (final entry in e.entries) {
      final key = '${entry.key}'.toLowerCase();
      final v = entry.value;
      if (v is! Map) continue;
      final vm = Map<String, dynamic>.from(v);
      if (key.contains('video') || key.contains('live') || key.contains('motion')) {
        final u = _pickPlayUrl(vm['play_addr']);
        if (u.isNotEmpty) return u;
        final u2 = _pickPlayUrl(vm);
        if (u2.isNotEmpty) return u2;
      }
      final nested = _galleryVideoUrl(vm);
      if (nested.isNotEmpty) return nested;
    }
    return '';
  }

  static bool _isAd(Map<String, dynamic> m) {
    bool truthy(Object? v) => v == true || v == 1 || v == '1';
    if (truthy(m['is_ads']) || truthy(m['is_ad'])) return true;
    final rawAd = m['raw_ad_data'];
    if (rawAd != null) {
      final s = rawAd.toString();
      if (s != 'null' && s != '{}' && s != '' && s != '[]') return true;
    }
    final promo = m['promotions'];
    if (promo is List && promo.isNotEmpty) return true;
    // follow/feed 里推广/广告创意的来源标记（普通自然流量为 null/0）
    final adSrc = m['ad_aweme_source'];
    if (adSrc != null && adSrc.toString() != 'null' && adSrc.toString() != '0') {
      return true;
    }
    if (truthy(m['is_from_ad_auth']) || truthy(m['should_open_ad_report'])) return true;
    final adInfo = m['ad_info'];
    if (adInfo != null && adInfo.toString() != 'null' && adInfo.toString() != '{}') return true;
    final commerce = m['commerce_info'];
    if (commerce is Map && commerce.isNotEmpty) return true;
    final rawAdData = m['ad_data'];
    if (rawAdData != null &&
        rawAdData.toString() != 'null' &&
        rawAdData.toString() != '{}' &&
        rawAdData.toString() != '[]') {
      return true;
    }
    return false;
  }

  static int _gearShortSide(String gear) {
    final match = RegExp(r'(\d{3,4})').firstMatch(gear);
    if (match == null) return 0;
    return int.tryParse(match.group(1) ?? '') ?? 0;
  }

  /// 弹幕：/aweme/v1/web/danmaku/get_v2/
  static Future<List<DanmakuItem>> fetchDanmaku(String awemeId, {int durationMs = 0}) async {
    try {
      final raw = await _channel.invokeMethod<String>('fetchDanmaku', {
        'awemeId': awemeId,
        'durationMs': durationMs,
      });
      return parseDanmaku(raw ?? '');
    } catch (_) {
      return const <DanmakuItem>[];
    }
  }

  /// 兼容几种常见弹幕返回结构。
  static List<DanmakuItem> parseDanmaku(String raw) {
    if (raw.isEmpty) return const <DanmakuItem>[];
    dynamic decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return const <DanmakuItem>[];
    }
    if (decoded is! Map) return const <DanmakuItem>[];
    List<Object?>? list;
    final candidates = <Object?>[
      decoded['danmaku_list'],
      decoded['list'],
      decoded['danmaku'],
      decoded['data'],
    ];
    for (final c in candidates) {
      if (c is List) {
        list = c;
        break;
      }
      if (c is Map) {
        final inner = c['list'] ?? c['danmaku_list'] ?? c['danmaku'];
        if (inner is List) {
          list = inner;
          break;
        }
      }
    }
    if (list == null) return const <DanmakuItem>[];
    final result = <DanmakuItem>[];
    for (final entry in list) {
      if (entry is! Map) continue;
      final text = douyinEmojiToUnicode('${entry['text'] ?? entry['content'] ?? ''}').trim();
      if (text.isEmpty) continue;
      var ms = 0;
      final t = entry['time'] ??
          entry['time_ms'] ??
          entry['offset'] ??
          entry['start_time'];
      if (t is num) {
        ms = t.toInt();
        if (ms < 10000) ms = ms * 1000;
      } else if (t is String) {
        ms = int.tryParse(t) ?? 0;
        if (ms < 10000) ms = ms * 1000;
      }
      result.add(DanmakuItem(text: text, timeMs: ms));
    }
    result.sort((a, b) => a.timeMs.compareTo(b.timeMs));
    return result;
  }

  static Map<String, dynamic> _map(Object? value) {
    if (value is Map) return Map<String, dynamic>.from(value);
    return <String, dynamic>{};
  }

  /// 优先用 CDN 直链（支持 Range、无 302 跳转，起播和拖动更快），
  /// 没有直链再退回 /aweme/v1/play 播放入口，最后才用列表第一个。
  static String _pickPlayUrl(Object? addr) {
    if (addr is! Map) return '';
    final list = addr['url_list'];
    if (list is! List) return '';
    String? direct;
    String? play;
    String? first;
    for (final u in list) {
      if (u is! String || u.isEmpty) continue;
      first ??= u;
      if (!u.startsWith('http')) continue;
      if (u.contains('/aweme/v1/play')) {
        play ??= u;
      } else {
        direct ??= u;
      }
    }
    return direct ?? play ?? first ?? '';
  }

  /// 播放直链列表（同一视频的多个 CDN 节点地址；排除 /aweme/v1/play 跳转入口）。
  static List<String> _playUrlList(Object? addr) {
    if (addr is! Map) return const <String>[];
    final list = addr['url_list'];
    if (list is! List) return const <String>[];
    final out = <String>[];
    for (final u in list) {
      if (u is! String || !u.startsWith('http')) continue;
      if (u.contains('/aweme/v1/play')) continue;
      if (!out.contains(u)) out.add(u);
    }
    return out;
  }

  static String _firstUrl(Object? addr) {
    if (addr is String) return addr.startsWith('http') ? addr : '';
    if (addr is! Map) return '';
    for (final k in ['url_list', 'download_url_list', 'url', 'origin_url', 'uri']) {
      final v = addr[k];
      if (v is String && v.startsWith('http')) return v;
      if (v is List) {
        for (final u in v) {
          if (u is String && u.startsWith('http')) return u;
        }
      }
    }
    return '';
  }

  static int _intOf(Object? v) {
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v) ?? 0;
    return 0;
  }

  static Color _accentFor(String id) {
    const palette = <Color>[
      Color(0xFF2F6BFF),
      Color(0xFFB46A2C),
      Color(0xFF39A861),
      Color(0xFF8A56C9),
      Color(0xFFD6538A),
      Color(0xFF4AA6B8),
    ];
    final hash = id.codeUnits.fold<int>(0, (acc, c) => (acc * 31 + c) & 0x7fffffff);
    return palette[hash % palette.length];
  }
}
