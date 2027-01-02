import 'package:material_ui/material_ui.dart';

import '../player/video_quality.dart';

/// 评论附带媒体：普通图片 / 表情包（可动图）/ 实况图片（带视频）。
class CommentMedia {
  const CommentMedia({
    required this.url,
    this.videoUrl = '',
    this.isSticker = false,
    this.isAnimated = false,
  });

  final String url;
  /// 实况图片/动态媒体的视频地址（为空表示普通图片/表情）。
  final String videoUrl;
  final bool isSticker;
  final bool isAnimated;

  bool get hasVideo => videoUrl.isNotEmpty;
}
/// 一条评论（与抖音 comment 模型字段对齐）。
class FeedComment {
  const FeedComment({
    required this.name,
    required this.text,
    required this.likes,
    this.avatarUrl = '',
    this.cid = '',
    this.replyTotal = 0,
    this.createTime = 0,
    this.ipLabel = '',
    this.isAuthor = false,
    this.images = const <String>[],
    this.media = const <CommentMedia>[],
  });

  final String name;
  final String text;
  final int likes;
  final String avatarUrl;

  /// 评论附带的图片（抖音评论图片，可能为空）。
  final List<String> images;

  /// 评论媒体的完整信息（图片/表情包/实况图片，含动图与视频地址）；为空时按 images 兜底。
  final List<CommentMedia> media;

  /// 评论 id（拉二级回复用）。
  final String cid;
  final int replyTotal;
  final int createTime; // unix 秒
  final String ipLabel;
  final bool isAuthor;
}

/// 图集里的一张图（含原始宽高与实况视频地址）。
class FeedImage {
  const FeedImage({
    required this.url,
    this.width = 0,
    this.height = 0,
    this.videoUrl = '',
    this.isLive = false,
    this.isAnimated = false,
  });

  final String url;
  final int width;
  final int height;
  /// 实况图（Live Photo）对应的视频地址，空表示普通图片。
  final String videoUrl;
  final bool isLive;
  final bool isAnimated;
}

/// 一条视频的一个清晰度档（供下载列表展示：分辨率 / 码率 / 帧率 / 编码）。
class VideoVariant {
  const VideoVariant({
    required this.url,
    this.width = 0,
    this.height = 0,
    this.bitrate = 0,
    this.fps = 0,
    this.gearName = '',
    this.codec = '',
    this.isH265 = false,
    this.dataSize = 0,
  });

  final String url;
  final int width;
  final int height;
  /// 码率（bps）。
  final int bitrate;
  final int fps;
  final String gearName;
  /// 编码名（h264 / h265 / bytevc1 …）。
  final String codec;
  final bool isH265;
  /// 文件大小（字节，可能为 0）。
  final int dataSize;

  String get resolutionLabel {
    if (width <= 0 || height <= 0) return gearName.isEmpty ? '未知' : gearName;
    final short = width < height ? width : height;
    final cls = short >= 1000 ? '1080p' : (short >= 700 ? '720p' : (short >= 500 ? '540p' : '${short}p'));
    return '$cls ${width}x$height';
  }

  String get bitrateLabel => bitrate <= 0 ? '' : '${(bitrate / 1000).round()} kbps';
}

/// 一条视频（字段来自抖音 /aweme/v1/web/tab/feed/ 的 aweme 结构）。
class FeedItem {
  const FeedItem({
    required this.id,
    required this.author,
    required this.caption,
    required this.music,
    required this.likes,
    required this.shares,
    required this.commentCount,
    required this.accent,
    required this.comments,
    required this.followers,
    required this.bio,
    required this.defaultUrl,
    this.qualityUrls = const <String, String>{},
    this.avatarUrl = '',
    this.width = 0,
    this.height = 0,
    this.bestUrl = '',
    this.createTime = 0,
    this.location = '',
    this.images = const <String>[],
    this.musicUrl = '',
    this.playUrls = const <String>[],
    this.gallery = const <FeedImage>[],
    this.variants = const <VideoVariant>[],
    this.authorId = '',
    this.secUid = '',
    this.isDigg = false,
    this.isFollow = false,
    this.totalFavorited = 0,
    this.awemeCount = 0,
    this.musicAuthor = '',
    this.durationMs = 0,
    this.coverUrl = '',
  });

  final String id;
  final String author;
  final String caption;
  final String music;
  final int likes;
  final int shares;
  final int commentCount;
  final Color accent;
  final List<FeedComment> comments;
  final int followers;
  final String bio;
  final String defaultUrl;

  /// 不同清晰度对应的播放地址（key 为 VideoQuality.id）。
  final Map<String, String> qualityUrls;
  final String avatarUrl;

  /// 视频原始宽高（来自接口 video.width / video.height，未知为 0）。
  final int width;
  final int height;

  /// 接口下发的最高画质地址（按分辨率 + 码率选出的 best bit_rate 档）。
  final String bestUrl;

  /// 视频发布时间（unix 秒）与发布地点（poi 省市 + 地点名，可能为空）。
  final int createTime;
  final String location;

  /// 图集（图文）图片地址列表；非空表示这条是图集而不是视频。
  final List<String> images;

  /// 背景音乐播放地址（图集帖用）。
  final String musicUrl;

  /// 播放直链列表（同一视频的多个 CDN 节点地址，节点测速/优选用）。
  final List<String> playUrls;

  /// 图集图片详情（原始宽高 / 实况视频）；为空时按 images 兜底。
  final List<FeedImage> gallery;

  /// 全部清晰度档（下载页展示分辨率 / 码率 / 帧率）。
  final List<VideoVariant> variants;

  /// 作者 uid（关注接口用）、sec_uid（主页接口用）。
  final String authorId;
  final String secUid;

  /// 当前登录用户是否已点赞 / 已关注作者（来自接口 user_digged / follow_status）。
  final bool isDigg;
  final bool isFollow;
  final int totalFavorited;
  final int awemeCount;
  /// 背景音乐作者与视频时长（毫秒）。
  final String musicAuthor;
  final int durationMs;
  /// 视频封面（个人页作品网格用）。
  final String coverUrl;

  /// 图集图片详情（无 gallery 时用 images 拼）。
  List<FeedImage> get galleryImages => gallery.isNotEmpty
      ? gallery
      : images.map((u) => FeedImage(url: u)).toList();
  /// 指定 CDN 节点（host）上可用的播放地址；没有返回 null。
  String? urlOnHost(String host) {
    for (final u in playUrls) {
      if (Uri.tryParse(u)?.host == host) return u;
    }
    return null;
  }

  bool get isGallery => images.isNotEmpty;

  String get bestQualityUrl {
    if (bestUrl.isNotEmpty) return bestUrl;
    return qualityUrls['1080p'] ?? defaultUrl;
  }

  /// 按全局清晰度选 URL；没有对应档位时回落默认地址。
  String urlFor(VideoQuality quality) {
    if (quality == VideoQuality.auto) return defaultUrl;
    final url = qualityUrls[quality.id];
    if (url != null && url.isNotEmpty) return url;
    return defaultUrl;
  }
}

extension FeedItemJson on FeedItem {
  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'author': author,
        'caption': caption,
        'music': music,
        'likes': likes,
        'shares': shares,
        'commentCount': commentCount,
        'followers': followers,
        'bio': bio,
        'defaultUrl': defaultUrl,
        'qualityUrls': qualityUrls,
        'avatarUrl': avatarUrl,
        'width': width,
        'height': height,
        'bestUrl': bestUrl,
        'createTime': createTime,
        'location': location,
        'images': images,
        'musicUrl': musicUrl,
        'playUrls': playUrls,
        'authorId': authorId,
        'secUid': secUid,
        'accent': accent.toARGB32(),
      };
}

/// 从播放历史恢复一条视频（只含元数据与旧地址，播放前会重新请求详情拿新地址）。
FeedItem? feedItemFromJson(Map<String, dynamic> m) {
  final id = '${m['id'] ?? ''}';
  if (id.isEmpty) return null;
  final quality = <String, String>{};
  final q = m['qualityUrls'];
  if (q is Map) {
    q.forEach((k, v) {
      if (v is String) quality['$k'] = v;
    });
  }
  return FeedItem(
    id: id,
    author: '${m['author'] ?? ''}',
    caption: '${m['caption'] ?? ''}',
    music: '${m['music'] ?? ''}',
    likes: (m['likes'] as num?)?.toInt() ?? 0,
    shares: (m['shares'] as num?)?.toInt() ?? 0,
    commentCount: (m['commentCount'] as num?)?.toInt() ?? 0,
    accent: Color((m['accent'] as num?)?.toInt() ?? 0xFF2F6BFF),
    comments: const <FeedComment>[],
    followers: (m['followers'] as num?)?.toInt() ?? 0,
    bio: '${m['bio'] ?? ''}',
    defaultUrl: '${m['defaultUrl'] ?? ''}',
    qualityUrls: quality,
    avatarUrl: '${m['avatarUrl'] ?? ''}',
    width: (m['width'] as num?)?.toInt() ?? 0,
    height: (m['height'] as num?)?.toInt() ?? 0,
    bestUrl: '${m['bestUrl'] ?? ''}',
    createTime: (m['createTime'] as num?)?.toInt() ?? 0,
    location: '${m['location'] ?? ''}',
    images: (m['images'] is List)
        ? (m['images'] as List).whereType<String>().toList()
        : const <String>[],
    musicUrl: '${m['musicUrl'] ?? ''}',
    playUrls: (m['playUrls'] is List)
        ? (m['playUrls'] as List).whereType<String>().toList()
        : const <String>[],
    authorId: '${m['authorId'] ?? ''}',
    secUid: '${m['secUid'] ?? ''}',
  );
}

/// 一条弹幕：text + 相对视频开头的出现时间（毫秒）。
class DanmakuItem {
  const DanmakuItem({required this.text, required this.timeMs});

  final String text;
  final int timeMs;
}
