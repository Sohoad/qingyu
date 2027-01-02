import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../douyin/douyin_api.dart';
import '../feed/feed_item.dart';
import '../feed/feed_controller.dart';
import '../player/native_player.dart';
import '../widgets/top_toast.dart';

/// 作者主页：真实资料（头像/昵称/抖音号/简介/粉丝/获赞/作品数）+ 作品列表 + 关注红色加号。
class UserProfilePage extends StatefulWidget {
  const UserProfilePage({super.key, required this.item, this.controller});

  final FeedItem item;
  final FeedController? controller;

  @override
  State<UserProfilePage> createState() => _UserProfilePageState();
}

class _UserProfilePageState extends State<UserProfilePage> {
  final ScrollController _scroll = ScrollController();
  UserProfile? _profile;
  bool _loadingProfile = true;
  final List<FeedItem> _works = <FeedItem>[];
  bool _loadingWorks = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  int _cursor = 0;
  bool _following = false;
  bool _followBusy = false;

  String get _secUid => (_profile?.secUid.isNotEmpty == true)
      ? _profile!.secUid
      : widget.item.secUid;

  @override
  void initState() {
    super.initState();
    _following = widget.item.isFollow;
    _scroll.addListener(_onScroll);
    _loadProfile();
    _loadPosts(reset: true);
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 400) {
      _loadPosts();
    }
  }

  Future<void> _loadProfile() async {
    final sec = widget.item.secUid;
    if (sec.isEmpty) {
      setState(() => _loadingProfile = false);
      return;
    }
    final p = await DouyinApi.fetchUserProfile(sec);
    if (!mounted) return;
    setState(() {
      _profile = p;
      _loadingProfile = false;
      if (p != null) _following = p.isFollow;
    });
    // 作品列表 init 时若还没有 secUid，等资料回来后再拉。
    if (_works.isEmpty && !_loadingMore && _secUid.isNotEmpty) {
      await _loadPosts(reset: true);
    }
  }

  Future<void> _loadPosts({bool reset = false}) async {
    if (_loadingMore) return;
    if (!reset && !_hasMore) return;
    if (_secUid.isEmpty) {
      setState(() => _loadingWorks = false);
      return;
    }
    _loadingMore = true;
    if (reset) {
      setState(() {
        _loadingWorks = true;
        _works.clear();
        _hasMore = true;
        _cursor = 0;
      });
    }
    final page = await DouyinApi.fetchUserPosts(_secUid, maxCursor: _cursor);
    if (!mounted) return;
    setState(() {
      _loadingMore = false;
      _loadingWorks = false;
      final ids = _works.map((e) => e.id).toSet();
      for (final w in page.items) {
        if (ids.add(w.id)) _works.add(w);
      }
      final c = int.tryParse(page.cursor) ?? _cursor;
      _cursor = c;
      _hasMore = page.hasMore && page.items.isNotEmpty;
    });
  }

  Future<void> _toggleFollow() async {
    if (_followBusy) return;
    final uid = (_profile?.uid.isNotEmpty == true)
        ? _profile!.uid
        : widget.item.authorId;
    if (uid.isEmpty) {
      showTopToast(context, '缺少作者 uid，无法关注');
      return;
    }
    setState(() => _followBusy = true);
    final target = !_following;
    final ok = await DouyinApi.followUser(uid, target);
    if (!mounted) return;
    setState(() {
      _followBusy = false;
      if (ok) _following = target;
    });
    final why = DouyinApi.lastActionMessage;
    showTopToast(
        context,
        ok
            ? (target ? '已关注' : '已取消关注')
            : (why.isNotEmpty ? '操作失败：$why' : '操作失败'));
  }

  @override
  Widget build(BuildContext context) {
    final p = _profile;
    final name = p?.nickname ?? widget.item.author;
    final avatar = p?.avatarUrl.isNotEmpty == true
        ? p!.avatarUrl
        : widget.item.avatarUrl;
    final sig = p?.signature ?? widget.item.bio;
    final fans = p?.followerCount ?? widget.item.followers;
    final likes = p?.totalFavorited ?? widget.item.totalFavorited;
    final works = p?.awemeCount ?? widget.item.awemeCount;
    final unique = p?.uniqueId ?? '';
    final headers = const {
      'Referer': 'https://www.douyin.com/',
      'User-Agent':
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/155.0.0.0 Safari/537.36',
    };
    return Scaffold(
      backgroundColor: const Color(0xFF101114),
      body: CustomScrollView(
        controller: _scroll,
        slivers: [
          SliverAppBar(
            pinned: true,
            backgroundColor: const Color(0xFF101114),
            title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
            actions: [
              IconButton(
                tooltip: '复制主页信息',
                icon: const Icon(Icons.ios_share_rounded),
                onPressed: () async {
                  await Clipboard.setData(
                    ClipboardData(
                        text: '$name${unique.isNotEmpty ? '（抖音号 $unique）' : ''}'),
                  );
                  if (!context.mounted) return;
                  showTopToast(context, '主页信息已复制',
                      duration: const Duration(seconds: 1));
                },
              ),
            ],
          ),
          SliverToBoxAdapter(
            child: Container(
              height: 110,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [widget.item.accent, const Color(0xFF1A1C22)],
                ),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      SizedBox(
                        width: 84,
                        height: 92,
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Container(
                              width: 80,
                              height: 80,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: widget.item.accent,
                                border: Border.all(color: Colors.white, width: 2),
                                image: avatar.isNotEmpty
                                    ? DecorationImage(
                                        image: NetworkImage(avatar, headers: headers),
                                        fit: BoxFit.cover,
                                      )
                                    : null,
                              ),
                              alignment: Alignment.center,
                              child: avatar.isEmpty
                                  ? Text(
                                      name.isEmpty ? '?' : name.characters.first,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 30,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    )
                                  : null,
                            ),
                            if (!_following)
                              Positioned(
                                left: 0,
                                right: 4,
                                bottom: 0,
                                child: Center(
                                  child: GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: _toggleFollow,
                                    child: Container(
                                      width: 26,
                                      height: 26,
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFFF2C55),
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                            color: Colors.white, width: 1.8),
                                      ),
                                      child: const Icon(Icons.add_rounded,
                                          color: Colors.white, size: 18),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              name,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 20,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              unique.isNotEmpty
                                  ? '抖音号：$unique'
                                  : '主页：${widget.item.secUid}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  color: Colors.white54, fontSize: 12),
                            ),
                            const SizedBox(height: 8),
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: _following
                                    ? Colors.white70
                                    : const Color(0xFFFF2C55),
                                side: BorderSide(
                                    color: _following
                                        ? Colors.white24
                                        : const Color(0xFFFF2C55)),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 4),
                                minimumSize: const Size(0, 30),
                              ),
                              onPressed: _followBusy ? null : _toggleFollow,
                              icon: Icon(
                                _following
                                    ? Icons.check_rounded
                                    : Icons.add_rounded,
                                size: 16,
                              ),
                              label: Text(_following ? '已关注' : '关注'),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (sig.isNotEmpty)
                    Text(
                      sig,
                      style: const TextStyle(
                          color: Colors.white70, fontSize: 13, height: 1.4),
                    ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      _Stat(label: '粉丝', value: _fmt(fans)),
                      _Stat(label: '获赞', value: _fmt(likes)),
                      _Stat(label: '作品', value: _fmt(works > 0 ? works : _works.length)),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SliverToBoxAdapter(
            child: Divider(height: 1, color: Colors.white12),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Row(
                children: [
                  const Text(
                    '作品',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    _loadingProfile ? '加载中…' : '（${_works.length}）',
                    style: const TextStyle(color: Colors.white38, fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
          if (_loadingWorks)
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 40),
                child: Center(
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                ),
              ),
            )
          else if (_works.isEmpty)
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 40),
                child: Center(
                  child: Text('暂无公开作品',
                      style: TextStyle(color: Colors.white38, fontSize: 13)),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 24),
              sliver: SliverGrid(
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  mainAxisSpacing: 3,
                  crossAxisSpacing: 3,
                  childAspectRatio: 0.72,
                ),
                delegate: SliverChildBuilderDelegate(
                  (context, index) => _WorkTile(
                    item: _works[index],
                    headers: headers,
                    onTap: () => _openWork(context, _works[index]),
                  ),
                  childCount: _works.length,
                ),
              ),
            ),
          if (_loadingMore)
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.only(bottom: 16),
                child: Center(
                  child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  void _openWork(BuildContext context, FeedItem item) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => item.isGallery
            ? _WorkGalleryPage(item: item)
            : _WorkVideoPage(item: item),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 17,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: const TextStyle(color: Colors.white54, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

class _WorkTile extends StatelessWidget {
  const _WorkTile({
    required this.item,
    required this.headers,
    required this.onTap,
  });

  final FeedItem item;
  final Map<String, String> headers;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cover = item.coverUrl.isNotEmpty
        ? item.coverUrl
        : (item.isGallery ? item.images.first : '');
    return GestureDetector(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Container(color: Color.lerp(item.accent, const Color(0xFF1A1C22), 0.6)),
            if (cover.isNotEmpty)
              Image.network(
                cover,
                fit: BoxFit.cover,
                headers: headers,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            Positioned(
              left: 6,
              bottom: 6,
              child: Row(
                children: [
                  Icon(
                    item.isGallery
                        ? Icons.photo_library_rounded
                        : Icons.play_circle_outline_rounded,
                    color: Colors.white,
                    size: 14,
                  ),
                  const SizedBox(width: 3),
                  Text(
                    _fmt(item.likes),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 作品图集查看页：左右滑，完整显示（contain），实况图在当前页播放。
class _WorkGalleryPage extends StatefulWidget {
  const _WorkGalleryPage({required this.item});

  final FeedItem item;

  @override
  State<_WorkGalleryPage> createState() => _WorkGalleryPageState();
}

class _WorkGalleryPageState extends State<_WorkGalleryPage> {
  late final PageController _pc = PageController();
  int _index = 0;
  int? _livePid;
  int? _liveTid;

  static const Map<String, String> _headers = {
    'Referer': 'https://www.douyin.com/',
    'User-Agent':
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/155.0.0.0 Safari/537.36',
  };

  @override
  void dispose() {
    final pid = _livePid;
    if (pid != null) unawaited(NativeVideoPlayer.instance.dispose(pid));
    _pc.dispose();
    super.dispose();
  }

  Future<void> _syncLive(int index) async {
    final imgs = widget.item.galleryImages;
    final img = index < imgs.length ? imgs[index] : null;
    final needLive = img != null && img.isLive && img.videoUrl.isNotEmpty;
    if (!needLive) {
      final pid = _livePid;
      _livePid = null;
      if (mounted && _liveTid != null) setState(() => _liveTid = null);
      if (pid != null) unawaited(NativeVideoPlayer.instance.dispose(pid));
      return;
    }
    final old = _livePid;
    _livePid = null;
    if (old != null) unawaited(NativeVideoPlayer.instance.dispose(old));
    final res = await NativeVideoPlayer.instance.create();
    if (!mounted) {
      final pid0 = (res?['playerId'] as num?)?.toInt();
      if (pid0 != null) await NativeVideoPlayer.instance.dispose(pid0);
      return;
    }
    if (res == null) return;
    final pid = (res['playerId'] as num).toInt();
    final tid = (res['textureId'] as num).toInt();
    setState(() {
      _livePid = pid;
      _liveTid = tid;
    });
    try {
      await NativeVideoPlayer.instance.setLoop(pid, true);
      await NativeVideoPlayer.instance.prepare(pid, img.videoUrl, autoPlay: true);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final imgs = widget.item.galleryImages;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text('${_index + 1}/${imgs.length}'),
      ),
      body: PageView.builder(
        controller: _pc,
        itemCount: imgs.length,
        onPageChanged: (i) {
          setState(() => _index = i);
          _syncLive(i);
        },
        itemBuilder: (context, i) {
          final img = imgs[i];
          final tid = _liveTid;
          return Stack(
            fit: StackFit.expand,
            children: [
              Center(
                child: Image.network(
                  img.url,
                  fit: BoxFit.contain,
                  headers: _headers,
                  errorBuilder: (_, _, _) => const Icon(
                    Icons.broken_image_outlined,
                    color: Colors.white24,
                    size: 42,
                  ),
                ),
              ),
              if (img.isLive && tid != null && i == _index)
                Center(
                  child: FittedBox(
                    fit: BoxFit.contain,
                    child: SizedBox(
                      width: (img.width > 0 ? img.width : 9).toDouble(),
                      height: (img.height > 0 ? img.height : 16).toDouble(),
                      child: Texture(textureId: tid),
                    ),
                  ),
                ),
              if (img.isLive)
                const Positioned(
                  left: 12,
                  bottom: 16,
                  child: Text('实况',
                      style: TextStyle(color: Colors.white70, fontSize: 12)),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// 作品视频查看页：原生播放器循环播放 + 点击暂停/继续。
class _WorkVideoPage extends StatefulWidget {
  const _WorkVideoPage({required this.item});

  final FeedItem item;

  @override
  State<_WorkVideoPage> createState() => _WorkVideoPageState();
}

class _WorkVideoPageState extends State<_WorkVideoPage> {
  int? _pid;
  int? _tid;
  bool _paused = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    final url = widget.item.bestQualityUrl.isNotEmpty
        ? widget.item.bestQualityUrl
        : widget.item.defaultUrl;
    if (url.isEmpty) {
      setState(() => _failed = true);
      return;
    }
    final res = await NativeVideoPlayer.instance.create();
    if (!mounted) {
      final pid0 = (res?['playerId'] as num?)?.toInt();
      if (pid0 != null) await NativeVideoPlayer.instance.dispose(pid0);
      return;
    }
    if (res == null) {
      setState(() => _failed = true);
      return;
    }
    final pid = (res['playerId'] as num).toInt();
    final tid = (res['textureId'] as num).toInt();
    setState(() {
      _pid = pid;
      _tid = tid;
    });
    try {
      await NativeVideoPlayer.instance.setLoop(pid, true);
      await NativeVideoPlayer.instance.prepare(pid, url, autoPlay: true);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    final pid = _pid;
    _pid = null;
    if (pid != null) unawaited(NativeVideoPlayer.instance.dispose(pid));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tid = _tid;
    final w = widget.item.width > 0 ? widget.item.width : 9;
    final h = widget.item.height > 0 ? widget.item.height : 16;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(widget.item.caption.isEmpty
            ? '作品'
            : widget.item.caption),
        titleTextStyle: const TextStyle(color: Colors.white, fontSize: 14),
      ),
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () async {
          final pid = _pid;
          if (pid == null) return;
          if (_paused) {
            await NativeVideoPlayer.instance.play(pid);
          } else {
            await NativeVideoPlayer.instance.pause(pid);
          }
          if (mounted) setState(() => _paused = !_paused);
        },
        child: _failed || tid == null
            ? const Center(
                child: Text('视频加载失败',
                    style: TextStyle(color: Colors.white54)),
              )
            : Center(
                child: FittedBox(
                  fit: BoxFit.contain,
                  child: SizedBox(
                    width: w.toDouble(),
                    height: h.toDouble(),
                    child: Texture(textureId: tid),
                  ),
                ),
              ),
      ),
    );
  }
}

String _fmt(int count) {
  if (count >= 100000000) {
    final y = count / 100000000;
    return '${y.toStringAsFixed(y >= 10 ? 0 : 1)}亿';
  }
  if (count >= 10000) {
    final w = count / 10000;
    return '${w.toStringAsFixed(w >= 10 ? 0 : 1)}万';
  }
  return '$count';
}