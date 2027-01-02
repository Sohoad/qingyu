import 'dart:async';

import 'package:flutter/foundation.dart';

import '../douyin/douyin_api.dart';
import '../player/native_player.dart';
import '../player/node_speed.dart';
import '../player/video_quality.dart';
import '../player/video_scale_mode.dart';
import '../settings/settings_controller.dart';
import 'feed_item.dart';
import 'sample_feed.dart';
import 'video_categories.dart';

/// 每个页面一个原生播放器句柄（ExoPlayer 渲染到 Flutter 外部纹理）。
class _PlayerHandle {
  _PlayerHandle({required this.playerId, required this.textureId});

  final int playerId;
  final int textureId;
  String? preparedUrl;
  int videoWidth = 0;
  int videoHeight = 0;
}

/// 竖滑视频流状态机（外部纹理版）：
/// - 每个页面一个 ExoPlayer，画面是 Flutter 的 Texture，滚动/手势全部走 Flutter；
/// - 常驻窗口 [index-1, index+2]：当前页播放，后面两条提前 prepare 好（首帧就绪），
///   滑过去直接 play；窗口外的播放器释放；
/// - 控件只在暂停时显示；滑动切换后复位为播放态。
class FeedController extends ChangeNotifier {
  FeedController({required this.player, required this.settings}) {
    // 先把持久化的设置读回来（循环播放等），避免重启后又变回默认。
    _looping = settings.loop;
    _watchedIds.addAll(settings.history.map((e) => e.id));
    _recentPlayed.addAll(settings.history.take(20).map((e) => e.id));
    _presentCategories.addAll(settings.topTabSnapshot);
    _subscription = player.events.listen(_onEvent);
    _autoQualityTimer =
        Timer.periodic(const Duration(seconds: 3), (_) => _autoQualityTick());
  }

  final NativeVideoPlayer player;
  final SettingsController settings;
  StreamSubscription<Map<String, Object?>>? _subscription;

  List<FeedItem> _items = const <FeedItem>[];
  int _index = 0;
  bool _paused = false;
  bool _buffering = false;
  bool _looping = true;
  bool _pausedBySystem = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  String? _error;
  String? _feedError;
  bool _feedLoading = true;
  bool _hasFeed = false;
  final Set<String> _likedIds = <String>{};
  final Set<String> _followedAuthors = <String>{};
  /// 最近观看过的 aweme_id（最新在前，最多 20 条）：随推荐请求回传给服务端做账号偏好。
  final List<String> _recentPlayed = <String>[];
  final Map<int, _PlayerHandle> _players = <int, _PlayerHandle>{}; // pageIndex -> 播放器
  final Set<int> _creating = <int>{};
  int _generation = 0;
  int _refreshIndex = 1;
  String _feedCursor = '0';
  bool _feedHasMore = true;
  final Set<String> _seenIds = <String>{};
  int _jumpToken = 0;
  int? _pendingJumpPage;
  bool _pendingJumpAnimate = false;
  bool _endingHandled = false;
  bool _loadingMore = false;
  bool _zoomLocked = false;
  final Set<String> _thumbProbed = <String>{};
  VideoQuality _autoChosen = VideoQuality.p1080;
  Timer? _autoQualityTimer;
  bool _autoSwitchInFlight = false;
  int _lowBandwidthTicks = 0;
  bool _nodeTestedThisLaunch = false;
  bool _nodeTesting = false;
  int _switchAtMs = 0;
  String _readyLoggedKey = '';
  /// 节点优选导致源错误过的视频：之后该视频改回原始地址。
  final Set<String> _nodeFailedIds = <String>{};
  /// 顶栏分类 tab 只显示当前视频列表里实际出现过的分类。
  Set<String> _presentCategories = <String>{};
  Set<String> get presentCategories => _presentCategories;
  /// 控制器提示消息（由 FeedPage 监听后弹顶部 toast）。
  String notice = '';
  int noticeSeq = 0;
  void postNotice(String msg) {
    notice = msg;
    noticeSeq++;
    notifyListeners();
  }

  /// 首次拿到视频时识别一次顶栏分类并持久化；之后刷流/翻页/回退都不再变化（设置里可手动重新识别）。
  void _ensurePresentCategories() {
    if (_presentCategories.isNotEmpty) return;
    final present = <String>{};
    for (final it in _items) {
      final id = VideoCategories.detect(it);
      if (id != null) present.add(id);
    }
    final act = activeTab;
    if (act != 'recommend' && act != 'featured') present.add(act);
    present.removeWhere((id) => VideoCategories.byId(id) == null);
    if (present.isEmpty) return;
    _presentCategories = present;
    unawaited(settings.setTopTabSnapshot(present.toList()));
    player.log('top tabs snapshot -> ${present.join(",")}');
  }

  /// 设置里「重新识别顶栏分类」：按当前视频列表重新计算并固定。
  Future<void> refreshTopTabSnapshot() async {
    _presentCategories = <String>{};
    _ensurePresentCategories();
    notifyListeners();
    player.log('top tabs snapshot refresh -> ${_presentCategories.join(",")}');
  }
  double _commentInset = 0;
  bool _commentsOpen = false;
  final Map<String, List<DanmakuItem>> _danmaku = <String, List<DanmakuItem>>{};
  final Set<String> _danmakuLoading = <String>{};
  final Set<String> _watchedIds = <String>{};
  final Map<String, Duration> _positions = <String, Duration>{};
  double _tempSpeed = 0;
  bool _loggedIn = false;
  bool _loginExpiredNotified = false;
  int _galleryIndex = 0;
  String _activeTab = 'recommend';
  _PlayerHandle? _galleryAudio;
  int _skipOverride = -1;
  bool _skipResumeOnce = false;
  String _pendingResumeId = '';
  int _pendingResumePosMs = 0;
  int _lastResumeSave = 0;

  /// 是否已登录抖音（没登录时点赞/评论/不感兴趣不可用）。
  bool get loggedIn => _loggedIn;

  Future<void> refreshLogin() async {
    final st = await DouyinApi.cookieStatus();
    final v = st['hasLogin'] == true;
    final expired = st['expired'] == true;
    final expAt = st['expiresAt'] is num ? (st['expiresAt'] as num).toInt() : 0;
    player.log('login state=$v expired=$expired expiresAt=$expAt');
    if (v != _loggedIn) {
      _loggedIn = v;
      notifyListeners();
    }
    if (expired && !_loginExpiredNotified) {
      _loginExpiredNotified = true;
      postNotice('抖音登录 Cookie 已过期，请到 高级设置 → 登录凭据 重新登录');
    }
  }

  bool get hasDanmakuSupport => true;

  List<FeedItem> get items => _items;
  int get index => _index;
  FeedItem get current => _items[_index];
  bool get paused => _paused;
  bool get buffering => _buffering;
  bool get looping => _looping;
  bool get feedLoading => _feedLoading;
  bool get hasFeed => _hasFeed;
  bool get feedHasMore => _feedHasMore;
  bool get loadingMore => _loadingMore;
  String? get error => _error;
  String? get feedError => _feedError;
  /// 当前是否是图集（图文）视频：进度条/位置按每张图 4 秒折算到 0..count*4s。
  bool get isGallery =>
      hasFeed && _items.isNotEmpty && _items[_index].isGallery;

  int get galleryIndex => _galleryIndex;

  void setGalleryIndex(int i) {
    if (!isGallery) return;
    final n = _items[_index].images.length;
    final v = i.clamp(0, n - 1);
    if (v == _galleryIndex) return;
    _galleryIndex = v;
    notifyListeners();
  }

  Duration get position => isGallery
      ? Duration(milliseconds: 4000 * _galleryIndex)
      : _position;
  Duration get duration => isGallery
      ? Duration(milliseconds: 4000 * _items[_index].images.length)
      : _duration;
  VideoScaleMode get scaleMode => settings.scaleMode;
  VideoQuality get quality => settings.quality;

  /// 控件（顶部标签、右侧按钮、标题、进度条、设置按钮）只在暂停时显示；
  /// 评论区打开时这些控件全部隐藏（只留视频/弹幕和评论区）。
  bool get showControls => _paused && !_commentsOpen;

  bool get commentsOpen => _commentsOpen;

  /// 评论区打开/关闭：打开时隐藏右侧控件、文案、顶栏。
  void setCommentsOpen(bool value) {
    if (_commentsOpen == value) return;
    _commentsOpen = value;
    final pid = _currentPlayerId;
    if (pid != null) {
      // 评论区展开时强制循环当前视频，不自动切下一条；收起后恢复用户的循环设置。
      unawaited(player.setLoop(pid, value ? true : _looping));
    }
    notifyListeners();
  }

  /// 视频被双指放大后锁定分页（单指拖动改为平移放大区域）。
  bool get zoomLocked => _zoomLocked;

  /// 列表被从头裁剪/需要切页时自增；FeedPage 看到变化就去 pendingJumpPage（没给就回当前页）。
  int get jumpToken => _jumpToken;
  int? get pendingJumpPage => _pendingJumpPage;
  bool get pendingJumpAnimate => _pendingJumpAnimate;

  void consumePendingJump() {
    _pendingJumpPage = null;
    _pendingJumpAnimate = false;
  }

  /// 请求 FeedPage 切到某页（animate=true 用切换动画，时长取设置里的 ms）。
  void requestJump(int page, {bool animate = false}) {
    if (page < 0 || page >= _items.length) return;
    _pendingJumpPage = page;
    _pendingJumpAnimate = animate;
    _jumpToken++;
    notifyListeners();
  }

  /// 从播放历史点一条：先请求详情拿新鲜播放地址，拿不到就用历史里的旧数据。
  /// 已在列表里就刷新该条并跳过去；不在就插到当前条后面再跳。
  Future<String?> playFromHistory(FeedItem saved) async {
    FeedItem? fresh;
    try {
      fresh = await DouyinApi.fetchAwemeDetail(saved.id);
    } catch (_) {
      fresh = null;
    }
    final item = fresh ?? saved;
    if (item.defaultUrl.isEmpty && item.bestUrl.isEmpty) {
      return '拿不到这条视频的播放地址';
    }
    player.log('playFromHistory ${saved.id} fresh=${fresh != null}');
    final existing = _items.indexWhere((e) => e.id == saved.id);
    if (existing >= 0) {
      final copy = <FeedItem>[..._items];
      copy[existing] = item;
      _items = List<FeedItem>.unmodifiable(copy);
      // 让该页重新 prepare 新地址。
      final h = _players[existing];
      if (h != null) h.preparedUrl = null;
      requestJump(existing, animate: true);
      return null;
    }
    final insertAt = (_index + 1).clamp(0, _items.length);
    _items = List<FeedItem>.unmodifiable(
      <FeedItem>[..._items.sublist(0, insertAt), item, ..._items.sublist(insertAt)],
    );
    _seenIds.add(item.id);
    final moved = <int, _PlayerHandle>{};
    _players.forEach((idx, h) {
      moved[idx >= insertAt ? idx + 1 : idx] = h;
    });
    _players
      ..clear()
      ..addAll(moved);
    requestJump(insertAt, animate: true);
    return null;
  }

  /// 打开评论区且开启“视频同步上移”时，底部留给评论区的像素高度。
  double get commentInset => _commentInset;

  void setCommentInset(double value) {
    final v = value < 0 ? 0.0 : value;
    if ((v - _commentInset).abs() < 0.5) return;
    _commentInset = v;
    notifyListeners();
  }

  /// 当前视频实际使用的播放地址（含清晰度策略）。
  String get currentUrl => hasFeed && _items.isNotEmpty ? _urlForItem(current) : '';

  /// 当前视频的弹幕。
  List<DanmakuItem> get currentDanmaku =>
      hasFeed && _items.isNotEmpty ? (_danmaku[current.id] ?? const <DanmakuItem>[]) : const <DanmakuItem>[];

  String _baseUrlForItem(FeedItem item) {
    if (item.isGallery) return '';
    final q = settings.quality;
    if (q == VideoQuality.auto) {
      if (settings.autoMaxQuality) return item.bestQualityUrl;
      return item.urlFor(_autoChosen);
    }
    return item.urlFor(q);
  }

  /// 优选节点只在视频 url_list 里真实带该节点地址时采用；不做跨节点 host 改写
  /// （签名不通用，硬改会起播慢甚至 Source error）。
  String _urlForItem(FeedItem item) {
    final base = _baseUrlForItem(item);
    if (base.isEmpty) return '';
    if (_nodeFailedIds.contains(item.id)) return base;
    final host = settings.preferredNode;
    if (host.isEmpty) return base;
    final onHost = item.urlOnHost(host);
    if (onHost != null && onHost.isNotEmpty) return onHost;
    return base;
  }

  /// 启动/手动节点测速：用真实视频地址测试各 CDN 节点，按耗时排序存设置；
  /// 自动优选模式下直接选最快节点作为后续播放节点。
  Future<void> runNodeSpeedTest(
      {String? sampleUrl, List<String>? presetUrls, bool manual = false}) async {
    if (_nodeTesting) return;
    final sampleUrls = <String>[];
    void addUrl(String u) {
      if (u.startsWith('http') && !sampleUrls.contains(u)) sampleUrls.add(u);
    }

    if (presetUrls != null) {
      for (final u in presetUrls) addUrl(u);
    }
    if (sampleUrl != null) addUrl(sampleUrl);
    for (final it in _items) {
      if (it.isGallery) continue;
      for (final u in it.playUrls) addUrl(u);
      addUrl(_baseUrlForItem(it));
      if (sampleUrls.length >= 16) break;
    }
    if (sampleUrls.isEmpty) return;
    final sample = sampleUrls.first;
    _nodeTesting = true;
    try {
      player.log('node test start host=${NodeSpeedTester.hostOf(sample)} samples=${sampleUrls.length}');
      final results = await NodeSpeedTester.test(sampleUrls);
      await settings.setNodeResults(results.map((e) => e.toJson()).toList());
      final ok = results.where((e) => e.ok).toList();
      if (ok.isEmpty) {
        player.log('node test: all failed');
        return;
      }
      for (final r in results.take(8)) {
        player.log('node ${r.ok ? 'OK' : '--'} ${r.host} ${r.ms}ms ${r.kbps}KB/s');
      }
      if (settings.nodeAutoSelect) {
        await settings.setPreferredNode(ok.first.host);
        player.log('node auto pick ${ok.first.host} (${ok.first.ms}ms)');
      }
      if (manual) await _applyNodeToCurrent();
    } finally {
      _nodeTesting = false;
    }
  }

  /// 设置里切换「自动优选（推荐）」：选最近一次测速里最快的可用节点。
  Future<void> setAutoNodePreferred() async {
    await settings.setNodeAutoSelect(true);
    for (final e in settings.nodeResults) {
      if (e['ok'] == true) {
        await settings.setPreferredNode('${e['host']}');
        break;
      }
    }
    if (settings.preferredNode.isEmpty) {
      await runNodeSpeedTest(manual: true);
    } else {
      await _applyNodeToCurrent();
    }
    notifyListeners();
  }

  /// 手动指定某个节点作为播放节点。
  Future<void> selectNode(String host) async {
    await settings.setNodeAutoSelect(false);
    await settings.setPreferredNode(host);
    player.log('node manual select $host');
    await _applyNodeToCurrent();
    notifyListeners();
  }

  Future<void> _applyNodeToCurrent() async {
    if (!_hasFeed || _items.isEmpty) return;
    final h = _players[_index];
    if (h == null) return;
    final saved = _position;
    final wasPaused = _paused;
    h.preparedUrl = null;
    await _syncWindow(playCurrent: !wasPaused);
    final cur = _players[_index];
    if (saved > Duration.zero && cur != null) {
      await player.seekTo(cur.playerId, saved);
    }
  }

  Future<void> _autoQualityTick() async {
    if (!_hasFeed || settings.quality != VideoQuality.auto) return;
    if (settings.autoMaxQuality || _paused || _error != null) return;
    if (_autoSwitchInFlight || _buffering) return;
    final bps = await player.getBandwidthEstimate();
    if (bps <= 0) return;
    final target = bps >= 2500000
        ? VideoQuality.p1080
        : (bps >= 1200000 ? VideoQuality.p720 : VideoQuality.p540);
    if (target == _autoChosen) {
      _lowBandwidthTicks = 0;
      return;
    }
    // 降档要连续 3 次（约 9 秒）测得低带宽才执行，避免瞬时波动来回重载同一视频造成卡顿。
    if (target.index > _autoChosen.index) {
      _lowBandwidthTicks++;
      if (_lowBandwidthTicks < 3) return;
    }
    _lowBandwidthTicks = 0;
    _autoChosen = target;
    player.log('auto quality bps=$bps -> ${target.id}');
    await _reloadCurrentForQuality();
  }

  Future<void> _reloadCurrentForQuality() async {
    final handle = _players[_index];
    if (handle == null || !_hasFeed || _items.isEmpty) return;
    final item = current;
    final url = _urlForItem(item);
    if (handle.preparedUrl == url) return;
    final saved = _position;
    final wasPaused = _paused;
    _autoSwitchInFlight = true;
    try {
      handle.preparedUrl = url;
      _buffering = true;
      notifyListeners();
      await player.prepare(
        handle.playerId,
        url,
        autoPlay: !wasPaused,
        videoWidth: item.width,
        videoHeight: item.height,
      );
      if (saved > Duration.zero) {
        await player.seekTo(handle.playerId, saved);
      }
    } finally {
      _autoSwitchInFlight = false;
    }
  }

  void setZoomLocked(bool value) {
    if (_zoomLocked == value) return;
    _zoomLocked = value;
    notifyListeners();
  }

  int? get _currentPlayerId => _players[_index]?.playerId;

  /// 第 pageIndex 页的纹理 id（尚未创建/已释放时为 null）。
  int? textureIdFor(int pageIndex) => _players[pageIndex]?.textureId;

  /// 第 pageIndex 页视频宽高比（宽/高），未知时默认竖屏 9:16。
  double aspectFor(int pageIndex) {
    final handle = _players[pageIndex];
    final w = handle?.videoWidth ?? 0;
    final h = handle?.videoHeight ?? 0;
    if (w > 0 && h > 0) return w / h;
    if (pageIndex >= 0 && pageIndex < _items.length) {
      final item = _items[pageIndex];
      if (item.width > 0 && item.height > 0) return item.width / item.height;
    }
    return 9 / 16;
  }

  /// 把接口下发的已点赞 / 已关注状态并入本地集合（刷到的视频要显示真实状态）。
  void _seedItemState(FeedItem item) {
    if (item.isDigg) _likedIds.add(item.id);
    if (item.isFollow && item.authorId.isNotEmpty) {
      _followedAuthors.add(item.authorId);
    }
  }

  bool isLiked(FeedItem item) => _likedIds.contains(item.id);

  bool isFollowed(FeedItem item) =>
      item.authorId.isNotEmpty && _followedAuthors.contains(item.authorId);

  /// 点赞：本地先切换，同时调抖音点赞接口（没登录/凭据时接口会被拒，回滚本地状态）。
  /// 返回 (是否成功, 失败原因)。
  Future<(bool, String)> toggleLike(FeedItem item) async {
    if (!_loggedIn) await refreshLogin();
    if (!_loggedIn) return (false, '请先登录抖音账号');
    final nowLiked = !_likedIds.remove(item.id);
    if (nowLiked) _likedIds.add(item.id);
    notifyListeners();
    final ok = await DouyinApi.diggAweme(item.id, nowLiked);
    if (!ok) {
      // 接口拒绝（登录态失效/缺互动凭据）：回滚本地状态，避免显示假点赞。
      if (nowLiked) {
        _likedIds.remove(item.id);
      } else {
        _likedIds.add(item.id);
      }
      notifyListeners();
      final why = DouyinApi.lastActionMessage;
      player.log('digg ${item.id} failed: $why');
      return (false, why.isEmpty ? '点赞失败（服务端拒绝）' : '点赞失败：$why');
    }
    player.log('digg ${item.id} liked=$nowLiked apiOk=$ok');
    return (true, '');
  }

  /// 关注 / 取消关注作者。
  Future<(bool, String)> toggleFollow(FeedItem item) async {
    if (item.authorId.isEmpty) return (false, '缺少作者 uid，无法关注');
    if (!_loggedIn) await refreshLogin();
    if (!_loggedIn) return (false, '请先登录抖音账号');
    final nowFollow = !_followedAuthors.contains(item.authorId);
    if (nowFollow) {
      _followedAuthors.add(item.authorId);
    } else {
      _followedAuthors.remove(item.authorId);
    }
    notifyListeners();
    final ok = await DouyinApi.followUser(item.authorId, nowFollow);
    if (!ok) {
      if (nowFollow) {
        _followedAuthors.remove(item.authorId);
      } else {
        _followedAuthors.add(item.authorId);
      }
      notifyListeners();
      final why = DouyinApi.lastActionMessage;
      player.log('follow ${item.authorId} failed: $why');
      return (false, why.isEmpty ? '关注失败（服务端拒绝）' : '关注失败：$why');
    }
    player.log('follow ${item.authorId} follow=$nowFollow apiOk=$ok');
    return (true, nowFollow ? '已关注' : '已取消关注');
  }

  /// 不感兴趣：调抖音不感兴趣接口，并把这条从当前列表移除、接着播下一条。
  Future<String?> dislikeCurrent() async {
    if (!_hasFeed || _items.isEmpty) return '没有可操作的视频';
    if (!_loggedIn) await refreshLogin();
    if (!_loggedIn) return '请先登录抖音账号';
    final item = current;
    var ok = false;
    try {
      ok = await DouyinApi.dislikeAweme(item.id);
    } catch (_) {
      ok = false;
    }
    player.log('dislike ${item.id} apiOk=$ok');
    // 本地移出，接着播下一条
    final removeAt = _index;
    final next = <FeedItem>[..._items]..removeAt(removeAt);
    final removedHandle = _players.remove(removeAt);
    if (removedHandle != null) player.dispose(removedHandle.playerId);
    final moved = <int, _PlayerHandle>{};
    _players.forEach((idx, h) {
      moved[idx > removeAt ? idx - 1 : idx] = h;
    });
    _players
      ..clear()
      ..addAll(moved);
    if (next.isEmpty) {
      notifyListeners();
      await reloadFeed();
    } else {
      _items = List<FeedItem>.unmodifiable(next);
      if (_index >= _items.length) _index = _items.length - 1;
      _endingHandled = false;
      _paused = false;
      _pausedBySystem = false;
      _error = null;
      _buffering = true;
      _position = Duration.zero;
      _duration = Duration.zero;
      notifyListeners();
      await _syncWindow(playCurrent: true);
      unawaited(_ensureDanmaku(current));
      _watchedIds.add(current.id);
      unawaited(settings.addHistory(current));
      if (_index >= _items.length - 8) unawaited(_loadMore());
    }
    return ok ? null : '接口未生效（需要登录/互动凭据），已在本地移除该视频';
  }

  // ---------------- 数据源 ----------------

  Future<void> init() async {
    await refreshLogin();
    await reloadFeed();
  }

  /// 顶栏切换「推荐 / 精选」：重置列表并重新拉流（当前 tab 会持久化，重启后恢复）。
  /// 当前生效的顶栏 tab：被隐藏或未知分类回落到推荐。
  String get activeTab {
    final t = settings.feedTab;
    if (t == 'recommend') return t;
    if (t == 'featured') return settings.isFeedTabHidden('featured') ? 'recommend' : t;
    if (VideoCategories.byId(t) != null && !settings.isFeedTabHidden(t)) return t;
    return 'recommend';
  }

  /// 设置里隐藏/显示了顶栏分类后调用：若当前 tab 失效则重新加载，否则只刷新界面。
  Future<void> onCategoryTabsChanged() async {
    final next = activeTab;
    notifyListeners();
    if (next == _activeTab) return;
    player.log('active tab changed -> $next (reload)');
    _generation++;
    _disposeAllPlayers();
    _items = const <FeedItem>[];
    _index = 0;
    _hasFeed = false;
    await reloadFeed();
  }

  Future<void> setFeedTab(String tab) async {
    final next = tab.trim().isEmpty ? 'recommend' : tab.trim();
    if (next == settings.feedTab) return;
    await settings.setFeedTab(next);
    player.log('feed tab -> $next');
    _generation++;
    _disposeAllPlayers();
    _items = const <FeedItem>[];
    _index = 0;
    _hasFeed = false;
    _feedCursor = '0';
    await settings.setFeedCursor('0');
    await reloadFeed();
  }

  /// 当前视频的最佳播放地址（悬浮小窗播放列表用）。
  String videoUrlFor(FeedItem it) => _urlForItem(it);

  /// 上滑到底部时由界面触发继续加载。
  Future<void> loadMoreNow() => _loadMore();

  /// 「换一批」：随机多跳几页重新拉一批新视频（不复用上次播放的那条）。
  Future<void> shuffleFeed() async {
    _skipOverride = 2 + (DateTime.now().microsecondsSinceEpoch % 6);
    _skipResumeOnce = true;
    player.log('shuffle feed skip=$_skipOverride');
    await reloadFeed();
    _skipOverride = -1;
    _skipResumeOnce = false;
  }

  int _lastSkippedLow = 0;

  /// 美女/颜值类偏好加权（推荐 tab 排序用，词表在 VideoCategories）。
  int _beautyScore(FeedItem item) => VideoCategories.beautyScore(item);

  /// 推荐流低质过滤：只剔除文案明显带 AI 生成 / 短剧标记的内容（账号流里点赞数普遍偏低，不再按点赞卡）。
  bool _isLowQualityItem(FeedItem item) {
    final d = '${item.caption} ${item.author}';
    if (d.trim().isNotEmpty &&
        RegExp(
                r'(AI生成|AI制作|AI绘制|AI绘画|AI视频|AI创作|aigc|即梦|可灵|sora|人工智能生成|数字人|短剧|漫剧|微短剧|小剧场|剧场版|短剧集|大结局|全集|第[0-9一二三四五六七八九十]+集|霸总|霸道总裁|重生|穿越|逆袭|闪婚|甜宠|虐恋)',
                caseSensitive: false)
            .hasMatch(d)) {
      return true;
    }
    return false;
  }

  Future<void> reloadFeed() async {
    _feedLoading = true;
    _feedError = null;
    notifyListeners();
    try {
      // 未登录时抖音会直接返回 blocked：先确认登录态，给出明确提示。
      final loginSt = await DouyinApi.cookieStatus();
      _loggedIn = loginSt['hasLogin'] == true;
      if (!_loggedIn) {
        if (loginSt['expired'] == true) {
          throw StateError('抖音登录已过期（登录 Cookie 有效期 60 天）：请到 高级设置 → 登录凭据 重新登录后再刷推荐流。');
        }
        throw StateError('尚未登录抖音：请点下方「填写 Cookie」→「抖音网页登录」，登录后再刷推荐流。');
      }
      // 重启后也要把播放历史里的过滤掉：第一页不足 4 条未播过的就继续翻页补，
      // 一直补到有足够的没看过的视频（最多翻 4 页）；全被过滤才降级用第一页。
      final watched = <String>{..._watchedIds};
      final collected = <FeedItem>[];
      final seen = <String>{};
      var firstPage = <FeedItem>[];
      var cursor = '0';
      var hasMore = true;
      var pages = 0;
      _lastSkippedLow = 0;
      // 每次启动随机跳过 0~1 页（接口单次约 3 秒，跳太多启动很慢；推荐结果本身会随时间变化）。
      final baseSkip = _skipOverride >= 0
          ? _skipOverride
          : (DateTime.now().microsecondsSinceEpoch ~/ 1000) % 2;
      const baseRefresh = 1;
      var skipped = 0;
      final tab = activeTab;
      _activeTab = tab;
      // 推荐 tab 以竖屏为主（每批最多留 1 条横屏）；精选不过滤方向；分类 tab 按关键词自动归类过滤。
      final recommendTab = tab == 'recommend';
      final featuredTab = tab == 'featured';
      final categoryTab = (recommendTab || featuredTab) ? null : tab;
      final skipPages = categoryTab != null ? 0 : baseSkip;
      final maxPages = categoryTab != null ? 8 : 8;
      final targetCount = categoryTab != null ? 4 : 5;
      Future<void>? nodeFuture;
      var landscapeKept = 0;

      void maybeStartNodeTest(List<FeedItem> items) {
        if (nodeFuture != null || !settings.nodeAutoSelect || _nodeTestedThisLaunch) {
          return;
        }
        final urls = <String>[];
        for (final it in items) {
          if (it.isGallery) continue;
          for (final u in it.playUrls) {
            if (u.startsWith('http') && !urls.contains(u)) urls.add(u);
          }
          final b = _baseUrlForItem(it);
          if (b.startsWith('http') && !urls.contains(b)) urls.add(b);
          if (urls.length >= 12) break;
        }
        if (urls.isNotEmpty) {
          _nodeTestedThisLaunch = true;
          nodeFuture = runNodeSpeedTest(sampleUrl: urls.first, presetUrls: urls);
        }
      }

      // 统一并发翻页：分类 tab 每批 4 页，推荐/精选每批 2 页（接口单次约 3 秒，并发把首屏压到约 1 轮）。
      final batchSize = categoryTab != null ? 4 : 2;
      while (pages < maxPages && collected.length < targetCount && hasMore) {
        final batch = <int>[];
        for (var k = 0; k < batchSize && pages + k < maxPages; k++) {
          batch.add(pages + k);
        }
        final results = await Future.wait(batch.map((p) {
          return DouyinApi.fetchFeed(
            count: 20,
            refreshIndex: baseRefresh + p,
            cursor: cursor,
            watchIds: List<String>.from(_recentPlayed),
            likeIds: _likedIds.take(10).toList(),
          ).then<FeedPage?>((v) => v, onError: (_) => null);
        }));
        var any = false;
        for (var bi = 0; bi < results.length; bi++) {
          final page = results[bi];
          final pageIndex = batch[bi];
          if (page == null || page.items.isEmpty) continue;
          any = true;
          maybeStartNodeTest(page.items);
          if (pageIndex < skipPages) {
            skipped++;
            player.log('reload skip page=$pageIndex/$skipPages (fresh start)');
            continue;
          }
          if (firstPage.isEmpty) firstPage = page.items;
          for (final item in page.items) {
            if (!seen.add(item.id)) continue;
            if (_isLowQualityItem(item)) {
              _lastSkippedLow++;
              continue;
            }
            if (categoryTab != null && !VideoCategories.matches(item, categoryTab)) {
              continue;
            }
            if (recommendTab && item.width > item.height) {
              if (landscapeKept >= 1) continue;
              landscapeKept++;
            }
            collected.add(item);
          }
        }
        pages += batch.length;
        hasMore = any;
        if (!any) break;
      }
      player.log(
          'reload tab=$tab pages=$pages skipped=$skipped skipPages=$skipPages collected=${collected.length} beauty=${collected.where((e) => _beautyScore(e) > 0).length} watched=${watched.length}');
      var needBackfill = false;
      if (categoryTab != null && collected.isEmpty) {
        // 指定分类没拉到对应数据：自动回退到推荐并提示（不拿无关视频充数）。
        final label = VideoCategories.byId(categoryTab)?.label ?? categoryTab;
        player.log('category $categoryTab empty -> fallback recommend');
        await settings.setFeedTab('recommend');
        _activeTab = 'recommend';
        postNotice('「$label」暂时没有拉到相关视频，已回到推荐');
        await reloadFeed();
        return;
      }
      if (collected.isEmpty) {
        // 先降级显示第一页（保证有内容），后台继续翻页找没看过的。
        collected.addAll(firstPage);
        needBackfill = true;
      }
      if (collected.isEmpty) {
        throw StateError(
            '「${VideoCategories.byId(tab)?.label ?? tab}」暂时没有拉到视频，请稍后重试或换一批。');
      }
      if (!needBackfill && collected.length > 1) {
        // 推荐 tab：美女/颜值类加权优先；各 tab 都竖屏优先，再按点赞从高到低。
        collected.sort((a, b) {
          if (recommendTab) {
            final ab = _beautyScore(a);
            final bb = _beautyScore(b);
            if (ab != bb) return bb.compareTo(ab);
          }
          final ap = a.height >= a.width ? 1 : 0;
          final bp = b.height >= b.width ? 1 : 0;
          if (ap != bp) return bp.compareTo(ap);
          return b.likes.compareTo(a.likes);
        });
      }
      // 上次退出时的视频：找到它放第一位并记下进度，_applyFeed 里恢复 seek。
      final rId = settings.resumeId;
      final rPos = settings.resumePosMs;
      if (!needBackfill && !_skipResumeOnce && categoryTab == null && rId.isNotEmpty && rPos > 1000) {
        FeedItem? target;
        for (final it in collected) {
          if (it.id == rId) {
            target = it;
            break;
          }
        }
        if (target == null) {
          for (final it in settings.history) {
            if (it.id == rId) {
              target = it;
              break;
            }
          }
        }
        if (target != null) {
          collected.removeWhere((e) => e.id == rId);
          collected.insert(0, target);
          _pendingResumeId = rId;
          _pendingResumePosMs = rPos;
        }
      }
      _feedCursor = cursor;
      _feedHasMore = hasMore;
      unawaited(settings.setFeedCursor(cursor));
      // 下次 loadMore 的 refresh_index 接着本次翻到的位置继续。
      _refreshIndex = baseRefresh + pages - 1;
      // 等启动节点测速结束再应用视频列表：第一次 prepare 就用最快节点。
      if (nodeFuture != null) {
        try {
          await nodeFuture;
        } catch (_) {}
      }
      await _applyFeed(collected);
      if (needBackfill) unawaited(_loadMore());
    } catch (e) {
      player.log('reloadFeed error: $e');
      _feedLoading = false;
      _feedError = '$e';
      notifyListeners();
    }
  }

  /// 加载失败时的兜底：先用演示数据（方便继续测播放器）。
  void useDemoFeed() {
    _refreshIndex = 1;
    _applyFeed(kSampleFeed);
  }

  Future<void> _applyFeed(List<FeedItem> list) async {
    _generation++;
    _disposeAllPlayers();
    _positions.clear();
    _galleryIndex = 0;
    _tempSpeed = 0;
    final incoming = list;
    _seenIds
      ..clear()
      ..addAll(incoming.map((e) => e.id));
    for (final it in incoming) {
      _seedItemState(it);
    }
    _items = List<FeedItem>.unmodifiable(incoming);
    _ensurePresentCategories();
    final list2 = incoming;
    player.log(
      'feed applied count=${list2.length} raw=${list.length} skippedAds=${DouyinApi.lastSkippedAds} '
      'skippedLow=$_lastSkippedLow '
      'scaleMode=${settings.scaleMode.id} '
      'dims=${list2.take(8).map((e) => '${e.width}x${e.height}').join(',')} '
      'locs=${list2.take(6).map((e) => e.location).where((s) => s.isNotEmpty).join(" | ")}',
    );
    _index = 0;
    _pendingJumpPage = 0;
    _pendingJumpAnimate = false;
    _jumpToken++;
    _feedLoading = false;
    _feedError = null;
    _hasFeed = true;
    _error = null;
    _buffering = true;
    _paused = false;
    _pausedBySystem = false;
    _zoomLocked = false;
    _position = Duration.zero;
    _duration = Duration.zero;
    notifyListeners();
    await _syncWindow(playCurrent: true);
    if (current.isGallery) {
      // 图集没有播放器事件，直接结束缓冲态。
      _buffering = false;
      _error = null;
      notifyListeners();
    }
    unawaited(_ensureDanmaku(current));
    // 恢复上次退出时的播放进度（准备完成后 seek 到记录的位置）。
    if (_pendingResumeId.isNotEmpty && current.id == _pendingResumeId) {
      final ms = _pendingResumePosMs;
      _pendingResumeId = '';
      _pendingResumePosMs = 0;
      _positions[current.id] = Duration(milliseconds: ms);
      if (ms > 0) {
        Future<void>.delayed(const Duration(milliseconds: 400), () {
          if (!_hasFeed || _items.isEmpty) return;
          if (_items[_index].id == current.id) {
            seekTo(Duration(milliseconds: ms));
          }
        });
      }
    }
    _endingHandled = false;
    _watchedIds.add(current.id);
    unawaited(settings.addHistory(current).then((_) {
      player.log('history size=${settings.history.length}');
    }));
    // 预缓存后面 6 条，数据不够就立刻再拉。
    if (_items.length - _index < 12) unawaited(_loadMore());
  }

  /// 实时分页：follow/feed 用 cursor 翻页；按 aweme_id 全局去重（刷过的绝不重复出现）；
  /// 某一页全是重复时自动拿新 cursor 再翻，最多连翻 4 次。
  Future<void> _loadMore({int retries = 0, int chain = 0}) async {
    if (_loadingMore || !_hasFeed || !_feedHasMore) return;
    _loadingMore = true;
    final gen = _generation;
    var recycle = false;
    try {
      final tab = activeTab;
      _activeTab = tab;
      final recommendTab = tab == 'recommend';
      final featuredTab = tab == 'featured';
      final categoryTab = (recommendTab || featuredTab) ? null : tab;
      final maxRetries = categoryTab != null ? 8 : 4;
      // 推荐每次拉 1 页；分类 tab 一次并行 4 页（每页只回约 5 条，命中少，串行会非常慢）。
      final batchSize = categoryTab != null ? 4 : 1;
      final List<FeedPage?> pages = [];
      final startRefresh = _refreshIndex + 1;
      if (batchSize == 1) {
        final page = await DouyinApi.fetchFeed(
          count: 20,
          refreshIndex: startRefresh,
          cursor: _feedCursor,
          watchIds: List<String>.from(_recentPlayed),
          likeIds: _likedIds.take(10).toList(),
        );
        pages.add(page);
        _refreshIndex = startRefresh;
        _feedCursor = page.cursor;
        _feedHasMore = page.hasMore;
        unawaited(settings.setFeedCursor(_feedCursor));
      } else {
        final results = await Future.wait(List.generate(batchSize, (k) {
          return DouyinApi.fetchFeed(
            count: 20,
            refreshIndex: startRefresh + k,
            cursor: _feedCursor,
            watchIds: List<String>.from(_recentPlayed),
            likeIds: _likedIds.take(10).toList(),
          ).then<FeedPage?>((v) => v, onError: (_) => null);
        }));
        pages.addAll(results);
        _refreshIndex = startRefresh + batchSize - 1;
        var lastCursor = _feedCursor;
        var anyMore = false;
        for (final p in results) {
          if (p == null) continue;
          if (p.cursor.isNotEmpty) lastCursor = p.cursor;
          if (p.hasMore) anyMore = true;
        }
        _feedCursor = lastCursor;
        _feedHasMore = anyMore;
      }
      if (gen != _generation) return;
      final fresh = <FeedItem>[];
      var gotCount = 0;
      for (final page in pages) {
        if (page == null) continue;
        gotCount += page.items.length;
        for (final item in page.items) {
          if (!_seenIds.add(item.id)) continue;
          if (_isLowQualityItem(item)) {
            _lastSkippedLow++;
            continue;
          }
          if (categoryTab != null && !VideoCategories.matches(item, categoryTab)) {
            continue;
          }
          // 推荐 tab 后续页也只收竖屏；精选/分类 tab 不过滤方向。
          if (recommendTab && item.width > item.height) continue;
          fresh.add(item);
        }
      }
      player.log(
        'loadMore idx=$_refreshIndex pages=$batchSize got=$gotCount fresh=${fresh.length} '
        'total=${_items.length + fresh.length} hasMore=$_feedHasMore '
        'dims=${fresh.take(8).map((e) => '${e.width}x${e.height}').join(',')}',
      );
      if (fresh.isNotEmpty) {
        for (final it in fresh) {
          _seedItemState(it);
        }
        _items = List<FeedItem>.unmodifiable([..._items, ...fresh]);
        notifyListeners();
        await _syncWindow(playCurrent: false);
        if (chain < 6 && _items.length - _index < 10) {
          _loadingMore = false;
          await _loadMore(retries: 0, chain: chain + 1);
          return;
        }
      } else if (_feedHasMore && retries < maxRetries) {
        _loadingMore = false;
        await _loadMore(retries: retries + 1);
        return;
      } else if (_feedHasMore && chain == 0 && retries >= maxRetries) {
        // 游标翻到尽头全是重复/空页：换一批新视频重新开始。
        player.log('loadMore exhausted -> shuffle');
        recycle = true;
      }
    } catch (e) {
      player.log('loadMore error: $e');
    } finally {
      _loadingMore = false;
      if (recycle) unawaited(shuffleFeed());
    }
  }

  /// 刷得够多以后，把前面看过的视频从列表/播放器/弹幕缓存里清掉（保留身后 12 条）。
  void _trimHistory() {
    if (_items.length <= 60 || _index < 30) return;
    final drop = _index - 12;
    if (drop <= 0) return;
    final dropIds = _items.take(drop).map((e) => e.id).toSet();
    _items = List<FeedItem>.unmodifiable(_items.sublist(drop));
    final moved = <int, _PlayerHandle>{};
    final dropped = <_PlayerHandle>[];
    _players.forEach((idx, h) {
      if (idx < drop) {
        dropped.add(h);
      } else {
        moved[idx - drop] = h;
      }
    });
    _players
      ..clear()
      ..addAll(moved);
    for (final h in dropped) {
      player.dispose(h.playerId);
    }
    for (final id in dropIds) {
      _danmaku.remove(id);
      _positions.remove(id);
    }
    _index -= drop;
    _pendingJumpPage = _index;
    _pendingJumpAnimate = false;
    _jumpToken++;
    player.log('trim history drop=$drop index=$_index total=${_items.length}');
    notifyListeners();
  }

  void _disposeAllPlayers() {
    final old = _players.values.toList();
    _players.clear();
    _creating.clear();
    for (final h in old) {
      player.dispose(h.playerId);
    }
    final ga = _galleryAudio;
    _galleryAudio = null;
    if (ga != null) player.dispose(ga.playerId);
  }

  // ---------------- 播放器窗口管理 ----------------

  /// 维护常驻窗口：当前页 + 前 1 条 + 后 2 条。窗口外的播放器释放。
  Future<void> _syncWindow({required bool playCurrent}) async {
    if (!_hasFeed || _items.isEmpty) return;
    final gen = _generation;
    final window = <int>{};
    for (var i = _index - 1; i <= _index + 8; i++) {
      if (i >= 0 && i < _items.length) window.add(i);
    }
    final stale = _players.keys.where((k) => !window.contains(k)).toList();
    for (final k in stale) {
      final h = _players.remove(k);
      if (h != null) player.dispose(h.playerId);
    }
    for (final i in window) {
      // 图集没有视频流，不创建播放器。
      if (_items[i].isGallery) continue;
      var handle = _players[i];
      if (handle == null) {
        if (_creating.contains(i)) continue;
        _creating.add(i);
        final res = await player.create();
        player.log('create page=$i res=$res');
        _creating.remove(i);
        if (gen != _generation) {
          final pid = (res?['playerId'] as num?)?.toInt();
          if (pid != null) player.dispose(pid);
          return;
        }
        if (res == null) continue;
        handle = _PlayerHandle(
          playerId: (res['playerId'] as num).toInt(),
          textureId: (res['textureId'] as num).toInt(),
        );
        _players[i] = handle;
        player.log('player created page=$i id=${handle.playerId} texture=${handle.textureId}');
        notifyListeners();
      }
      final item = _items[i];
      final url = _urlForItem(item);
      final isCurrent = i == _index;
      if (handle.preparedUrl != url) {
        handle.preparedUrl = url;
        await player.setLoop(handle.playerId, _looping);
        final prepareSw = Stopwatch()..start();
        await player.prepare(
          handle.playerId,
          url,
          autoPlay: isCurrent && playCurrent,
          videoWidth: item.width,
          videoHeight: item.height,
        );
        player.log(
            'prepare page=$i took=${prepareSw.elapsedMilliseconds}ms host=${Uri.tryParse(url)?.host ?? ''} auto=${isCurrent && playCurrent}');
        await player.setSpeed(
          handle.playerId,
          isCurrent && _tempSpeed > 0 ? _tempSpeed : settings.playbackSpeed,
        );
        if (isCurrent) {
          _buffering = true;
          _error = null;
          _position = Duration.zero;
          _duration = Duration.zero;
          notifyListeners();
          unawaited(_probeThumb(url));
        }
      } else if (isCurrent && playCurrent) {
        await player.play(handle.playerId);
      }
    }
    await _syncGalleryAudio();
  }

  /// 图集背景音乐：当前是图集且有 musicUrl 时用独立播放器循环播放；否则释放。
  Future<void> _syncGalleryAudio() async {
    final need = _hasFeed &&
        _items.isNotEmpty &&
        _items[_index].isGallery &&
        _items[_index].musicUrl.isNotEmpty;
    if (!need) {
      final h = _galleryAudio;
      _galleryAudio = null;
      if (h != null) await player.dispose(h.playerId);
      return;
    }
    final url = _items[_index].musicUrl;
    var h = _galleryAudio;
    if (h == null) {
      final res = await player.create();
      if (res == null) return;
      h = _PlayerHandle(
        playerId: (res['playerId'] as num).toInt(),
        textureId: (res['textureId'] as num).toInt(),
      );
      _galleryAudio = h;
    }
    if (h.preparedUrl != url) {
      h.preparedUrl = url;
      await player.setLoop(h.playerId, true);
      await player.prepare(h.playerId, url, autoPlay: !_paused, videoWidth: 0, videoHeight: 0);
      await player.setSpeed(h.playerId, settings.playbackSpeed);
      player.log('gallery music on id=${h.playerId} url=${url.length > 60 ? url.substring(0, 60) : url}');
    } else if (_paused) {
      await player.pause(h.playerId);
    } else {
      await player.play(h.playerId);
    }
  }

  /// 诊断：当前视频准备后抽一帧，确认进度条预览（MediaMetadataRetriever）能取到帧。
  Future<void> _probeThumb(String url) async {
    if (!_thumbProbed.add(url)) return;
    final bytes = await player.fetchThumbnail(url, const Duration(seconds: 1));
    final short = url.length > 70 ? url.substring(0, 70) : url;
    player.log('thumb probe len=${bytes?.length ?? -1} url=$short');
  }

  /// 滑到下一/上一条：旧页暂停回零，新页（已预加载）直接播放，控件复位为隐藏。
  Future<void> onPageChanged(int index) async {
    _switchAtMs = DateTime.now().millisecondsSinceEpoch;
    _readyLoggedKey = '';
    player.log('onPageChanged -> $index');
    if (index == _index || index < 0 || index >= _items.length) return;
    _rememberPosition();
    _rememberPlayed(_items[_index].id);
    _tempSpeed = 0;
    final old = _players[_index];
    if (old != null) {
      await player.pause(old.playerId);
    }
    _index = index;
    _galleryIndex = 0;
    _endingHandled = false;
    _zoomLocked = false;
    _paused = false;
    _pausedBySystem = false;
    _error = null;
    _buffering = true;
    _position = Duration.zero;
    _duration = Duration.zero;
    notifyListeners();
    await _syncWindow(playCurrent: true);
    if (current.isGallery) {
      _buffering = false;
      _error = null;
      notifyListeners();
    }
    // 切回之前看过的视频：接着上次的位置播（而不是从头）。
    final saved = _positions[current.id];
    final curHandle = _players[_index];
    if (saved != null && saved > Duration.zero && curHandle != null) {
      await player.seekTo(curHandle.playerId, saved);
      _position = saved;
      notifyListeners();
    }
    _rememberPlayed(current.id);
    player.log(
        'page switched idx=$index took=${DateTime.now().millisecondsSinceEpoch - _switchAtMs}ms paused=$_paused buffering=$_buffering');
    unawaited(_ensureDanmaku(current));
    _watchedIds.add(current.id);
    unawaited(settings.addHistory(current));
    _trimHistory();
    // 后面不足 6 条就继续拉实时流。
    if (_index >= _items.length - 10) {
      unawaited(_loadMore());
    }
  }

  /// 记录最近看过的视频 id（最新在前，最多 20 条），随推荐请求作为账号偏好回传。
  void _rememberPlayed(String id) {
    if (id.isEmpty) return;
    _recentPlayed.remove(id);
    _recentPlayed.insert(0, id);
    if (_recentPlayed.length > 20) {
      _recentPlayed.removeRange(20, _recentPlayed.length);
    }
  }

  /// 记住当前视频播放位置（切走前调用）；已播完的记为零（下次从头）。
  void _rememberPosition() {
    if (!_hasFeed || _items.isEmpty) return;
    final id = _items[_index].id;
    final pos = _position;
    if (pos <= Duration.zero) return;
    final dur = _duration;
    if (dur > Duration.zero &&
        pos >= dur - const Duration(milliseconds: 500)) {
      _positions.remove(id);
    } else {
      _positions[id] = pos;
    }
  }

  // ---------------- 倍速控制 ----------------

  /// 设置常规播放倍率，并应用到所有已创建的播放器。
  Future<void> setPlaybackSpeed(double v) async {
    await settings.setPlaybackSpeed(v);
    final rate = settings.playbackSpeed;
    for (final h in _players.values) {
      await player.setSpeed(h.playerId, rate);
    }
    notifyListeners();
  }

  /// 长按快进期间的临时倍率（1.5 / 2.0 / 3.0），松手用 clearTempSpeed 恢复。
  Future<void> setTempSpeed(double rate) async {
    if ((_tempSpeed - rate).abs() < 0.001) return;
    _tempSpeed = rate;
    final pid = _currentPlayerId;
    if (pid != null) await player.setSpeed(pid, rate);
  }

  Future<void> clearTempSpeed() async {
    if (_tempSpeed <= 0) return;
    _tempSpeed = 0;
    final pid = _currentPlayerId;
    if (pid != null) await player.setSpeed(pid, settings.playbackSpeed);
  }

  // ---------------- 控制 ----------------

  Future<void> togglePause() async {
    player.log('tap -> togglePause (paused=$_paused)');
    if (_error != null) {
      await retry();
      return;
    }
    final playerId = _currentPlayerId;
    _pausedBySystem = false;
    _paused = !_paused;
    notifyListeners();
    final ga = _galleryAudio;
    if (ga != null) {
      if (_paused) {
        await player.pause(ga.playerId);
      } else {
        await player.play(ga.playerId);
      }
    }
    if (playerId == null) return;
    if (_paused) {
      await player.pause(playerId);
    } else {
      await player.play(playerId);
    }
  }

  /// 退到后台：暂停并显示“已暂停”HUD；回前台时自动继续。
  Future<void> pauseBySystem() async {
    if (_paused) return;
    _paused = true;
    _pausedBySystem = true;
    notifyListeners();
    final playerId = _currentPlayerId;
    if (playerId != null) await player.pause(playerId);
    final ga = _galleryAudio;
    if (ga != null) await player.pause(ga.playerId);
  }

  /// 清除「系统暂停」标记（例如用户主动关掉悬浮小窗），返回 App 后保持暂停。
  void clearSystemPauseFlag() {
    _pausedBySystem = false;
  }

  Future<void> resumeFromSystem() async {
    if (!_pausedBySystem) return;
    _pausedBySystem = false;
    _paused = false;
    notifyListeners();
    final playerId = _currentPlayerId;
    if (playerId != null) await player.play(playerId);
    final ga = _galleryAudio;
    if (ga != null) await player.play(ga.playerId);
  }

  Future<void> retry() async {
    if (!_hasFeed) {
      await reloadFeed();
      return;
    }
    _error = null;
    _paused = false;
    _buffering = true;
    notifyListeners();
    final handle = _players[_index];
    if (handle != null) handle.preparedUrl = null;
    await _syncWindow(playCurrent: true);
  }

  /// 拖动进度条（暂停中）：把目标时间下发给当前播放器，画面实时跟到该帧。
  Future<void> seekTo(Duration position) async {
    if (isGallery) {
      // 图集：进度条按每张 4 秒折算，拖动即切到对应那张图。
      final n = _items[_index].images.length;
      if (n <= 0) return;
      final idx = (position.inMilliseconds / 4000).round().clamp(0, n - 1);
      if (idx != _galleryIndex) {
        _galleryIndex = idx;
        notifyListeners();
      }
      return;
    }
    final playerId = _currentPlayerId;
    if (playerId == null) return;
    var ms = position.inMilliseconds;
    if (ms < 0) ms = 0;
    final total = _duration.inMilliseconds;
    if (total > 0 && ms > total) ms = total;
    _position = Duration(milliseconds: ms);
    notifyListeners();
    await player.seekTo(playerId, _position);
  }

  Future<void> setScaleMode(VideoScaleMode mode) async {
    await settings.setScaleMode(mode);
    notifyListeners();
  }

  Future<void> setLoop(bool value) async {
    _looping = value;
    notifyListeners();
    await settings.setLoop(value);
    for (final h in _players.values) {
      await player.setLoop(h.playerId, value);
    }
  }

  /// 全局清晰度切换：当前页按新档位重载并保持进度，其它页成为当前页时按新档位重载。
  Future<void> setQuality(VideoQuality quality) async {
    if (quality == settings.quality) return;
    await settings.setQuality(quality);
    final savedPosition = _position;
    final wasPaused = _paused;
    notifyListeners();
    final handle = _players[_index];
    if (handle == null) return;
    final item = current;
    final url = _urlForItem(item);
    handle.preparedUrl = url;
    _error = null;
    _buffering = true;
    notifyListeners();
    await player.prepare(
      handle.playerId,
      url,
      autoPlay: !wasPaused,
      videoWidth: item.width,
      videoHeight: item.height,
    );
    if (savedPosition > Duration.zero) {
      await player.seekTo(handle.playerId, savedPosition);
    }
  }

  Future<void> setAutoMaxQuality(bool value) async {
    await settings.setAutoMaxQuality(value);
    notifyListeners();
    await _reloadCurrentForQuality();
  }

  Future<void> setControlStyle(String id, ControlStyle style) async {
    await settings.setControlStyle(id, style);
    notifyListeners();
  }

  Future<void> setSwitchSpeedMs(int ms) async {
    await settings.setPageSwitchMs(ms);
    notifyListeners();
  }

  Future<void> setCommentPushVideoUp(bool value) async {
    await settings.setCommentPushVideoUp(value);
    notifyListeners();
  }

  Future<void> setDanmakuEnabled(bool value) async {
    await settings.setDanmakuEnabled(value);
    notifyListeners();
  }

  Future<void> setDanmakuSize(int value) async {
    await settings.setDanmakuSize(value);
    notifyListeners();
  }

  Future<void> setDanmakuRows(int value) async {
    await settings.setDanmakuRows(value);
    notifyListeners();
  }

  Future<void> setDanmakuOpacity(double value) async {
    await settings.setDanmakuOpacity(value);
    notifyListeners();
  }

  /// 拉当前视频的弹幕（带缓存），拿到后通知刷新。
  Future<void> _ensureDanmaku(FeedItem item) async {
    if (item.isGallery) return;
    if (_danmaku.containsKey(item.id) || _danmakuLoading.contains(item.id)) return;
    _danmakuLoading.add(item.id);
    var list = await DouyinApi.fetchDanmaku(
      item.id,
      durationMs: _duration.inMilliseconds,
    );
    if (list.isEmpty) {
      // 抖音弹幕接口对很多视频返回空，就用这条视频的真实评论当弹幕（分散到时间轴上）。
      try {
        final page = await DouyinApi.fetchComments(item.id, cursor: 0, count: 20);
        list = <DanmakuItem>[];
        for (var i = 0; i < page.comments.length; i++) {
          final text = page.comments[i].text.replaceAll('\n', ' ').trim();
          if (text.isEmpty) continue;
          list.add(DanmakuItem(
            text: text.length > 40 ? text.substring(0, 40) : text,
            timeMs: 1500 + i * 2200,
          ));
        }
      } catch (_) {
        // 评论也拿不到就留空。
      }
    }
    _danmakuLoading.remove(item.id);
    _danmaku[item.id] = list;
    player.log('danmaku loaded ${item.id} count=${list.length}');
    if (hasFeed && _items.isNotEmpty && current.id == item.id) {
      notifyListeners();
    }
  }

  /// 当前视频播完（未开循环）：自动切到下一条。
  void _onVideoEnded() {
    if (_index + 1 < _items.length) {
      requestJump(_index + 1, animate: true);
    } else {
      unawaited(_loadMore());
    }
  }

  /// 播放中节流记录「当前视频 + 进度」，关 App 再打开接着播。
  void _saveResumeThrottled() {
    if (!_hasFeed || _items.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastResumeSave < 1500) return;
    _lastResumeSave = now;
    settings.setResumeState(_items[_index].id, _position.inMilliseconds);
  }

  // ---------------- 事件 ----------------

  void _onEvent(Map<String, Object?> event) {
    final playerId = (event['playerId'] as num?)?.toInt();
    if (playerId == null || playerId < 0) return;
    _PlayerHandle? handle;
    for (final h in _players.values) {
      if (h.playerId == playerId) {
        handle = h;
        break;
      }
    }
    switch (event['type']) {
      case 'status':
        if (handle != null) {
          final vw = (event['videoWidth'] as num?)?.toInt() ?? 0;
          final vh = (event['videoHeight'] as num?)?.toInt() ?? 0;
          if (vw > 0 && vh > 0 && (handle.videoWidth != vw || handle.videoHeight != vh)) {
            handle.videoWidth = vw;
            handle.videoHeight = vh;
            player.log('videoSize player=$playerId ${vw}x$vh');
            notifyListeners();
          }
        }
        if (playerId != _currentPlayerId) return;
        _buffering = event['buffering'] == true;
        if (!_buffering && _error == null && _switchAtMs > 0) {
          final key = '$_index|$_switchAtMs';
          if (_readyLoggedKey != key) {
            _readyLoggedKey = key;
            player.log(
                'page ready idx=$_index afterSwitch=${DateTime.now().millisecondsSinceEpoch - _switchAtMs}ms pos=${_position.inMilliseconds}');
          }
        }
        _duration =
            Duration(milliseconds: (event['durationMs'] as num?)?.toInt() ?? 0);
        final pos = event['positionMs'] as num?;
        if (pos != null) _position = Duration(milliseconds: pos.toInt());
        _saveResumeThrottled();
        // 关闭循环播放时：播完自动切下一条。
        if (event['state'] == 'ended' &&
            !_looping &&
            !_endingHandled &&
            !_commentsOpen) {
          _endingHandled = true;
          _onVideoEnded();
        }
        notifyListeners();
      case 'position':
        if (playerId != _currentPlayerId) return;
        final pos = event['positionMs'] as num?;
        final dur = event['durationMs'] as num?;
        if (pos != null) _position = Duration(milliseconds: pos.toInt());
        if (dur != null) _duration = Duration(milliseconds: dur.toInt());
        _saveResumeThrottled();
        notifyListeners();
      case 'error':
        if (handle != null) handle.preparedUrl = null;
        if (playerId != _currentPlayerId) return;
        // 优选节点导致 Source error：该视频改回原始地址重试一次（之后不再对该视频用优选节点）。
        final item = current;
        final prefHost = settings.preferredNode;
        final baseUrl = _baseUrlForItem(item);
        if (prefHost.isNotEmpty &&
            !_nodeFailedIds.contains(item.id) &&
            baseUrl.isNotEmpty &&
            NodeSpeedTester.hostOf(baseUrl) != prefHost) {
          _nodeFailedIds.add(item.id);
          player.log('player error on node $prefHost -> fallback original for ${item.id}');
          _error = null;
          _buffering = true;
          notifyListeners();
          final saved = _position;
          unawaited(() async {
            final h = _players[_index];
            if (h == null) return;
            await player.prepare(
              h.playerId,
              baseUrl,
              autoPlay: !_paused,
              videoWidth: item.width,
              videoHeight: item.height,
            );
            if (saved > Duration.zero) {
              await player.seekTo(h.playerId, saved);
            }
          }());
          return;
        }
        _error = event['message'] as String? ?? '播放失败';
        _paused = true;
        _buffering = false;
        notifyListeners();
    }
  }

  @override
  void dispose() {
    if (_hasFeed && _items.isNotEmpty) {
      settings.setResumeState(_items[_index].id, _position.inMilliseconds);
    }
    _generation++;
    _autoQualityTimer?.cancel();
    _disposeAllPlayers();
    _subscription?.cancel();
    super.dispose();
  }
}
