import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../douyin/douyin_api.dart';
import '../pages/advanced_settings_page.dart';
import '../pages/credentials_page.dart';
import '../pages/download_page.dart';
import '../pages/history_page.dart';
import '../pages/search_page.dart';
import '../pages/user_profile_page.dart';
import '../player/native_player.dart';
import '../player/video_scale_mode.dart';
import '../settings/settings_controller.dart';
import '../stat/stat_service.dart';
import '../widgets/ambient_backdrop.dart';
import '../widgets/disclaimer_dialog.dart';
import '../widgets/emoji_text.dart';
import '../widgets/top_toast.dart';
import 'feed_controller.dart';
import 'feed_item.dart';
import 'video_categories.dart';

/// 抖音式竖屏视频流：每页一个原生播放器（当前页播放、相邻页预加载），竖向 PageView 平滑滑动。
/// HUD（顶部标签/右侧按钮/文案/进度条/设置）只在暂停时构建。
class FeedPage extends StatefulWidget {
  const FeedPage({super.key, required this.controller});

  final FeedController controller;

  @override
  State<FeedPage> createState() => _FeedPageState();
}

class _FeedPageState extends State<FeedPage> with WidgetsBindingObserver {
  late final PageController _pageController;
  bool? _lastLandscape;
  int _lastJumpToken = 0;
  bool _panelOpen = false;
  bool _bgHandled = false;
  bool _miniActive = false;
  /// 进后台时当前视频在列表里的索引（小窗播放列表从它开始，回来时对齐）；
  /// 小窗收起的视频索引/进度（引擎被系统回收后从原生取回，等 feed 加载好再跳）。
  int? _miniBaseIndex;
  List<int>? _pendingMiniExpand;
  /// 上拉到底部等待下一批视频（底部拉出「加载中」）；加载好后自动切到下一条。
  bool _waitingNext = false;
  bool _loadingNextTriggered = false;
  /// inactive 瞬间暂停时记住原本是否在播放（小窗 autoplay 用）。
  bool _leaveWasPlaying = false;
  String _miniSourceKey = '';
  bool _miniEnabledLast = false;
  int _lastNoticeSeq = 0;

  FeedController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _pageController = PageController();
    WidgetsBinding.instance.addObserver(this);
    _controller.addListener(_onControllerChanged);
    NativeVideoPlayer.instance.onMiniAction = (action, args) {
      if (!mounted) return;
      _controller.player.log('miniAction $action args=$args');
      if (action == 'expand') {
        _miniActive = false;
        // 已经通过 miniAction 对齐过，清掉原生挂起记录，避免恢复时重复跳。
        unawaited(NativeVideoPlayer.instance.consumeMiniExpand());
        // 小窗里可能已经自动切到下一条，回到 App 时对齐到小窗当前视频。
        final idx = (args['index'] as num?)?.toInt() ?? 0;
        final pos = (args['positionMs'] as num?)?.toInt() ?? 0;
        _jumpFromMini(idx, pos);
      } else if (action == 'closed') {
        _miniActive = false;
        _controller.clearSystemPauseFlag();
      }
    };
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _controller.init();
      _syncSystemUi();
      _maybeShowDisclaimer();
      unawaited(_applyPendingMiniExpand());
      _pushMiniSource();
    });
  }

  /// 首次启动：弹出免责声明（10 秒阅读倒计时），同意后保存标记不再弹。
  Future<void> _maybeShowDisclaimer() async {
    final settings = _controller.settings;
    if (settings.disclaimerAccepted || !mounted) return;
    final ok = await showDisclaimerDialog(context);
    if (ok == true) {
      await settings.acceptDisclaimer();
      await AppStat.setAuthorized(true);
      await AppStat.start();
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onControllerChanged);
    WidgetsBinding.instance.removeObserver(this);
    _pageController.dispose();
    super.dispose();
  }

  String _lastTab = '';

  /// 小窗收起后回到 App：对齐到小窗当时播的那一条并恢复进度。
  void _jumpFromMini(int idx, int pos) {
    if (!_controller.hasFeed || _controller.items.isEmpty) {
      _pendingMiniExpand = <int>[idx, pos];
      return;
    }
    final base = _miniBaseIndex ?? _controller.index;
    final target = (base + idx).clamp(0, _controller.items.length - 1);
    _controller.requestJump(target, animate: false);
    if (pos > 1000) {
      Future<void>.delayed(const Duration(milliseconds: 900), () {
        if (mounted) _controller.seekTo(Duration(milliseconds: pos));
      });
    }
  }

  Future<void> _applyPendingMiniExpand() async {
    final info = await NativeVideoPlayer.instance.consumeMiniExpand();
    if (info == null || !mounted) return;
    final idx = (info['index'] as num?)?.toInt() ?? 0;
    final pos = (info['positionMs'] as num?)?.toInt() ?? 0;
    _jumpFromMini(idx, pos);
  }

  /// 把当前小窗可播列表/循环/宽高比缓存到原生：退后台时原生 onPause 直接秒弹小窗（不等 Dart 异步）。
  void _pushMiniSource() {
    final c = _controller;
    final s = c.settings;
    if (_miniEnabledLast != s.miniPlayerEnabled) {
      _miniEnabledLast = s.miniPlayerEnabled;
      unawaited(NativeVideoPlayer.instance.setMiniEnabled(s.miniPlayerEnabled));
    }
    if (!c.hasFeed || c.items.isEmpty) return;
    final key = '${c.index}|${c.items.length}|${c.looping}|${c.items[c.index].id}';
    if (key == _miniSourceKey) return;
    _miniSourceKey = key;
    final items = <Map<String, String>>[];
    for (var i = c.index; i < c.items.length && items.length < 8; i++) {
      final it = c.items[i];
      final url = c.videoUrlFor(it);
      if (url.isEmpty) continue;
      items.add(<String, String>{'url': url, 'title': it.author});
    }
    if (items.isEmpty) return;
    unawaited(NativeVideoPlayer.instance.updateMiniSource(
      items: items,
      loop: c.looping,
      aspect: c.aspectFor(c.index),
    ));
  }

  /// 上拉到底部：在底部露出「加载中」，并去拉下一批视频。
  void _onPullUpForMore() {
    if (_waitingNext) return;
    setState(() => _waitingNext = true);
    unawaited(_loadAndAdvance());
  }

  Future<void> _loadAndAdvance() async {
    if (_loadingNextTriggered) return;
    _loadingNextTriggered = true;
    final before = _controller.items.length;
    try {
      await _controller.loadMoreNow();
    } finally {
      _loadingNextTriggered = false;
    }
    if (!mounted) return;
    if (_controller.items.length > before) {
      _maybeAutoAdvance();
    } else if (_waitingNext) {
      // 没拿到新内容：收起底部加载态。
      setState(() => _waitingNext = false);
    }
  }

  /// 加载出了新视频且用户还在底部等待：自动切到下一条播放。
  void _maybeAutoAdvance() {
    if (!_waitingNext) return;
    if (_controller.items.length <= _controller.index + 1) return;
    _waitingNext = false;
    final target = _controller.index + 1;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_pageController.hasClients) return;
      _pageController.animateToPage(
        target,
        duration: Duration(milliseconds: _controller.settings.pageSwitchMs),
        curve: Curves.easeOutCubic,
      );
    });
  }

  void _onControllerChanged() {
    if (!mounted) return;
    _syncSystemUi();
    if (_controller.noticeSeq != _lastNoticeSeq) {
      _lastNoticeSeq = _controller.noticeSeq;
      final msg = _controller.notice;
      if (msg.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) showTopToast(context, msg);
        });
      }
    }
    if (_pendingMiniExpand != null && _controller.hasFeed) {
      final p = _pendingMiniExpand!;
      _pendingMiniExpand = null;
      _jumpFromMini(p[0], p[1]);
    }
    _pushMiniSource();
    _maybeAutoAdvance();
    // 顶栏切换「推荐/精选」后回到第一页。
    final tab = _controller.settings.feedTab;
    if (_lastTab.isEmpty) {
      _lastTab = tab;
    } else if (tab != _lastTab) {
      _lastTab = tab;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pageController.hasClients) _pageController.jumpToPage(0);
      });
    }
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncSystemUi();
    });
  }

  String _lastUiMode = '';

  /// 系统栏模式：
  ///  - 横屏：沉浸式（隐藏状态栏/导航栏）；
  ///  - 竖屏播放中：按「播放时隐藏系统状态栏」开关决定；
  ///  - 竖屏暂停：按「暂停时显示系统状态栏」开关决定。
  void _syncSystemUi() {
    final views = WidgetsBinding.instance.platformDispatcher.views;
    if (views.isEmpty) return;
    final size = views.first.physicalSize;
    final landscape = size.width > size.height;
    final rotated = _lastLandscape != null && _lastLandscape != landscape;
    _lastLandscape = landscape;
    // 横竖屏切换时，把当前打开的评论区/设置窗口关掉，避免横屏面板留在竖屏里。
    if (rotated && _panelOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _panelOpen) Navigator.of(context).maybePop();
      });
    }
    final s = _controller.settings;
    final playing = !_controller.paused;
    bool immersive;
    if (landscape) {
      immersive = true;
    } else if (playing) {
      immersive = s.hideBarsWhenPlaying;
    } else {
      immersive = !s.showBarsWhenPaused;
    }
    final key = '${landscape ? 'L' : 'P'}${immersive ? 'I' : 'E'}';
    if (key == _lastUiMode) return;
    _lastUiMode = key;
    SystemChrome.setEnabledSystemUIMode(
      immersive ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: immersive ? Colors.transparent : Colors.black,
      systemNavigationBarIconBrightness: Brightness.light,
    ));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        _bgHandled = false;
        _controller.player.log('lifecycle resumed miniActive=$_miniActive');
        _leaveWasPlaying = false;
        if (_miniActive) {
          _miniActive = false;
          unawaited(NativeVideoPlayer.instance.hideMiniPlayer());
        }
        _controller.resumeFromSystem();
        unawaited(_applyPendingMiniExpand());
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        _controller.player.log('lifecycle $state bgHandled=$_bgHandled miniActive=$_miniActive');
        // 不依赖曾经收到过 resumed（观察者注册晚时可能收不到初始 resumed），一律按切后台处理。
        if (!_bgHandled) {
          final wasPlaying = _leaveWasPlaying ||
              (!_controller.paused && _controller.error == null && _controller.hasFeed);
          _leaveWasPlaying = false;
          unawaited(_enterBackground(wasPlaying));
        }
      case AppLifecycleState.inactive:
        // 上滑回桌面/切多任务/下拉通知栏的一瞬间就暂停，不等完全进后台。
        if (_controller.hasFeed && !_controller.paused) {
          _leaveWasPlaying = true;
          _controller.player.log('lifecycle inactive -> pause now');
          unawaited(_controller.pauseBySystem());
        }
      case AppLifecycleState.detached:
        break;
    }
  }

  /// 退到后台：先立刻暂停应用内播放；若开启了「后台悬浮小窗」且有悬浮窗权限，
  /// 则用系统悬浮小窗接着播（独立播放器），否则保持暂停。
  Future<void> _enterBackground(bool wasPlaying) async {
    if (_bgHandled) return;
    _bgHandled = true;
    final log = _controller.player.log;
    log('bg enter wasPlaying=$wasPlaying miniEnabled=${_controller.settings.miniPlayerEnabled}');
    _controller.pauseBySystem();
    final s = _controller.settings;
    if (!s.miniPlayerEnabled || !_controller.hasFeed) {
      log('bg mini skipped enabled=${s.miniPlayerEnabled} hasFeed=${_controller.hasFeed}');
      return;
    }
    final p = NativeVideoPlayer.instance;
    // 原生 onPause 已按缓存的播放源瞬间弹出小窗时，Dart 这边不再重复创建。
    if (await p.isMiniPlayerShown()) {
      log('bg mini already shown by native');
      _miniActive = true;
      _miniBaseIndex = _controller.index;
      return;
    }
    final permitted = await p.hasOverlayPermission();
    log('bg overlay permission=$permitted');
    if (!permitted) return;
    // 小窗播放列表：从当前视频开始最多 8 条；loop 设置决定播完是循环当前还是自动下一条。
    final items = <Map<String, String>>[];
    for (var i = _controller.index;
        i < _controller.items.length && items.length < 8;
        i++) {
      final it = _controller.items[i];
      final url = _controller.videoUrlFor(it);
      if (url.isEmpty) continue;
      items.add(<String, String>{'url': url, 'title': it.author});
    }
    if (items.isEmpty) {
      log('bg mini items empty');
      return;
    }
    log('bg mini items=${items.length} pos=${_controller.position.inMilliseconds}');
    final shown = await p.showMiniPlayer(
      items: items,
      startIndex: 0,
      positionMs: _controller.position.inMilliseconds,
      autoPlay: wasPlaying,
      loop: _controller.looping,
      aspect: _controller.aspectFor(_controller.index),
    );
    log('bg mini shown=$shown');
    if (shown) {
      _miniActive = true;
      _miniBaseIndex = _controller.index;
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return Scaffold(
      backgroundColor: Colors.black,
      // 键盘弹出时不让视频/页面跟着缩放，避免评论区输入时视频再上移一次。
      resizeToAvoidBottomInset: false,
      body: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          if (controller.feedLoading) {
            return const _FeedLoadingView();
          }
          if (!controller.hasFeed) {
            return _FeedErrorView(controller: controller);
          }
          // 列表被裁剪（清理旧缓存）/历史重播/播完自动切下一条：按请求跳页或动画切页。
          if (controller.jumpToken != _lastJumpToken) {
            _lastJumpToken = controller.jumpToken;
            final target = controller.pendingJumpPage ?? controller.index;
            final animate = controller.pendingJumpAnimate;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted || !_pageController.hasClients) return;
              controller.consumePendingJump();
              if (animate) {
                _pageController.animateToPage(
                  target,
                  duration: Duration(
                      milliseconds: controller.settings.pageSwitchMs),
                  curve: Curves.easeOutCubic,
                );
              } else if (_pageController.page?.round() != target) {
                _pageController.jumpToPage(target);
              }
            });
          }
          // 双指缩放锁住翻页时，如果页面被带到了半页位置，立刻吸回当前页。
          if (controller.zoomLocked && _pageController.hasClients) {
            final page = _pageController.page;
            if (page != null && (page - controller.index).abs() > 0.002) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && _pageController.hasClients) {
                  _pageController.jumpToPage(controller.index);
                }
              });
            }
          }
          return Stack(
            fit: StackFit.expand,
            children: [
              // 底部「加载中」条放在 PageView 后面：平时被视频完全盖住，上拉露出缝隙时才看得到。
              if (_waitingNext)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: controller.commentInset,
                  child: const IgnorePointer(child: _BottomLoadIndicator()),
                ),
              Padding(
                padding: EdgeInsets.only(bottom: controller.commentInset),
                child: NotificationListener<ScrollNotification>(
                  onNotification: (n) {
                    final m = n.metrics;
                    if (m.pixels > m.maxScrollExtent + 6) {
                      _onPullUpForMore();
                    } else if (n is OverscrollNotification && n.overscroll > 0) {
                      _onPullUpForMore();
                    }
                    return false;
                  },
                  child: PageView.builder(
                    controller: _pageController,
                    scrollDirection: Axis.vertical,
                    allowImplicitScrolling: true,
                    // 关掉内置 PageScrollPhysics 的弹簧吸附，改用自定义的定时吸附（ms 可调）。
                    pageSnapping: false,
                    physics: controller.zoomLocked
                        ? const NeverScrollableScrollPhysics()
                        : _SwitchSpeedPhysics(
                            durationMs: controller.settings.pageSwitchMs,
                          ),
                    onPageChanged: _handlePageChanged,
                    itemCount: controller.items.length,
                    itemBuilder: (context, index) {
                      final item = controller.items[index];
                      final showHud =
                          index == controller.index && controller.showControls;
                      return _FeedPageLayer(
                        controller: controller,
                        item: item,
                        index: index,
                        showHud: showHud,
                        onOpenProfile: () => _openProfile(item),
                        onOpenComments: () => _openComments(item),
                        onOpenSettings: _openSettings,
                        onOpenSearch: _openSearch,
                      );
                    },
                  ),
                ),
              ),
              if (controller.buffering &&
                  !controller.paused &&
                  controller.error == null)
                const IgnorePointer(
                  child: Center(
                    child: SizedBox(
                      width: 36,
                      height: 36,
                      child: CircularProgressIndicator(
                        strokeWidth: 3,
                        color: Colors.white70,
                      ),
                    ),
                  ),
                ),
              if (controller.error != null)
                _PlaybackErrorCard(controller: controller),
            ],
          );
        },
      ),
    );
  }

  Future<void> _openProfile(FeedItem item) {
    return Navigator.of(context).push(
      MaterialPageRoute<void>(
          builder: (_) => UserProfilePage(item: item, controller: _controller)),
    );
  }

  Future<void> _openSearch() async {
    final index = await Navigator.of(context).push<int>(
      MaterialPageRoute<int>(builder: (_) => SearchPage(items: _controller.items)),
    );
    if (!mounted || index == null) return;
    _pageController.jumpToPage(index);
  }

  /// 横屏：面板从右侧滑出，宽约屏幕 1/3，视频不缩放。
  Future<void> _showSidePanel(Widget Function(BuildContext) builder) {
    final width = MediaQuery.sizeOf(context).width;
    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '关闭面板',
      barrierColor: Colors.black12,
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (ctx, _, _) {
        return Align(
          alignment: Alignment.centerRight,
          child: Material(
            color: Colors.transparent,
            child: SizedBox(
              width: width / 3,
              height: double.infinity,
              child: builder(ctx),
            ),
          ),
        );
      },
      transitionBuilder: (ctx, anim, _, child) {
        return SlideTransition(
          position: Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero)
              .animate(CurvedAnimation(parent: anim, curve: Curves.easeOutCubic)),
          child: child,
        );
      },
    );
  }

  Future<void> _openSettings() async {
    _panelOpen = true;
    try {
      if (MediaQuery.orientationOf(context) == Orientation.landscape) {
        await _showSidePanel(
          (_) => _SettingsSheet(controller: _controller, sidePanel: true),
        );
        return;
      }
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        elevation: 0,
        barrierColor: Colors.transparent,
        showDragHandle: false,
        barrierLabel: '关闭设置',
        builder: (context) =>
            _SettingsSheet(controller: _controller, sidePanel: false),
      );
    } finally {
      _panelOpen = false;
    }
  }

  Future<void> _openComments(FeedItem item) async {
    _panelOpen = true;
    _controller.setCommentsOpen(true);
    try {
      final landscape =
          MediaQuery.orientationOf(context) == Orientation.landscape;
      if (landscape) {
        await _showSidePanel(
          (_) => _CommentsSheet(
            item: item,
            controller: _controller,
            sidePanel: true,
          ),
        );
        return;
      }
      final settings = _controller.settings;
      final screenH = MediaQuery.sizeOf(context).height;
      final pushUp = settings.commentPushVideoUp;
      void onHeightChanged(double fraction) {
        if (!pushUp) return;
        _controller.setCommentInset(screenH * fraction);
      }

      // 视频上移量由评论区弹窗的进场动画驱动（评论区里 _pushInset 按动画进度回调），
      // 这里不再预先塞满高度，避免一打开就“闪现”上跳。
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        elevation: 0,
        barrierColor: Colors.transparent,
        showDragHandle: false,
        enableDrag: false,
        builder: (context) => _CommentsSheet(
          item: item,
          controller: _controller,
          onHeightChanged: pushUp ? onHeightChanged : null,
        ),
      );
      _controller.setCommentInset(0);
    } finally {
      _panelOpen = false;
      _controller.setCommentsOpen(false);
    }
  }

  /// 切视频时（自动切下一条/历史重播等）自动关掉当前打开的评论或设置窗口。
  void _handlePageChanged(int index) {
    if (_panelOpen && mounted) {
      Navigator.of(context).maybePop();
    }
    if (index >= _controller.items.length) return;
    _controller.onPageChanged(index);
  }
}

/// 半透明磨砂面板：背景直接采样当前视频（放大 + 模糊 + 压暗），再叠一层半透渐变，
/// 能隐约看到背景视频的朦胧氛围，不再是纯黑。
class _FrostedPanel extends StatelessWidget {
  const _FrostedPanel({required this.child, this.borderRadius, this.controller});

  final Widget child;
  final BorderRadius? borderRadius;
  final FeedController? controller;

  @override
  Widget build(BuildContext context) {
    final radius =
        borderRadius ?? const BorderRadius.vertical(top: Radius.circular(18));
    // 不用 StackFit.expand：Stack 尺寸跟着 child（设置面板保持内容高度），
    // 背景/渐变用 Positioned.fill 铺满 child 那么大就行。
    return ClipRRect(
      borderRadius: radius,
      child: Stack(
        children: [
          // 不透明深色底：模糊/视频纹理边缘取样不到时也不会透出后面的视频（两侧不再透明）。
          const Positioned.fill(child: ColoredBox(color: Color(0xFF14161C))),
          Positioned.fill(
            child: controller != null
                ? AmbientBackdrop(
                    controller: controller!,
                    blur: 28,
                    alignment: Alignment.bottomCenter,
                  )
                : const ColoredBox(color: Color(0xFF14161C)),
          ),
          const Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x73141720), Color(0xA010121A)],
                ),
              ),
            ),
          ),
          child,
        ],
      ),
    );
  }
}

/// 底部加载指示条：当前视频下方露出一小条区域显示「加载中…」，加载好后自动切下一条。
class _BottomLoadIndicator extends StatelessWidget {
  const _BottomLoadIndicator();

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 120,
      alignment: Alignment.bottomCenter,
      padding: const EdgeInsets.only(bottom: 26),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: const [
          SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white70),
          ),
          SizedBox(width: 10),
          Text('加载中…', style: TextStyle(color: Colors.white70, fontSize: 13)),
        ],
      ),
    );
  }
}
class _FeedLoadingView extends StatelessWidget {
  const _FeedLoadingView();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 36,
            height: 36,
            child: CircularProgressIndicator(strokeWidth: 3, color: Colors.white70),
          ),
          SizedBox(height: 16),
          Text('正在加载抖音推荐…', style: TextStyle(color: Colors.white54, fontSize: 12)),
        ],
      ),
    );
  }
}

class _FeedErrorView extends StatelessWidget {
  const _FeedErrorView({required this.controller});

  final FeedController controller;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_off_rounded, size: 48, color: Colors.white38),
            const SizedBox(height: 12),
            const Text(
              '抖音推荐流加载失败',
              style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Text(
              controller.feedError ?? '',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white54, fontSize: 12, height: 1.4),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                FilledButton(
                  onPressed: controller.reloadFeed,
                  child: const Text('重试'),
                ),
                OutlinedButton(
                  onPressed: () => _openCredentials(context),
                  child: const Text('填写 Cookie'),
                ),
                TextButton(
                  onPressed: controller.useDemoFeed,
                  child: const Text('先用演示数据'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openCredentials(BuildContext context) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (_) => const CredentialsPage()),
    );
    if (saved == true) {
      await controller.reloadFeed();
    }
  }
}

class _PlaybackErrorCard extends StatelessWidget {
  const _PlaybackErrorCard({required this.controller});

  final FeedController controller;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 32),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: const Color(0xE616171A),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline_rounded, color: Colors.white70, size: 36),
            const SizedBox(height: 12),
            Text(
              controller.error ?? '',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, fontSize: 13),
            ),
            const SizedBox(height: 16),
            FilledButton.tonal(
              onPressed: controller.retry,
              child: const Text('重试'),
            ),
          ],
        ),
      ),
    );
  }
}

/// 视频画面：Flutter 外部纹理 + 按全局画面模式（crop/fit/fill）缩放。
class _VideoSurface extends StatelessWidget {
  const _VideoSurface({
    required this.controller,
    required this.index,
    this.fitOverride,
  });

  final FeedController controller;
  final int index;
  final BoxFit? fitOverride;

  @override
  Widget build(BuildContext context) {
    final textureId = controller.textureIdFor(index);
    if (textureId == null) {
      return const ColoredBox(color: Colors.black);
    }
    final aspect = controller.aspectFor(index);
    final mode = controller.scaleMode;
    // 补全适应：完整显示 + 上下用同一路画面模糊铺底；
    // 适应屏幕：完整显示 + 黑边；拉伸铺满：BoxFit.fill。
    // 评论上推（fitOverride=contain）时也要保留补全适应的模糊采样背景。
    final ambient = mode == VideoScaleMode.ambient;
    final fit = fitOverride ??
        (mode == VideoScaleMode.fill ? BoxFit.fill : BoxFit.contain);
    final foreground = FittedBox(
      fit: fit,
      child: SizedBox(
        width: aspect,
        height: 1,
        child: Texture(textureId: textureId),
      ),
    );
    if (!ambient) {
      return ClipRect(child: SizedBox.expand(child: foreground));
    }
    // 竖屏刷到横屏视频时，用同一路画面放大模糊铺底，不再是纯黑。
    return ClipRect(
      child: SizedBox.expand(
        child: Stack(
          fit: StackFit.expand,
          children: [
            ImageFiltered(
              imageFilter: ui.ImageFilter.blur(sigmaX: 28, sigmaY: 28),
              child: FittedBox(
                fit: BoxFit.cover,
                child: SizedBox(
                  width: aspect,
                  height: 1,
                  child: Texture(textureId: textureId),
                ),
              ),
            ),
            const ColoredBox(color: Color(0x33000000)),
            foreground,
          ],
        ),
      ),
    );
  }
}

/// 一条正在屏幕上飘的弹幕。
class _LiveDanmaku {
  _LiveDanmaku({
    required this.row,
    required this.x,
    required this.width,
    required this.speed,
    required this.painter,
  });

  final int row;
  double x;
  final double width;
  final double speed;
  final TextPainter painter;
}

class _DanmakuPainter extends CustomPainter {
  _DanmakuPainter({required this.live, required this.top, required this.rowHeight});

  final List<_LiveDanmaku> live;
  final double top;
  final double rowHeight;

  @override
  void paint(Canvas canvas, Size size) {
    for (final l in live) {
      l.painter.paint(canvas, Offset(l.x, top + l.row * rowHeight));
    }
  }

  @override
  bool shouldRepaint(covariant _DanmakuPainter oldDelegate) => true;
}

/// 弹幕层：按视频播放时间轴把弹幕从右往左飘，支持行数/大小/透明度设置。
class _DanmakuOverlay extends StatefulWidget {
  const _DanmakuOverlay({required this.controller, required this.item});

  final FeedController controller;
  final FeedItem item;

  @override
  State<_DanmakuOverlay> createState() => _DanmakuOverlayState();
}

class _DanmakuOverlayState extends State<_DanmakuOverlay>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  Duration _last = Duration.zero;
  double _clockMs = 0;
  int _nextIndex = 0;
  String _itemId = '';
  double _lastOpacity = 0.8;
  int _lastSize = 1;
  final List<_LiveDanmaku> _live = <_LiveDanmaku>[];
  Size _size = Size.zero;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick)..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  int _indexForTime(List<DanmakuItem> items, double ms) {
    var i = 0;
    while (i < items.length && items[i].timeMs <= ms) {
      i++;
    }
    return i;
  }

  void _onTick(Duration elapsed) {
    final dt = (elapsed - _last).inMicroseconds / 1e6;
    _last = elapsed;
    final controller = widget.controller;
    if (!controller.hasFeed || controller.items.isEmpty) return;
    final settings = controller.settings;
    if (!settings.danmakuEnabled || controller.items[controller.index].id != widget.item.id) {
      if (_live.isNotEmpty) {
        setState(() => _live.clear());
      }
      return;
    }
    final item = widget.item;
    final items = controller.currentDanmaku;
    if (item.id != _itemId) {
      _itemId = item.id;
      _live.clear();
      _clockMs = controller.position.inMilliseconds.toDouble();
      _nextIndex = _indexForTime(items, _clockMs);
    }
    if (settings.danmakuSize != _lastSize || (settings.danmakuOpacity - _lastOpacity).abs() > 0.01) {
      _lastSize = settings.danmakuSize;
      _lastOpacity = settings.danmakuOpacity;
      _live.clear();
    }
    if (controller.paused) {
      // 暂停时只跟随进度（seek 后重新对齐），不重置 _nextIndex，避免恢复时同一批弹幕集中重发。
      final p = controller.position.inMilliseconds.toDouble();
      if ((p - _clockMs).abs() > 500) {
        _clockMs = p;
        _nextIndex = _indexForTime(items, p);
      }
      return;
    }
    if (controller.buffering) return;
    final posMs = controller.position.inMilliseconds.toDouble();
    if ((posMs - _clockMs).abs() > 400) {
      _clockMs = posMs;
      _nextIndex = _indexForTime(items, _clockMs);
    }
    _clockMs += dt * 1000;
    final width = _size.width;
    if (width <= 0) return;
    final fontSize = settings.danmakuFontSize;
    final rows = settings.danmakuRows;
    final opacity = settings.danmakuOpacity;
    final style = TextStyle(
      fontSize: fontSize,
      fontWeight: FontWeight.w600,
      color: Colors.white.withValues(alpha: opacity),
      shadows: const [Shadow(color: Colors.black87, blurRadius: 4)],
    );
    while (_nextIndex < items.length && items[_nextIndex].timeMs <= _clockMs) {
      final d = items[_nextIndex];
      final tp = TextPainter(
        text: TextSpan(text: d.text, style: style),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      // 同行两条弹幕尾部至少留 3 个字宽的间距，避免挤在一起。
      final row = _pickRow(rows, width, fontSize * 3);
      // 没有完全空出来的行就先不发，等下一帧，避免弹幕重叠。
      if (row < 0) break;
      _nextIndex++;
      final speed = width / 7.5 + fontSize * 2;
      // 同一时刻多条弹幕横向错开进屏，不会排成一列。
      final jitter = ((_nextIndex * 37) % 90).toDouble();
      _live.add(_LiveDanmaku(
        row: row,
        x: width + jitter,
        width: tp.width,
        speed: speed,
        painter: tp,
      ));
    }
    if (_live.isEmpty && _nextIndex >= items.length) return;
    for (final l in _live) {
      l.x -= l.speed * dt;
    }
    _live.removeWhere((l) => l.x + l.width < 0);
    setState(() {});
  }

  /// 返回一条尾部已经离开屏幕右侧足够间距（gap）的行；没有就返回 -1，调用方延后发射。
  int _pickRow(int rows, double width, double gap) {
    for (var r = 0; r < rows; r++) {
      var edge = 0.0;
      for (final l in _live) {
        if (l.row != r) continue;
        final e = l.x + l.width;
        if (e > edge) edge = e;
      }
      if (edge < width - gap) return r;
    }
    return -1;
  }

  @override
  Widget build(BuildContext context) {
    final settings = widget.controller.settings;
    _lastSize = settings.danmakuSize;
    _lastOpacity = settings.danmakuOpacity;
    return LayoutBuilder(
      builder: (context, constraints) {
        _size = constraints.biggest;
        if (!settings.danmakuEnabled) return const SizedBox.expand();
        // 让出状态栏和顶部标签栏（关注/推荐/搜索）的高度，弹幕不盖住它们。
        final top = MediaQuery.paddingOf(context).top + 54.0;
        final rowHeight = settings.danmakuFontSize * 1.95;
        return IgnorePointer(
          child: ClipRect(
            child: CustomPaint(
              painter: _DanmakuPainter(
                live: _live,
                top: top,
                rowHeight: rowHeight,
              ),
              child: const SizedBox.expand(),
            ),
          ),
        );
      },
    );
  }
}

/// 单个 PageView 页：Flutter 纹理画面（双指缩放）+ 弹幕层 + 整屏点击层 + 长按分区 + （暂停时）HUD。
class _FeedPageLayer extends StatefulWidget {
  const _FeedPageLayer({
    required this.controller,
    required this.item,
    required this.index,
    required this.showHud,
    required this.onOpenProfile,
    required this.onOpenComments,
    required this.onOpenSettings,
    required this.onOpenSearch,
  });

  final FeedController controller;
  final FeedItem item;
  final int index;
  final bool showHud;
  final VoidCallback onOpenProfile;
  final VoidCallback onOpenComments;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenSearch;

  @override
  State<_FeedPageLayer> createState() => _FeedPageLayerState();
}

class _FeedPageLayerState extends State<_FeedPageLayer> {
  static const double _maxZoom = 4.0;

  double _scale = 1.0;
  Offset _offset = Offset.zero;
  Size _size = Size.zero;
  final Map<int, Offset> _pointers = <int, Offset>{};
  double _startDistance = 0;
  double _startScale = 1.0;
  Offset _startFocal = Offset.zero;
  Offset _startOffset = Offset.zero;
  bool _boostActive = false;
  double _boostRate = 0;

  bool get _zoomed => _scale > 1.01;
  bool get _isCurrent => widget.index == widget.controller.index;

  @override
  void didUpdateWidget(covariant _FeedPageLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_isCurrent && _zoomed) {
      _scale = 1.0;
      _offset = Offset.zero;
      _pointers.clear();
      _startDistance = 0;
    }
    if (!_isCurrent && _boostActive) {
      _boostActive = false;
      _boostRate = 0;
      widget.controller.clearTempSpeed();
    }
  }

  @override
  void dispose() {
    if (_boostActive) {
      widget.controller.clearTempSpeed();
    }
    super.dispose();
  }

  /// 长按左右边缘临时快进：默认 2.0x，上滑 1.5x，下滑 3.0x（切换倍率有震动反馈）。
  void _startBoost(double rate) {
    final wasActive = _boostActive;
    if (wasActive && (_boostRate - rate).abs() < 0.001) return;
    setState(() {
      _boostActive = true;
      _boostRate = rate;
    });
    if (wasActive) {
      HapticFeedback.lightImpact();
    } else {
      HapticFeedback.mediumImpact();
    }
    widget.controller.setTempSpeed(rate);
  }

  void _stopBoost() {
    if (!_boostActive) return;
    setState(() {
      _boostActive = false;
      _boostRate = 0;
    });
    HapticFeedback.selectionClick();
    widget.controller.clearTempSpeed();
  }

  void _resetZoom() {
    if (!_zoomed) return;
    setState(() {
      _scale = 1.0;
      _offset = Offset.zero;
      _pointers.clear();
      _startDistance = 0;
    });
    widget.controller.setZoomLocked(false);
  }

  Offset _clamp(Offset offset, double scale) {
    final w = _size.width;
    final h = _size.height;
    final minX = w - w * scale;
    final minY = h - h * scale;
    return Offset(
      offset.dx.clamp(minX, 0.0),
      offset.dy.clamp(minY, 0.0),
    );
  }

  void _onPointerDown(PointerDownEvent event) {
    _pointers[event.pointer] = event.localPosition;
    if (_pointers.length == 2) {
      final pts = _pointers.values.toList();
      var dist = (pts[0] - pts[1]).distance;
      if (dist < 1) dist = 1;
      _startDistance = dist;
      _startFocal = (pts[0] + pts[1]) / 2;
      _startScale = _scale;
      _startOffset = _offset;
      if (!widget.controller.zoomLocked) widget.controller.setZoomLocked(true);
    }
  }

  void _onPointerMove(PointerMoveEvent event) {
    final prev = _pointers[event.pointer];
    _pointers[event.pointer] = event.localPosition;
    if (_pointers.length >= 2) {
      final pts = _pointers.values.toList();
      final dist = (pts[0] - pts[1]).distance;
      if (_startDistance <= 0) return;
      final focal = (pts[0] + pts[1]) / 2;
      final newScale =
          (_startScale * dist / _startDistance).clamp(1.0, _maxZoom);
      final content = (_startFocal - _startOffset) / _startScale;
      final offset = newScale <= 1.0001
          ? Offset.zero
          : _clamp(focal - content * newScale, newScale);
      setState(() {
        _scale = newScale;
        _offset = offset;
      });
    } else if (_pointers.length == 1 && _zoomed && prev != null) {
      final delta = event.localPosition - prev;
      setState(() => _offset = _clamp(_offset + delta, _scale));
    }
  }

  void _onPointerUp(PointerEvent event) {
    _pointers.remove(event.pointer);
    if (_pointers.length < 2) _startDistance = 0;
    if (_pointers.isEmpty && !_zoomed) {
      if (_offset != Offset.zero) setState(() => _offset = Offset.zero);
      if (widget.controller.zoomLocked) widget.controller.setZoomLocked(false);
    }
  }

  void _handleZoneLongPress(Offset local, Size size) {
    if (widget.controller.zoomLocked) return; // 双指缩放中不触发长按分区
    if (size.width <= 0 || size.height <= 0) return;
    final col = (local.dx / size.width * 3).floor().clamp(0, 2);
    final row = (local.dy / size.height * 3).floor().clamp(0, 2);
    final zone = row * 3 + col;
    final action = widget.controller.settings.longPressZones[zone];
    if (action == kZoneActionSettings) {
      widget.onOpenSettings();
    } else if (action == kZoneActionComments) {
      widget.onOpenComments();
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _onPointerDown,
      onPointerMove: _onPointerMove,
      onPointerUp: _onPointerUp,
      onPointerCancel: _onPointerUp,
      child: LayoutBuilder(
        builder: (context, constraints) {
          _size = constraints.biggest;
          final matrix = Matrix4.identity();
          matrix.translateByDouble(_offset.dx, _offset.dy, 0.0, 1.0);
          matrix.scaleByDouble(_scale, _scale, 1.0, 1.0);
          final pushUp = controller.commentInset > 0;
          return Stack(
            fit: StackFit.expand,
            children: [
              if (widget.item.isGallery)
                ClipRect(
                  child: _GalleryView(
                    controller: controller,
                    item: widget.item,
                    isCurrent: _isCurrent,
                  ),
                )
              else
                ClipRect(
                  child: Transform(
                    transform: matrix,
                    alignment: Alignment.topLeft,
                    child: _VideoSurface(
                      controller: controller,
                      index: widget.index,
                      fitOverride: pushUp ? BoxFit.contain : null,
                    ),
                  ),
                ),
              if (_isCurrent && !widget.item.isGallery)
                Positioned.fill(
                  child: _DanmakuOverlay(
                    controller: controller,
                    item: widget.item,
                  ),
                ),
              GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: controller.togglePause,
                onLongPressStart: (d) {
                  final w = constraints.maxWidth;
                  final x = d.localPosition.dx;
                  // 左右边缘长按 = 临时快进；中间长按 = 3×3 长按分区。
                  // 两侧快进热区收窄到 12% 边缘。
                  if (x < w * 0.12 || x > w * 0.88) {
                    _startBoost(2.0);
                  } else {
                    // 长按分区：给一个拟物触感震动反馈。
                    HapticFeedback.mediumImpact();
                    _handleZoneLongPress(d.localPosition, constraints.biggest);
                  }
                },
                onLongPressMoveUpdate: (d) {
                  if (!_boostActive) return;
                  final dy = d.offsetFromOrigin.dy;
                  final rate = dy < -30 ? 1.5 : (dy > 30 ? 3.0 : 2.0);
                  if ((rate - _boostRate).abs() > 0.001) _startBoost(rate);
                },
                onLongPressEnd: (_) => _stopBoost(),
                onLongPressCancel: () => _stopBoost(),
                child: const SizedBox.expand(),
              ),
              // 播放中：进度条控件不显示时，仍保留底部一条隐形可拖的进度手势区
              // （位置对齐可见进度条的轨道，避开系统底部手势区）。
              if (!widget.showHud &&
                  controller.settings.styleOfControl('progress').opacity <= 0.001)
                Positioned(
                  left: 8,
                  right: 8,
                  bottom: MediaQuery.orientationOf(context) == Orientation.landscape
                      ? 25
                      : 37,
                  child: _SeekBar(
                    position: controller.position,
                    duration: controller.duration,
                    thumbUrl: controller.currentUrl,
                    onSeek: controller.seekTo,
                    hidden: true,
                    boxHeight: 44,
                  ),
                ),
              if (widget.showHud)
                Positioned.fill(
                  child: _FeedHud(
                    controller: controller,
                    item: widget.item,
                    onZoneLongPress: _handleZoneLongPress,
                    onOpenProfile: widget.onOpenProfile,
                    onOpenComments: widget.onOpenComments,
                    onOpenSettings: widget.onOpenSettings,
                    onOpenSearch: widget.onOpenSearch,
                  ),
                )
              // 播放中：透明度 > 0 的控件常驻显示（不可点，放行下面的手势层）；
              // 透明度 0 的控件不构建，其它控件自动补位。
              else if (_isCurrent && !controller.commentsOpen)
                Positioned.fill(
                  child: _HudLayout(
                    controller: controller,
                    item: widget.item,
                    paused: false,
                    onOpenProfile: () {},
                    onOpenComments: () {},
                    // 播放中进度条是显示的（透明度 > 0）时，右侧设置按钮也能点。
                    onOpenSettings: widget.onOpenSettings,
                    onOpenSearch: () {},
                  ),
                ),
              if (_boostActive)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 148,
                  child: IgnorePointer(
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 20, vertical: 10),
                        decoration: BoxDecoration(
                          color: const Color(0xCC000000),
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(color: Colors.white24),
                        ),
                        child: Text(
                          '▶▶ ${_boostRate.toStringAsFixed(1)}x 快进中',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              if (_zoomed)
                Positioned(
                  left: 14,
                  bottom: 118,
                  child: Material(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(20),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(20),
                      onTap: _resetZoom,
                      child: const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.zoom_out_map_rounded,
                                color: Colors.white, size: 16),
                            SizedBox(width: 6),
                            Text('还原',
                                style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// 图集（图文）视图：全屏图片 + 左右滑动切换 + 每 4 秒自动下一张（与进度条 4s/张 映射一致）。
class _GalleryView extends StatefulWidget {
  const _GalleryView({
    required this.controller,
    required this.item,
    required this.isCurrent,
  });

  final FeedController controller;
  final FeedItem item;
  final bool isCurrent;

  @override
  State<_GalleryView> createState() => _GalleryViewState();
}

class _GalleryViewState extends State<_GalleryView> {
  late final PageController _pageController;
  late int _page;
  Timer? _timer;
  int _accumMs = 0;

  List<FeedImage> get _gallery => widget.item.galleryImages;

  int get _count => _gallery.length;

  static const Map<String, String> _imgHeaders = {
    'Referer': 'https://www.douyin.com/',
    'User-Agent':
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/155.0.0.0 Safari/537.36',
  };

  ImageProvider _provider(String url) =>
      NetworkImage(url, headers: _imgHeaders);

  /// 提前把当前页前后几张图下载并解成纹理，切图/滑动时直接出图不黑屏。
  void _precacheAround(int page) {
    if (!mounted) return;
    for (final i in [page, page + 1, page - 1, page + 2, page - 2]) {
      if (i < 0 || i >= _count) continue;
      precacheImage(_provider(_gallery[i].url), context,
          onError: (_, __) {});
    }
  }

  @override
  void initState() {
    super.initState();
    _page = widget.controller.galleryIndex.clamp(0, _count - 1).toInt();
    _pageController = PageController(initialPage: _page);
    widget.controller.addListener(_onController);
    _timer = Timer.periodic(const Duration(milliseconds: 200), _tick);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (widget.isCurrent) _precacheAround(_page);
    });
  }

  @override
  void didUpdateWidget(covariant _GalleryView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isCurrent != widget.isCurrent) {
      _accumMs = 0;
      if (widget.isCurrent) {
        _syncFromController();
        WidgetsBinding.instance.addPostFrameCallback((_) => _precacheAround(_page));
      }
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    widget.controller.removeListener(_onController);
    _pageController.dispose();
    super.dispose();
  }

  void _syncFromController() {
    final idx = widget.controller.galleryIndex.clamp(0, _count - 1).toInt();
    if (idx != _page) {
      _page = idx;
      _accumMs = 0;
      if (_pageController.hasClients) _pageController.jumpToPage(idx);
    }
  }

  void _onController() {
    if (!mounted) return;
    if (!widget.isCurrent) return;
    // 进度条拖动/跳转：controller.galleryIndex 变化时把页面同步过去。
    _syncFromController();
  }

  void _onPageChanged(int i) {
    _page = i;
    _accumMs = 0;
    widget.controller.setGalleryIndex(i);
    _precacheAround(i);
    if (mounted) setState(() {});
  }

  void _tick(Timer _) {
    if (!mounted) return;
    final c = widget.controller;
    if (!widget.isCurrent || c.paused || c.commentsOpen || _count <= 1) return;
    _accumMs += 200;
    if (_accumMs < 4000) return;
    _accumMs = 0;
    var next = _page + 1;
    if (next >= _count) {
      if (!c.looping) return;
      next = 0;
    }
    if (_pageController.hasClients) {
      _pageController.animateToPage(
        next,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final images = _gallery;
    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          PageView.builder(
            controller: _pageController,
            itemCount: images.length,
            allowImplicitScrolling: true,
            onPageChanged: _onPageChanged,
            itemBuilder: (context, i) => _GalleryImage(
              key: ValueKey('${widget.item.id}-$i'),
              image: images[i],
              provider: _provider(images[i].url),
              active: widget.isCurrent && i == _page,
            ),
          ),
          if (images.length > 1)
            Positioned(
              top: MediaQuery.paddingOf(context).top + 54,
              right: 12,
              child: IgnorePointer(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(
                    '${_page + 1}/${images.length}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 图集里的单张图片：完整显示（contain，不裁切放大）；实况图在当前页时循环播放视频。
class _GalleryImage extends StatefulWidget {
  const _GalleryImage({
    super.key,
    required this.image,
    required this.provider,
    required this.active,
  });

  final FeedImage image;
  final ImageProvider provider;
  final bool active;

  @override
  State<_GalleryImage> createState() => _GalleryImageState();
}

class _GalleryImageState extends State<_GalleryImage> {
  int? _playerId;
  int? _textureId;
  bool _liveFailed = false;

  bool get _isLive => widget.image.isLive && widget.image.videoUrl.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _syncLive();
  }

  @override
  void didUpdateWidget(covariant _GalleryImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active ||
        oldWidget.image.videoUrl != widget.image.videoUrl) {
      _syncLive();
    }
  }

  void _syncLive() {
    if (_isLive && widget.active) {
      _startLive();
    } else {
      _stopLive();
    }
  }

  Future<void> _startLive() async {
    if (_playerId != null || _liveFailed) return;
    final res = await NativeVideoPlayer.instance.create();
    if (!mounted || !_isLive || !widget.active) {
      final pid0 = (res?['playerId'] as num?)?.toInt();
      if (pid0 != null) await NativeVideoPlayer.instance.dispose(pid0);
      return;
    }
    if (res == null) {
      setState(() => _liveFailed = true);
      return;
    }
    final pid = (res['playerId'] as num).toInt();
    final tid = (res['textureId'] as num).toInt();
    setState(() {
      _playerId = pid;
      _textureId = tid;
    });
    try {
      await NativeVideoPlayer.instance.setLoop(pid, true);
      await NativeVideoPlayer.instance.prepare(pid, widget.image.videoUrl, autoPlay: true);
    } catch (_) {
      if (mounted) setState(() => _liveFailed = true);
    }
  }

  void _stopLive() {
    final pid = _playerId;
    _playerId = null;
    if (mounted && _textureId != null) {
      setState(() => _textureId = null);
    } else {
      _textureId = null;
    }
    if (pid != null) unawaited(NativeVideoPlayer.instance.dispose(pid));
  }

  @override
  void dispose() {
    final pid = _playerId;
    _playerId = null;
    if (pid != null) unawaited(NativeVideoPlayer.instance.dispose(pid));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final img = widget.image;
    final tid = _textureId;
    final w = img.width > 0 ? img.width : 9;
    final h = img.height > 0 ? img.height : 16;
    return Stack(
      fit: StackFit.expand,
      children: [
        Center(
          child: Image(
            image: widget.provider,
            fit: BoxFit.contain,
            gaplessPlayback: true,
            frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
              if (wasSynchronouslyLoaded || frame != null) return child;
              return Stack(
                fit: StackFit.expand,
                children: [
                  child,
                  const Center(
                    child: SizedBox(
                      width: 28,
                      height: 28,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.4,
                        color: Colors.white70,
                      ),
                    ),
                  ),
                ],
              );
            },
            errorBuilder: (context, error, stack) => const Center(
              child: Icon(Icons.broken_image_outlined,
                  color: Colors.white38, size: 42),
            ),
          ),
        ),
        if (_isLive && tid != null)
          Center(
            child: FittedBox(
              fit: BoxFit.contain,
              child: SizedBox(
                width: w.toDouble(),
                height: h.toDouble(),
                child: Texture(textureId: tid),
              ),
            ),
          ),
        if (_isLive)
          Positioned(
            left: 12,
            top: MediaQuery.paddingOf(context).top + 54,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Text('实况',
                  style: TextStyle(color: Colors.white, fontSize: 11)),
            ),
          ),
      ],
    );
  }
}

/// 暂停时出现的全部控件（带手势壳 + 渐变）。
class _FeedHud extends StatelessWidget {
  const _FeedHud({
    required this.controller,
    required this.item,
    required this.onZoneLongPress,
    required this.onOpenProfile,
    required this.onOpenComments,
    required this.onOpenSettings,
    required this.onOpenSearch,
  });

  final FeedController controller;
  final FeedItem item;
  final void Function(Offset local, Size size) onZoneLongPress;
  final VoidCallback onOpenProfile;
  final VoidCallback onOpenComments;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenSearch;

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: controller.togglePause,
      onLongPressStart: (d) => onZoneLongPress(d.localPosition, screen),
      child: Stack(
        fit: StackFit.expand,
        children: [
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0x77000000),
                  Color(0x00000000),
                  Color(0x00000000),
                  Color(0xAA000000),
                ],
                stops: [0.0, 0.22, 0.62, 1.0],
              ),
            ),
          ),
          Positioned.fill(
            child: _HudLayout(
              controller: controller,
              item: item,
              paused: true,
              onOpenProfile: onOpenProfile,
              onOpenComments: onOpenComments,
              onOpenSettings: onOpenSettings,
              onOpenSearch: onOpenSearch,
            ),
          ),
        ],
      ),
    );
  }
}

/// HUD 控件排版（暂停面板 / 播放中常驻控件 / 编辑器共用）。
///
/// 每个控件的显示规则：
///  - 透明度 = 0：完全隐藏（不占位，其它控件自动补位）；
///  - 透明度 > 0：视频播放中也按该透明度显示，切视频保持；
///  - 暂停时所有控件都显示（透明度 0 的按 100% 显示），除非该控件勾了「暂停时也不显示」。
class _HudLayout extends StatelessWidget {
  const _HudLayout({
    required this.controller,
    required this.item,
    required this.paused,
    required this.onOpenProfile,
    required this.onOpenComments,
    required this.onOpenSettings,
    required this.onOpenSearch,
    this.editorKeys,
    this.onSelect,
  });

  final FeedController controller;
  final FeedItem item;
  final bool paused;
  final VoidCallback onOpenProfile;
  final VoidCallback onOpenComments;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenSearch;

  /// 编辑器模式：全控件可点选（用 key 取控件位置画气泡）。
  final Map<String, GlobalKey>? editorKeys;
  final void Function(String id, GlobalKey key)? onSelect;

  bool get _editor => editorKeys != null;

  /// 返回该控件当前的有效不透明度；<0 表示不构建（完全隐藏 → 自动补位）。
  double _opacityOf(String id) {
    if (_editor) return 1.0;
    final st = controller.settings.styleOfControl(id);
    if (paused) {
      if (st.hideWhenPaused) return -1;
      return st.opacity > 0.001 ? st.opacity : 1.0;
    }
    return st.opacity > 0.001 ? st.opacity : -1;
  }

  Widget _wrap(String id, Widget child) {
    final op = _opacityOf(id);
    if (op < 0) return const SizedBox.shrink();
    if (_editor) {
      final key = editorKeys![id] ?? GlobalKey();
      return KeyedSubtree(
        key: key,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onSelect?.call(id, key),
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              border: Border.all(color: const Color(0x99FF2C55), width: 1),
              borderRadius: BorderRadius.circular(6),
            ),
            child: AbsorbPointer(child: child),
          ),
        ),
      );
    }
    final faded = Opacity(opacity: op.clamp(0.0, 1.0), child: child);
    // 播放中常驻层：只让顶栏（推荐/精选切换）、进度条与右侧按钮栏可点，其它放行给视频层手势。
    if (!paused &&
        !_editor &&
        id != 'progress' &&
        id != 'actionRail' &&
        id != 'topBar') {
      return IgnorePointer(child: faded);
    }
    return faded;
  }

  @override
  Widget build(BuildContext context) {
    final landscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    final showTop = _opacityOf('topBar') >= 0;
    final showRail = _opacityOf('actionRail') >= 0;
    final showCap = _opacityOf('caption') >= 0;
    final showProg = _opacityOf('progress') >= 0;
    final showPlay = _opacityOf('playIcon') >= 0;
    // 横屏固定适配手机圆角（不提供开关）：隐藏顶栏、右栏缩小、两侧留边。
    final roundCorners = landscape;

    // 文案/按钮栏的底边：进度条在就给它让位；进度条隐藏时自动下沉补位，
    // 但播放中常驻层要给底部那条“隐形进度条手势区”留出位置（不低于 44）。
    // 文案位置固定：进度条隐藏时也在原位隐藏，不再让文案下移补位。
    final double rowBottom = landscape ? 82.0 : 92.0;

    final stack = Stack(
      fit: StackFit.expand,
      children: [
        // 横屏适配圆角时顶栏不显示（状态栏已沉浸，避免顶到圆角）。
        if (showTop && !roundCorners)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: _wrap(
              'topBar',
              SafeArea(
                bottom: false,
                child: _TopBar(controller: controller),
              ),
            ),
          ),
        if (showPlay)
          Center(
            child: _wrap(
              'playIcon',
              IgnorePointer(
                child: Icon(
                  Icons.play_arrow_rounded,
                  size: 96,
                  color: Colors.white.withValues(alpha: 0.86),
                  shadows: const [Shadow(color: Colors.black45, blurRadius: 16)],
                ),
              ),
            ),
          ),
        Positioned(
          left: 14,
          right: 8,
          bottom: rowBottom,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: showCap
                    ? _wrap('caption', _CaptionBlock(item: item))
                    : const SizedBox.shrink(),
              ),
              if (showRail) ...[
                const SizedBox(width: 8),
                _wrap(
                  'actionRail',
                  // 横屏右栏缩小一点，避免头像贴在圆角/挖孔区域。
                  Transform.scale(
                    scale: roundCorners ? 0.82 : 1.0,
                    alignment: Alignment.bottomRight,
                    child: _ActionRail(
                      controller: controller,
                      item: item,
                      onOpenProfile: onOpenProfile,
                      onOpenComments: onOpenComments,
                      onOpenSettings: onOpenSettings,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        if (showProg)
          Positioned(
            left: 8,
            right: 8,
            bottom: landscape ? 10 : 22,
            child: _wrap(
              'progress',
              _BottomControls(
                controller: controller,
                paused: paused,
              ),
            ),
          ),
      ],
    );
    if (!roundCorners) return stack;
    // 横屏圆角适配：左右各留 26px、上下留边，头像/按钮不会落进手机圆角里。
    return Padding(
      padding: const EdgeInsets.fromLTRB(26, 10, 26, 12),
      child: stack,
    );
  }
}

/// 顶栏分区切换：推荐（竖屏为主）/ 精选（原混合列表）。Flutter 风格动画：文字颜色/粗细过渡 + 指示条动画缩放。
class _TopBar extends StatelessWidget {
  const _TopBar({required this.controller});

  final FeedController controller;

  @override
  Widget build(BuildContext context) {
    final s = controller.settings;
    final active = controller.activeTab;
    // 标签只显示当前视频列表里实际出现过的分类（以及当前选中的分类），避免出现空分类 tab。
    final present = controller.presentCategories;
    final tabs = <List<String>>[
      const ['recommend', '推荐'],
      if (!s.isFeedTabHidden('featured')) const ['featured', '精选'],
      for (final c in VideoCategories.all)
        if (!s.isFeedTabHidden(c.id) &&
            (present.contains(c.id) || active == c.id))
          [c.id, c.label],
    ];
    return SizedBox(
      height: 46,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        itemCount: tabs.length,
        separatorBuilder: (_, __) => const SizedBox(width: 22),
        itemBuilder: (context, i) {
          final id = tabs[i][0];
          final label = tabs[i][1];
          return _tabButton(label, id == active, () => controller.setFeedTab(id));
        },
      ),
    );
  }

  Widget _tabButton(String label, bool active, VoidCallback onTap) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedDefaultTextStyle(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            style: TextStyle(
              color: active ? Colors.white : Colors.white60,
              fontSize: active ? 17 : 16,
              fontWeight: active ? FontWeight.w700 : FontWeight.w400,
            ),
            child: Text(label),
          ),
          const SizedBox(height: 4),
          AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            width: active ? 22 : 0,
            height: 3,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ],
      ),
    );
  }
}

class _ActionRail extends StatelessWidget {
  const _ActionRail({
    required this.controller,
    required this.item,
    required this.onOpenProfile,
    required this.onOpenComments,
    required this.onOpenSettings,
  });

  final FeedController controller;
  final FeedItem item;
  final VoidCallback onOpenProfile;
  final VoidCallback onOpenComments;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final liked = controller.isLiked(item);
    final followed = controller.isFollowed(item);
    final likeCount = item.likes + (liked ? 1 : 0);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 52,
          height: 60,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              GestureDetector(
                onTap: onOpenProfile,
                child: Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: item.accent,
                    border: Border.all(color: Colors.white, width: 1.5),
                    image: item.avatarUrl.isNotEmpty
                        ? DecorationImage(
                            image: NetworkImage(item.avatarUrl, headers: const {
                              'Referer': 'https://www.douyin.com/',
                              'User-Agent':
                                  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/155.0.0.0 Safari/537.36',
                            }),
                            fit: BoxFit.cover,
                          )
                        : null,
                  ),
                  alignment: Alignment.center,
                  child: item.avatarUrl.isEmpty
                      ? Text(
                          item.author.isEmpty ? '?' : item.author.characters.first,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                          ),
                        )
                      : null,
                ),
              ),
              if (!followed && item.authorId.isNotEmpty)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Center(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () async {
                        final (ok, msg) = await controller.toggleFollow(item);
                        if (context.mounted && msg.isNotEmpty) {
                          showTopToast(context, ok ? msg : msg);
                        }
                      },
                      child: Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          color: const Color(0xFFFF2C55),
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 1.6),
                        ),
                        child: const Icon(Icons.add_rounded,
                            color: Colors.white, size: 15),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _RailButton(
          icon: liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
          color: liked ? const Color(0xFFFF2C55) : Colors.white,
          label: _formatCount(likeCount),
          onTap: () async {
            final (ok, msg) = await controller.toggleLike(item);
            if (!ok && context.mounted && msg.isNotEmpty) {
              showTopToast(context, msg);
            }
          },
        ),
        const SizedBox(height: 14),
        _RailButton(
          icon: Icons.mode_comment_rounded,
          label: _formatCount(item.commentCount),
          onTap: onOpenComments,
        ),
        const SizedBox(height: 14),
        _RailButton(
          icon: Icons.share_rounded,
          label: _formatCount(item.shares),
          onTap: () => _share(context),
        ),
        const SizedBox(height: 14),
        // 设置按钮与评论/分享同一尺寸、同一层级（不再挤在进度条右侧）。
        _RailButton(
          icon: Icons.tune_rounded,
          label: '设置',
          onTap: onOpenSettings,
        ),
      ],
    );
  }

  Future<void> _share(BuildContext context) async {
    final text = '${item.author}：${item.caption}';
    await Clipboard.setData(ClipboardData(text: text));
    if (!context.mounted) return;
    showTopToast(context, '已复制分享文案',
        duration: const Duration(seconds: 1));
  }
}

class _RailButton extends StatelessWidget {
  const _RailButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.color = Colors.white,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              color: color,
              size: 32,
              shadows: const [Shadow(color: Colors.black45, blurRadius: 8)],
            ),
            const SizedBox(height: 4),
            Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                shadows: [Shadow(color: Colors.black54, blurRadius: 4)],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 作者、文案、音乐。长按文案复制。
class _CaptionBlock extends StatelessWidget {
  const _CaptionBlock({required this.item});

  final FeedItem item;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onLongPress: () async {
        await Clipboard.setData(ClipboardData(text: item.caption));
        if (!context.mounted) return;
        showTopToast(context, '文案已复制',
            duration: const Duration(seconds: 1));
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            item.author,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 17,
              fontWeight: FontWeight.w700,
              shadows: [Shadow(color: Colors.black54, blurRadius: 6)],
            ),
          ),
          const SizedBox(height: 8),
          EmojiText(
            item.caption,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 14,
              height: 1.35,
              shadows: [Shadow(color: Colors.black54, blurRadius: 6)],
            ),
          ),
          if (item.location.isNotEmpty || item.createTime > 0) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 10,
              runSpacing: 2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (item.location.isNotEmpty)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.location_on_outlined,
                          color: Colors.white60, size: 13),
                      const SizedBox(width: 2),
                      Text(
                        item.location,
                        style: const TextStyle(
                          color: Colors.white60,
                          fontSize: 12,
                          shadows: [Shadow(color: Colors.black54, blurRadius: 6)],
                        ),
                      ),
                    ],
                  ),
                if (item.createTime > 0)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.schedule_rounded,
                          color: Colors.white60, size: 13),
                      const SizedBox(width: 2),
                      Text(
                        _formatFullTime(item.createTime),
                        style: const TextStyle(
                          color: Colors.white60,
                          fontSize: 12,
                          shadows: [Shadow(color: Colors.black54, blurRadius: 6)],
                        ),
                      ),
                    ],
                  ),
              ],
            ),
            const SizedBox(height: 8),
          ] else
            const SizedBox(height: 8),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.music_note_rounded, color: Colors.white, size: 16),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  item.music,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 12,
                    shadows: [Shadow(color: Colors.black54, blurRadius: 6)],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BottomControls extends StatelessWidget {
  const _BottomControls({
    required this.controller,
    this.paused = true,
  });

  final FeedController controller;
  final bool paused;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: _SeekBar(
                position: controller.position,
                duration: controller.duration,
                thumbUrl: controller.currentUrl,
                onSeek: controller.seekTo,
              ),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(left: 10, right: 12, bottom: 2),
          child: Row(
            children: [
              if (paused)
                const Text('已暂停',
                    style: TextStyle(color: Colors.white70, fontSize: 11)),
              const Spacer(),
              Text(
                '${_formatDuration(controller.position)} / ${_formatDuration(controller.duration)}',
                style: const TextStyle(color: Colors.white60, fontSize: 11),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SeekBar extends StatefulWidget {
  const _SeekBar({
    required this.position,
    required this.duration,
    required this.thumbUrl,
    required this.onSeek,
    this.hidden = false,
    this.boxHeight = 28,
  });

  final Duration position;
  final Duration duration;

  /// 当前视频地址（抽帧预览用）。
  final String thumbUrl;
  final ValueChanged<Duration> onSeek;

  /// 播放中：进度条不显示，但仍可触摸拖动（拖动时临时显示）。
  final bool hidden;

  /// 控件盒高（轨道贴底 4px）。隐形手势区给大一点（44）更好按住。
  final double boxHeight;

  @override
  State<_SeekBar> createState() => _SeekBarState();
}

/// 进度条手势（自己管指针，配合 EagerGestureRecognizer 抢下手势竞技场，
/// 防止拖动进度条时把 PageView 带着上下翻页）：
/// - 轻点：跳到点击位置；
/// - 横向滑动：从当前进度开始相对调整，松手才 seek；
/// - 长按（450ms）后滑动：精细调整（灵敏度 0.2 倍，横向 + 上滑都前进）。
class _SeekBarState extends State<_SeekBar> {
  double _width = 0;
  int? _pointer;
  Offset _downPos = Offset.zero;
  double _downFraction = 0;
  double _startFraction = 0;
  bool _dragging = false;
  bool _fine = false;
  Timer? _longPressTimer;
  double? _dragFraction;
  Uint8List? _previewBytes;
  bool _previewLoading = false;
  bool _previewFailed = false;
  int _previewSeq = 0;
  int _lastPreviewMs = 0;
  int _lastScrubMs = 0;

  @override
  void dispose() {
    _longPressTimer?.cancel();
    super.dispose();
  }

  double _fractionOf(Duration value, Duration total) {
    if (total <= Duration.zero) return 0;
    return (value.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0);
  }

  Duration _durationAt(double fraction) => Duration(
        milliseconds: (widget.duration.inMilliseconds * fraction).round(),
      );

  /// 拖动进度条时同步让播放器实时 seek 到目标位置（像 PC 那样实时看到目标画面）。
  void _scrubTo(double fraction) {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastScrubMs < 110) return;
    _lastScrubMs = now;
    widget.onSeek(_durationAt(fraction));
  }

  double _clamp01(double v) => v.clamp(0.0, 1.0);

  Future<void> _requestPreview(double fraction, {bool force = false}) async {
    final url = widget.thumbUrl;
    if (url.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!force && now - _lastPreviewMs < 160) return;
    _lastPreviewMs = now;
    final seq = ++_previewSeq;
    if (!_previewLoading) {
      setState(() => _previewLoading = true);
    }
    final bytes = await NativeVideoPlayer.instance
        .fetchThumbnail(url, _durationAt(fraction), maxWidth: 320);
    if (!mounted || seq != _previewSeq) return;
    setState(() {
      _previewLoading = false;
      if (bytes != null) {
        _previewBytes = bytes;
        _previewFailed = false;
      } else if (_previewBytes == null) {
        _previewFailed = true;
      }
    });
  }

  void _clearVisual() {
    if (!mounted) return;
    setState(() {
      _dragFraction = null;
      _dragging = false;
      _fine = false;
      _previewBytes = null;
      _previewLoading = false;
      _previewFailed = false;
    });
  }

  void _onDown(PointerDownEvent e) {
    if (_pointer != null || _width <= 0) return;
    _pointer = e.pointer;
    _downPos = e.localPosition;
    _downFraction = _clamp01(e.localPosition.dx / _width);
    _startFraction = _fractionOf(widget.position, widget.duration);
    _dragging = false;
    _fine = false;
    _longPressTimer?.cancel();
    _longPressTimer = Timer(const Duration(milliseconds: 450), () {
      if (!mounted || _pointer == null || _dragging || _fine) return;
      setState(() {
        _fine = true;
        _dragFraction = _startFraction;
        _previewBytes = null;
        _previewFailed = false;
      });
      _requestPreview(_startFraction, force: true);
    });
  }

  void _onMove(PointerMoveEvent e) {
    if (e.pointer != _pointer || _width <= 0) return;
    final dx = e.localPosition.dx - _downPos.dx;
    final dy = e.localPosition.dy - _downPos.dy;
    if (_fine) {
      final delta = (dx - dy) / _width * 0.2;
      final f = _clamp01(_startFraction + delta);
      setState(() => _dragFraction = f);
      _requestPreview(f);
      _scrubTo(f);
      return;
    }
    if (!_dragging) {
      if (dx.abs() < 8 && dy.abs() < 8) return;
      _longPressTimer?.cancel();
      _dragging = true;
      setState(() {
        _dragFraction = _startFraction;
        _previewBytes = null;
        _previewFailed = false;
      });
      _requestPreview(_startFraction, force: true);
    }
    final f = _clamp01(_startFraction + dx / _width);
    setState(() => _dragFraction = f);
    _requestPreview(f);
    _scrubTo(f);
  }

  void _onUp(PointerEvent e) {
    if (e.pointer != _pointer) return;
    _longPressTimer?.cancel();
    final dragging = _dragging || _fine;
    final f = _dragFraction;
    _pointer = null;
    if (!dragging) {
      final target = _downFraction;
      _clearVisual();
      widget.onSeek(_durationAt(target));
      return;
    }
    _clearVisual();
    if (f != null) widget.onSeek(_durationAt(f));
  }

  void _onCancel(PointerEvent e) {
    if (e.pointer != _pointer) return;
    _longPressTimer?.cancel();
    _pointer = null;
    _clearVisual();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        _width = constraints.maxWidth;
        final dragging = _dragFraction != null;
        final showBar = !widget.hidden || dragging;
        final fraction =
            _dragFraction ?? _fractionOf(widget.position, widget.duration);
        final previewText = _formatDuration(
          dragging ? _durationAt(_dragFraction!) : widget.position,
        );
        return RawGestureDetector(
          behavior: HitTestBehavior.opaque,
          gestures: <Type, GestureRecognizerFactory>{
            EagerGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
              () => EagerGestureRecognizer(),
              (_) {},
            ),
          },
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: _onDown,
            onPointerMove: _onMove,
            onPointerUp: _onUp,
            onPointerCancel: _onCancel,
            child: SizedBox(
              // 压缩进度条占位高度（原来 76 太高，把文案区挤到上面去了）。
              height: widget.boxHeight,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  if (showBar) ...[
                    Positioned(
                      left: 0,
                      right: 0,
                      top: widget.boxHeight - 4,
                      child: Container(
                        height: 3,
                        decoration: BoxDecoration(
                          color: Colors.white24,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    Positioned(
                      left: 0,
                      width: _width * fraction,
                      top: widget.boxHeight - 4,
                      child: Container(
                        height: 3,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    Positioned(
                      left: (_width * fraction - 5).clamp(0.0, _width - 10),
                      top: widget.boxHeight - 8,
                      child: Container(
                        width: 10,
                        height: 10,
                        decoration: const BoxDecoration(
                          color: Colors.white,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                  ],
                  if (dragging)
                    Positioned(
                      left: (_width * _dragFraction! - 72)
                          .clamp(0.0, _width - 144),
                      top: widget.boxHeight - 140,
                      child: Container(
                        width: 144,
                        decoration: BoxDecoration(
                          color: const Color(0xF0000000),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.white30),
                        ),
                        clipBehavior: Clip.hardEdge,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              width: 144,
                              height: 81,
                              child: _previewBytes != null
                                  ? Image.memory(
                                      _previewBytes!,
                                      gaplessPlayback: true,
                                      fit: BoxFit.cover,
                                      width: 144,
                                      height: 81,
                                    )
                                  : ColoredBox(
                                      color: Colors.black54,
                                      child: Center(
                                        child: _previewFailed
                                            ? const Icon(
                                                Icons.hide_image_outlined,
                                                color: Colors.white38,
                                                size: 20)
                                            : const SizedBox(
                                                width: 16,
                                                height: 16,
                                                child:
                                                    CircularProgressIndicator(
                                                        strokeWidth: 2,
                                                        color: Colors.white54),
                                              ),
                                      ),
                                    ),
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: Text(
                                _fine ? '精细 · $previewText' : previewText,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 设置面板：只保留「画面显示」，其余都在「高级设置」里。
class _SettingsSheet extends StatelessWidget {
  const _SettingsSheet({required this.controller, required this.sidePanel});

  final FeedController controller;
  final bool sidePanel;

  @override
  Widget build(BuildContext context) {
    final radius = sidePanel
        ? const BorderRadius.horizontal(left: Radius.circular(18))
        : const BorderRadius.vertical(top: Radius.circular(18));
    final panel = _FrostedPanel(
      borderRadius: radius,
      controller: controller,
      child: SafeArea(
        top: false,
        child: ListenableBuilder(
          listenable: controller,
          builder: (context, _) {
            final mode = controller.scaleMode;
            return SingleChildScrollView(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      '设置',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 12),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.refresh_rounded,
                          color: Color(0xFFFF2C55)),
                      title: const Text('换一批视频',
                          style: TextStyle(color: Colors.white, fontSize: 14)),
                      subtitle: const Text('重新拉取一批新的推荐视频',
                          style: TextStyle(color: Colors.white38, fontSize: 11)),
                      trailing: const Icon(Icons.chevron_right_rounded,
                          color: Colors.white38),
                      onTap: () {
                        final nav = Navigator.of(context);
                        nav.pop();
                        controller.shuffleFeed();
                      },
                    ),
                    const Divider(height: 20, color: Colors.white12),
                    const Text('画面显示',
                        style: TextStyle(color: Colors.white60, fontSize: 12)),
                    const SizedBox(height: 8),
                    SegmentedButton<VideoScaleMode>(
                      showSelectedIcon: false,
                      segments: [
                        for (final m in VideoScaleMode.values)
                          ButtonSegment<VideoScaleMode>(
                            value: m,
                            label:
                                Text(m.label, style: const TextStyle(fontSize: 12)),
                          ),
                      ],
                      selected: <VideoScaleMode>{mode},
                      onSelectionChanged: (selection) {
                        controller.setScaleMode(selection.first);
                      },
                    ),
                    const SizedBox(height: 8),
                    Text(mode.description,
                        style: const TextStyle(
                            color: Colors.white60, fontSize: 12)),
                    const SizedBox(height: 4),
                    const Text('默认：补全适应',
                        style: TextStyle(color: Colors.white38, fontSize: 11)),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.download_rounded,
                          color: Color(0xFFFF6B85)),
                      title: const Text('下载',
                          style: TextStyle(color: Colors.white, fontSize: 14)),
                      subtitle: const Text(
                          '当前视频清晰度 / 音频 / 图集图片下载到本地（后台通知进度）',
                          style: TextStyle(color: Colors.white38, fontSize: 11)),
                      trailing: const Icon(Icons.chevron_right_rounded,
                          color: Colors.white38),
                      onTap: () {
                        if (!controller.hasFeed || controller.items.isEmpty) return;
                        final item = controller.current;
                        final nav = Navigator.of(context);
                        nav.pop();
                        nav.push(MaterialPageRoute<void>(
                            builder: (_) => DownloadPage(item: item)));
                      },
                    ),
                    const Divider(height: 28, color: Colors.white12),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.block_rounded, color: Colors.white70),
                      title: const Text('不感兴趣',
                          style: TextStyle(color: Colors.white, fontSize: 14)),
                      subtitle: const Text(
                          '调用抖音不感兴趣接口，并把当前视频移出、接着播下一条',
                          style: TextStyle(color: Colors.white38, fontSize: 11)),
                      trailing: const Icon(Icons.chevron_right_rounded,
                          color: Colors.white38),
                      onTap: () async {
                        if (!controller.loggedIn) {
                          await controller.refreshLogin();
                        }
                        if (!controller.loggedIn) {
                          showTopToast(context, '请先登录抖音账号');
                          return;
                        }
                        final nav = Navigator.of(context);
                        final rootCtx = Navigator.of(context, rootNavigator: true)
                            .overlay!
                            .context;
                        nav.pop();
                        final msg = await controller.dislikeCurrent();
                        if (msg != null) showTopToast(rootCtx, msg);
                      },
                    ),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading:
                          const Icon(Icons.history_rounded, color: Colors.white70),
                      title: const Text('播放历史',
                          style: TextStyle(color: Colors.white, fontSize: 14)),
                      subtitle: Text(
                        '已记录 ${controller.settings.history.length} 条 · 播过的视频，重播时重新拉取地址',
                        style: const TextStyle(color: Colors.white38, fontSize: 11),
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded,
                          color: Colors.white38),
                      onTap: () {
                        final nav = Navigator.of(context);
                        nav.pop();
                        nav.push(
                          MaterialPageRoute<void>(
                            builder: (_) => HistoryPage(controller: controller),
                          ),
                        );
                      },
                    ),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading:
                          const Icon(Icons.tune_rounded, color: Colors.white70),
                      title: const Text('高级设置',
                          style: TextStyle(color: Colors.white, fontSize: 14)),
                      subtitle: const Text(
                          '清晰度 / 自动最高画质 / 切换速度 / 弹幕 / 循环 / 长按分区…',
                          style: TextStyle(color: Colors.white38, fontSize: 11)),
                      trailing: const Icon(Icons.chevron_right_rounded,
                          color: Colors.white38),
                      onTap: () {
                        final nav = Navigator.of(context);
                        nav.pop();
                        nav.push(
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                AdvancedSettingsPage(controller: controller),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
    if (!sidePanel) return panel;
    return SizedBox.expand(child: panel);
  }
}

/// 评论面板：/aweme/v1/web/comment/list/ 分页加载 + 二级回复 + 发表框。
class _CommentsSheet extends StatefulWidget {
  const _CommentsSheet({
    required this.item,
    required this.controller,
    this.onHeightChanged,
    this.sidePanel = false,
  });

  final FeedItem item;
  final FeedController controller;

  /// 开启“视频同步上移”时，评论区高度变化回调（参数为高度占比 0.3–0.95）。
  final ValueChanged<double>? onHeightChanged;

  /// 横屏右侧面板模式（宽 1/3，全高）。
  final bool sidePanel;

  @override
  State<_CommentsSheet> createState() => _CommentsSheetState();
}

class _CommentsSheetState extends State<_CommentsSheet> {
  final List<FeedComment> _comments = <FeedComment>[];
  final Map<String, List<FeedComment>> _replies = <String, List<FeedComment>>{};
  final Set<String> _repliesOpen = <String>{};
  final Set<String> _repliesLoading = <String>{};
  final Set<String> _repliesEnd = <String>{};
  final ScrollController _scroll = ScrollController();
  final TextEditingController _input = TextEditingController();
  int _cursor = 0;
  int _total = 0;
  bool _hasMore = false;
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;
  double _heightFraction = 0.7;
  bool _showSettings = false;
  double _pullDown = 0;
  bool _dismissed = false;
  double _dragOffset = 0;
  bool _draggingSheet = false;
  Animation<double>? _routeAnim;
  final FocusNode _inputFocus = FocusNode();
  final Set<String> _likedComments = <String>{};
  /// 刚发布成功、还没出现在服务端列表里的本地评论（刷新时保留在顶部）。
  final List<FeedComment> _localPosted = <FeedComment>[];
  FeedComment? _replyTarget;

  /// 回复的是二级回复时，记录它所属的一级评论 cid。
  String _replyParentId = '';

  /// 回复链次级页：当前查看哪条一级评论的回复链（null = 留言列表页）。
  String? _threadParentCid;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _heightFraction = widget.controller.settings.commentHeight;
    _scroll.addListener(_onScroll);
    _loadFirst();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final anim = ModalRoute.of(context)?.animation;
    if (!identical(anim, _routeAnim)) {
      _routeAnim?.removeListener(_onRouteTick);
      _routeAnim = anim;
      _routeAnim?.addListener(_onRouteTick);
    }
  }

  void _onRouteTick() {
    _pushInset();
  }

  /// 视频上移量和评论区弹窗动画同步：弹窗滑上来多少，视频就跟着让出多少，
  /// 这样展开/收起是跟手滑上去的，不会“闪现”。
  void _pushInset() {
    final cb = widget.onHeightChanged;
    if (cb == null) return;
    final v = (_routeAnim?.value ?? 1.0).clamp(0.0, 1.0);
    cb(_heightFraction * v);
  }


  @override
  void dispose() {
    _routeAnim?.removeListener(_onRouteTick);
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    _input.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    if (_scroll.position.pixels >= _scroll.position.maxScrollExtent - 240) {
      _loadMore();
    }
  }

  Future<void> _loadFirst() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await DouyinApi.fetchComments(widget.item.id, cursor: 0, count: 20);
      if (!mounted) return;
      setState(() {
        _comments
          ..clear()
          ..addAll(page.comments);
        // 保留本地刚发成功的评论（服务端入库有延迟；已出现在列表里就移除本地副本）。
        if (_localPosted.isNotEmpty) {
          final ids = _comments
              .map((e) => e.cid)
              .where((e) => e.isNotEmpty)
              .toSet();
          final keys = _comments.map((e) => '${e.name}|${e.text}').toSet();
          final keep = <FeedComment>[];
          for (final l in _localPosted) {
            final dup = (l.cid.isNotEmpty && ids.contains(l.cid)) ||
                keys.contains('${l.name}|${l.text}');
            if (!dup) keep.add(l);
          }
          _localPosted
            ..clear()
            ..addAll(keep);
          if (keep.isNotEmpty) _comments.insertAll(0, keep);
        }
        _cursor = page.cursor;
        _hasMore = page.hasMore && page.comments.isNotEmpty;
        _total = page.total > 0 ? page.total : widget.item.commentCount;
        _loading = false;
        // 刷新后原来打开的回复链如果不存在了就退回列表页。
        if (_threadParentCid != null &&
            !_comments.any((c) => c.cid == _threadParentCid)) {
          _threadParentCid = null;
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _comments
          ..clear()
          ..addAll(widget.item.comments);
        _hasMore = false;
        _loading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore) return;
    setState(() => _loadingMore = true);
    try {
      final page = await DouyinApi.fetchComments(widget.item.id, cursor: _cursor, count: 20);
      if (!mounted) return;
      setState(() {
        _comments.addAll(page.comments);
        _cursor = page.cursor;
        _hasMore = page.hasMore && page.comments.isNotEmpty;
        if (page.total > 0) _total = page.total;
        _loadingMore = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingMore = false;
        _hasMore = false;
      });
    }
  }

  Future<void> _loadReplies(FeedComment c, {bool more = false}) async {
    if (c.cid.isEmpty || _repliesLoading.contains(c.cid)) return;
    setState(() => _repliesLoading.add(c.cid));
    try {
      final existing = _replies[c.cid] ?? const <FeedComment>[];
      final page = await DouyinApi.fetchReplies(
        widget.item.id,
        c.cid,
        cursor: more ? existing.length : 0,
        count: 10,
      );
      if (!mounted) return;
      setState(() {
        _repliesLoading.remove(c.cid);
        _replies[c.cid] = more
            ? <FeedComment>[...existing, ...page.comments]
            : page.comments;
        _repliesOpen.add(c.cid);
        if (!page.hasMore || page.comments.isEmpty) _repliesEnd.add(c.cid);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _repliesLoading.remove(c.cid));
    }
  }

  void _toggleReplies(FeedComment c) {
    if (_repliesOpen.contains(c.cid)) {
      setState(() => _repliesOpen.remove(c.cid));
      return;
    }
    final cached = _replies[c.cid];
    if (cached != null && cached.isNotEmpty) {
      setState(() => _repliesOpen.add(c.cid));
      return;
    }
    _loadReplies(c);
  }

  void _toast(String msg) {
    if (!mounted) return;
    showTopToast(context, msg);
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _sending) return;
    if (!widget.controller.loggedIn) await widget.controller.refreshLogin();
    if (!widget.controller.loggedIn) {
      widget.controller.player.log('publish blocked: not logged in');
      _toast('请先登录抖音账号再评论');
      return;
    }
    final target = _replyTarget;
    final toReply = _replyParentId.isNotEmpty && target != null;
    setState(() => _sending = true);
    final res = await DouyinApi.publishComment(
      widget.item.id,
      text,
      replyId: target == null
          ? ''
          : (toReply ? _replyParentId : target.cid),
      replyToReplyId: toReply ? target.cid : '0',
    );
    if (!mounted) return;
    setState(() => _sending = false);
    widget.controller.player.log(
        'publishComment ok=${res.ok} msg=${res.message} replyId=${target?.cid ?? ''}');
    if (!res.ok) {
      final why = res.message.isEmpty
          ? '需要登录 Cookie 或互动安全凭据（bd-ticket-guard）'
          : res.message;
      _toast('评论发送失败：$why');
      return;
    }
    _input.clear();
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final local = (res.comment != null && res.comment!.text.isNotEmpty)
        ? res.comment!
        : FeedComment(
            name: '我',
            text: text,
            likes: 0,
            cid: 'local_$nowSec',
            createTime: nowSec,
          );
    final parentCid =
        toReply ? _replyParentId : (target != null ? target.cid : '');
    setState(() {
      _replyTarget = null;
      _replyParentId = '';
      if (target == null) {
        // 一级评论：本地立刻插到最前面，不等服务端刷新。
        _localPosted.insert(0, local);
        _comments.insert(0, local);
        _total += 1;
      } else {
        // 回复：插到对应一级评论的回复列表并展开。
        final list = List<FeedComment>.from(
            _replies[parentCid] ?? const <FeedComment>[]);
        list.insert(0, local);
        _replies[parentCid] = list;
        _repliesOpen.add(parentCid);
        _repliesEnd.remove(parentCid);
        final idx = _comments.indexWhere((c) => c.cid == parentCid);
        if (idx >= 0) {
          final old = _comments[idx];
          _comments[idx] = FeedComment(
            name: old.name,
            text: old.text,
            likes: old.likes,
            avatarUrl: old.avatarUrl,
            cid: old.cid,
            replyTotal: old.replyTotal + 1,
            createTime: old.createTime,
            ipLabel: old.ipLabel,
            isAuthor: old.isAuthor,
            images: old.images,
            media: old.media,
          );
        }
      }
    });
    _toast(target == null ? '评论已发布' : '已回复 @${target.name}');
    if (_scroll.hasClients) {
      unawaited(_scroll.animateTo(0,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut));
    }
    // 等服务端入库后再刷新一次（刷新会保留本地已插入的评论）。
    Future<void>.delayed(const Duration(milliseconds: 1500), () {
      if (mounted) unawaited(_loadFirst());
    });
  }

  /// 点击评论正文：开始回复这条一级评论。
  void _startReply(FeedComment c) {
    setState(() {
      _replyTarget = c;
      _replyParentId = '';
    });
    _focusInput();
  }

  /// 点击某条回复：回复这条二级回复（挂在它的一级评论 parent 下）。
  void _startReplyToReply(FeedComment parent, FeedComment reply) {
    setState(() {
      _replyTarget = reply;
      _replyParentId = parent.cid;
    });
    _focusInput();
  }

  /// 重新拉起输入框焦点（发完评论/收起键盘后再点评论也能弹键盘）。
  void _focusInput() {
    _inputFocus.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _inputFocus.requestFocus();
      SystemChannels.textInput.invokeMethod<void>('TextInput.show');
    });
  }

  void _cancelReply() {
    setState(() {
      _replyTarget = null;
      _replyParentId = '';
    });
  }

  /// 打开回复链次级页（在评论窗口内切换，不新开窗口）。
  void _openThread(FeedComment parent) {
    setState(() {
      _threadParentCid = parent.cid;
      _showSettings = false;
    });
    _repliesOpen.add(parent.cid);
    final cached = _replies[parent.cid];
    if (cached == null || cached.isEmpty) {
      _loadReplies(parent);
    }
  }

  void _closeThread() {
    setState(() => _threadParentCid = null);
  }

  /// 评论点赞 / 取消点赞。
  Future<void> _toggleCommentLike(FeedComment c) async {
    if (!widget.controller.loggedIn) await widget.controller.refreshLogin();
    if (!widget.controller.loggedIn) {
      _toast('请先登录抖音账号');
      return;
    }
    final liked = _likedComments.contains(c.cid);
    setState(() {
      if (liked) {
        _likedComments.remove(c.cid);
      } else {
        _likedComments.add(c.cid);
      }
    });
    final ok = await DouyinApi.diggComment(widget.item.id, c.cid, !liked);
    if (!ok) {
      _toast(!liked
          ? '评论点赞接口未生效（需要登录/互动凭据），已在本地标记'
          : '已在本地取消点赞（接口未生效）');
    }
  }

  /// 评论长按：在触点附近弹出水滴气泡菜单（复制 / 回复 / 点赞）。
  Future<void> _showCommentMenu(
    FeedComment c,
    Offset globalPos, {
    VoidCallback? onReply,
  }) async {
    HapticFeedback.mediumImpact();
    final screen = MediaQuery.sizeOf(context);
    const bubbleW = 208.0;
    const rowH = 44.0;
    const tailH = 10.0;
    final liked = _likedComments.contains(c.cid);
    final actions = <(String, IconData, Color, VoidCallback)>[
      ('复制评论', Icons.copy_rounded, Colors.white70, () {
        Clipboard.setData(ClipboardData(text: c.text));
        _toast('已复制评论');
      }),
      ('回复评论', Icons.reply_rounded, Colors.white70,
          onReply ?? () => _startReply(c)),
      (
        liked ? '取消点赞' : '点赞',
        liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
        liked ? const Color(0xFFFF2C55) : Colors.white70,
        () => _toggleCommentLike(c),
      ),
    ];
    final bodyH = actions.length * rowH + 10;
    final bubbleH = bodyH + tailH;
    final left =
        (globalPos.dx - bubbleW / 2).clamp(8.0, screen.width - bubbleW - 8.0);
    final placeAbove = globalPos.dy > bubbleH + 28;
    final top = placeAbove
        ? (globalPos.dy - bubbleH - 14).clamp(8.0, screen.height - bubbleH - 8.0)
        : (globalPos.dy + 20).clamp(8.0, screen.height - bubbleH - 8.0);
    final tailX = (globalPos.dx - left).clamp(24.0, bubbleW - 24.0);
    final tailAtTop = !placeAbove;
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '关闭评论菜单',
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 160),
      pageBuilder: (ctx, anim, _) {
        return Stack(children: [
          Positioned(
            left: left,
            top: top,
            width: bubbleW,
            height: bubbleH,
            child: Material(
              color: Colors.transparent,
              child: CustomPaint(
                painter: _BubblePainter(
                  color: const Color(0xF51B1E28),
                  borderColor: Colors.white24,
                  radius: 16,
                  tailAtTop: tailAtTop,
                  tailX: tailX,
                  tailSize: tailH,
                ),
                child: Padding(
                  padding: EdgeInsets.only(
                      top: tailAtTop ? tailH + 4 : 4,
                      bottom: tailAtTop ? 4 : tailH + 4),
                  child: Column(
                    children: [
                      for (final a in actions)
                        Expanded(
                          child: InkWell(
                            onTap: () {
                              Navigator.of(ctx).pop();
                              a.$4();
                            },
                            child: Row(
                              children: [
                                const SizedBox(width: 14),
                                Icon(a.$2, size: 16, color: a.$3),
                                const SizedBox(width: 10),
                                Text(a.$1,
                                    style: TextStyle(
                                        fontSize: 13,
                                        color: a.$1 == '取消点赞'
                                            ? const Color(0xFFFF6B85)
                                            : Colors.white)),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ]);
      },
      transitionBuilder: (ctx, anim, _, child) =>
          FadeTransition(opacity: anim, child: child),
    );
  }


  /// 评论时间：详细年月日时分。
  String _when(int unixSeconds) => _formatFullTime(unixSeconds);

  FeedComment? _findThreadParent() {
    final cid = _threadParentCid;
    if (cid == null) return null;
    for (final c in _comments) {
      if (c.cid == cid) return c;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final screenH = MediaQuery.sizeOf(context).height;
    // 输入法高度：面板整体加高并底部留白，输入框始终在键盘上方。
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final threadParent = _findThreadParent();
    final radius = widget.sidePanel
        ? const BorderRadius.horizontal(left: Radius.circular(18))
        : const BorderRadius.vertical(top: Radius.circular(18));
    final panel = _FrostedPanel(
      borderRadius: radius,
      controller: widget.controller,
      child: Column(
        children: [
          // 顶部拖动条：竖屏时上下拖动实时调整评论区高度，松手保存；横屏侧栏不显示。
          if (widget.sidePanel)
            const SizedBox(height: 10)
          else
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              // 非设置页：往下拖这条 tap 就是“下拉/关闭”，不再改高度。
              onVerticalDragStart: (_) => setState(() => _draggingSheet = true),
              onVerticalDragUpdate: (d) {
                if (_showSettings) return;
                // 跟手：面板整体跟手指下移，拖动中不关闭。
                setState(() {
                  _dragOffset = (_dragOffset + d.delta.dy).clamp(0.0, 9999.0);
                });
              },
              onVerticalDragEnd: (d) {
                if (_showSettings) return;
                final shouldClose = _dragOffset > 120 ||
                    (d.velocity.pixelsPerSecond.dy > 800 &&
                        _dragOffset > 30);
                setState(() => _draggingSheet = false);
                if (shouldClose && !_dismissed) {
                  _dismissed = true;
                  Navigator.of(context).maybePop();
                } else {
                  setState(() => _dragOffset = 0);
                }
              },
              onVerticalDragCancel: () {
                setState(() {
                  _draggingSheet = false;
                  _dragOffset = 0;
                });
              },
              child: SizedBox(
                height: 26,
                child: Center(
                  child: Container(
                    width: 44,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
            child: Row(
              children: [
                if (_showSettings)
                  IconButton(
                    tooltip: '返回评论',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    onPressed: () => setState(() => _showSettings = false),
                    icon: const Icon(Icons.arrow_back_rounded,
                        color: Colors.white70, size: 22),
                  )
                else if (threadParent != null)
                  IconButton(
                    tooltip: '返回评论列表',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    onPressed: _closeThread,
                    icon: const Icon(Icons.arrow_back_rounded,
                        color: Colors.white70, size: 22),
                  ),
                if (_showSettings || threadParent != null)
                  const SizedBox(width: 8),
                Text(
                  _showSettings
                      ? '评论区设置'
                      : (threadParent != null
                          ? '回复链'
                          : (_total > 0 ? '$_total 条评论' : '评论')),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                // 横屏侧栏模式暂时隐藏评论区设置入口。
                if (!_showSettings && threadParent == null && !widget.sidePanel)
                  IconButton(
                    tooltip: '评论区设置',
                    onPressed: () => setState(() => _showSettings = true),
                    icon: const Icon(Icons.settings_rounded,
                        color: Colors.white54, size: 20),
                  ),
              ],
            ),
          ),
          const Divider(height: 1, color: Colors.white12),
          Expanded(
            // 点输入框/列表以外区域收起键盘（评论条目自身的点击仍优先）。
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
              child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 240),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              transitionBuilder: (child, animation) {
                final slide = Tween<Offset>(
                  begin: const Offset(0.15, 0),
                  end: Offset.zero,
                ).animate(animation);
                return FadeTransition(
                  opacity: animation,
                  child: SlideTransition(position: slide, child: child),
                );
              },
              layoutBuilder: (currentChild, previousChildren) {
                return Stack(
                  alignment: Alignment.topCenter,
                  children: <Widget>[
                    ...previousChildren,
                    ?currentChild,
                  ],
                );
              },
              child: _showSettings
                  ? SingleChildScrollView(
                      key: const ValueKey<String>('comment-settings'),
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                      child: _CommentSettingsView(
                        controller: widget.controller,
                        onHeightChanged: (v) {
                          if (!mounted) return;
                          setState(() => _heightFraction = v);
                          _pushInset();
                        },
                      ),
                    )
                  : threadParent != null
                      ? _threadView(threadParent)
                      : KeyedSubtree(
                          key: const ValueKey<String>('comment-list'),
                          child: _commentsList(),
                        ),
            ),
            ),
          ),
          // 输入框是独立的底部输入组件：面板高度不变，只让它自己浮在键盘上方。
          if (!_showSettings)
            Padding(
              padding: EdgeInsets.only(bottom: keyboard),
              child: _inputBar(),
            ),
        ],
      ),
    );
    if (widget.sidePanel) return SizedBox.expand(child: panel);
    // 下拉跟手：内容跟着手指整体下移，松手超过阈值才关闭，否则弹回原位。
    return AnimatedSlide(
      offset: Offset(0, _dragOffset / screenH),
      duration: _draggingSheet
          ? Duration.zero
          : const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      child: SizedBox(height: screenH * _heightFraction, child: panel),
    );
  }

  Widget _commentsList() {
    return NotificationListener<ScrollNotification>(
      onNotification: _onScrollNotification,
      child: RefreshIndicator(
        onRefresh: _loadFirst,
        color: const Color(0xFFFF2C55),
        backgroundColor: const Color(0xFF1B1D24),
        child: _body(),
      ),
    );
  }

  /// 顶部继续往下拉：慢拉是刷新（RefreshIndicator），累计过 160 像素就直接收起评论区。
  bool _onScrollNotification(ScrollNotification n) {
    if (n is OverscrollNotification && n.overscroll < 0) {
      _pullDown += -n.overscroll;
      if (!_dismissed && _pullDown > 160) {
        _dismissed = true;
        Navigator.of(context).maybePop();
      }
    } else if (n is ScrollUpdateNotification && n.metrics.pixels >= 0) {
      _pullDown = 0;
    } else if (n is ScrollEndNotification) {
      if (!_dismissed) _pullDown = 0;
    }
    return false;
  }

  Widget _body() {
    if (_loading) {
      return const Center(
        child: SizedBox(
          width: 30,
          height: 30,
          child: CircularProgressIndicator(strokeWidth: 3, color: Colors.white70),
        ),
      );
    }
    if (_comments.isEmpty) {
      return ListView(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 80, 16, 12),
        children: [
          Center(
            child: Text(
              _error == null ? '还没有评论' : '评论加载失败：$_error',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white38, fontSize: 12),
            ),
          ),
        ],
      );
    }
    return ListView.builder(
      controller: _scroll,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      itemCount: _comments.length + 1,
      itemBuilder: (context, index) {
        if (index == _comments.length) return _footer();
        return _commentTile(_comments[index]);
      },
    );
  }

  Widget _footer() {
    if (_loadingMore) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 14),
        child: Center(
          child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white54),
          ),
        ),
      );
    }
    if (_hasMore) {
      return Center(
        child: TextButton(onPressed: _loadMore, child: const Text('加载更多评论')),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Center(
        child: Text(
          _error == null ? '没有更多评论了' : '评论来自条目兜底（$_error）',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: Colors.white38, fontSize: 11),
        ),
      ),
    );
  }

  Widget _commentTile(FeedComment c, {bool showReplies = true}) {
    final replies = _replies[c.cid] ?? const <FeedComment>[];
    final open = _repliesOpen.contains(c.cid);
    final loading = _repliesLoading.contains(c.cid);
    // 没有位置信息就整行不显示（不再写“未知位置”）。
    final where = c.ipLabel;
    final when = _when(c.createTime);
    final liked = _likedComments.contains(c.cid);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _avatar(c, 17),
          const SizedBox(width: 10),
          Expanded(
            // 点正文 = 回复该评论；长按 = 在触点处弹水滴气泡菜单。
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _startReply(c),
              onLongPressStart: (d) =>
                  _showCommentMenu(c, d.globalPosition),
              child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        c.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white60, fontSize: 12),
                      ),
                    ),
                    if (c.isAuthor) ...[
                      const SizedBox(width: 4),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 4, vertical: 1),
                        decoration: BoxDecoration(
                          color: const Color(0x33FF2C55),
                          borderRadius: BorderRadius.circular(3),
                        ),
                        child: const Text('作者',
                            style: TextStyle(
                                color: Color(0xFFFF6B85), fontSize: 10)),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 4),
                if (c.text.isNotEmpty)
                  EmojiText(c.text,
                      style: const TextStyle(
                          color: Colors.white, fontSize: 14, height: 1.35)),
                if (c.media.isNotEmpty || c.images.isNotEmpty)
                  _commentMediaRow(c.media.isNotEmpty
                      ? c.media
                      : c.images.map((u) => CommentMedia(url: u)).toList()),
                const SizedBox(height: 6),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 两栏/两行：位置一行、详细年月日时分一行（窄侧栏也不会被折叠）。
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (where.isNotEmpty)
                            Row(
                              children: [
                                const Icon(Icons.location_on_outlined,
                                    color: Colors.white30, size: 12),
                                const SizedBox(width: 2),
                                Expanded(
                                  child: Text(
                                    where,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        color: Colors.white38, fontSize: 11),
                                  ),
                                ),
                              ],
                            ),
                          if (when.isNotEmpty) ...[
                            const SizedBox(height: 1),
                            Text(
                              when,
                              style: const TextStyle(
                                  color: Colors.white30, fontSize: 11),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (showReplies && c.replyTotal > 0)
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => _toggleReplies(c),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          child: Text(
                            open ? '收起回复' : '展开 ${c.replyTotal} 条回复',
                            style: const TextStyle(
                              color: Colors.white54,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                if (showReplies && loading)
                  const Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white38),
                    ),
                  ),
                if (showReplies && open && replies.isNotEmpty)
                  _repliesBlock(c, replies),
              ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          Column(
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _toggleCommentLike(c),
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: Icon(
                    liked
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                    color: liked
                        ? const Color(0xFFFF2C55)
                        : Colors.white38,
                    size: 16,
                  ),
                ),
              ),
              const SizedBox(height: 2),
              Text('${c.likes + (liked ? 1 : 0)}',
                  style: TextStyle(
                      color: liked
                          ? const Color(0xFFFF2C55)
                          : Colors.white38,
                      fontSize: 11)),
            ],
          ),
        ],
      ),
    );
  }

  /// 展开的回复：和一级评论一样带详情（头像 / 名字 / 表情贴纸正文 / 位置 / 详细时间 / 点赞 / 作者标）。
  /// 点正文 = 回复这条回复；长按 = 打开「回复链」次级页。
  Widget _replyTile(FeedComment parent, FeedComment r, {bool inThread = false}) {
    final liked = _likedComments.contains(r.cid);
    final where = r.ipLabel;
    final when = _when(r.createTime);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _avatar(r, 13),
          const SizedBox(width: 10),
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _startReplyToReply(parent, r),
              onLongPressStart: (d) => inThread
                  ? _showCommentMenu(r, d.globalPosition,
                      onReply: () => _startReplyToReply(parent, r))
                  : _openThread(parent),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          r.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: Colors.white60, fontSize: 12),
                        ),
                      ),
                      if (r.isAuthor) ...[
                        const SizedBox(width: 4),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 4, vertical: 1),
                          decoration: BoxDecoration(
                            color: const Color(0x33FF2C55),
                            borderRadius: BorderRadius.circular(3),
                          ),
                          child: const Text('作者',
                              style: TextStyle(
                                  color: Color(0xFFFF6B85), fontSize: 10)),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  if (r.text.isNotEmpty)
                    EmojiText(r.text,
                        style: const TextStyle(
                            color: Colors.white, fontSize: 13, height: 1.35)),
                  if (r.media.isNotEmpty || r.images.isNotEmpty)
                    _commentMediaRow(r.media.isNotEmpty
                        ? r.media
                        : r.images.map((u) => CommentMedia(url: u)).toList()),
                  const SizedBox(height: 5),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (where.isNotEmpty)
                              Row(
                                children: [
                                  const Icon(Icons.location_on_outlined,
                                      color: Colors.white30, size: 12),
                                  const SizedBox(width: 2),
                                  Expanded(
                                    child: Text(
                                      where,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          color: Colors.white38, fontSize: 11),
                                    ),
                                  ),
                                ],
                              ),
                            if (when.isNotEmpty) ...[
                              const SizedBox(height: 1),
                              Text(
                                when,
                                style: const TextStyle(
                                    color: Colors.white30, fontSize: 11),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => _toggleCommentLike(r),
                        child: Padding(
                          padding: const EdgeInsets.all(2),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                liked
                                    ? Icons.favorite_rounded
                                    : Icons.favorite_border_rounded,
                                color: liked
                                    ? const Color(0xFFFF2C55)
                                    : Colors.white38,
                                size: 14,
                              ),
                              const SizedBox(width: 3),
                              Text(
                                '${r.likes + (liked ? 1 : 0)}',
                                style: TextStyle(
                                    color: liked
                                        ? const Color(0xFFFF2C55)
                                        : Colors.white38,
                                    fontSize: 11),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _repliesBlock(FeedComment parent, List<FeedComment> replies) {
    final ended = _repliesEnd.contains(parent.cid);
    return Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.only(left: 8),
      decoration: const BoxDecoration(
        border: Border(left: BorderSide(color: Colors.white12, width: 2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final r in replies) _replyTile(parent, r),
          if (!ended)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _loadReplies(parent, more: true),
              child: const Padding(
                padding: EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  '展开更多回复',
                  style: TextStyle(color: Colors.white54, fontSize: 11),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// 回复链次级页：一级评论 + 全部回复（同样的详情卡）。长按回复仍可弹气泡菜单。
  Widget _threadView(FeedComment parent) {
    final replies = _replies[parent.cid] ?? const <FeedComment>[];
    final loading = _repliesLoading.contains(parent.cid);
    final ended = _repliesEnd.contains(parent.cid);
    return ListView(
      key: ValueKey<String>('reply-thread-${parent.cid}'),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      children: [
        // 一级评论（不重复渲染内联回复块）
        _commentTile(parent, showReplies: false),
        const Divider(height: 20, color: Colors.white12),
        Padding(
          padding: const EdgeInsets.only(bottom: 2),
          child: Text(
            '全部回复（${replies.length}${ended ? '' : '+'}）',
            style: const TextStyle(
                color: Colors.white70,
                fontSize: 12,
                fontWeight: FontWeight.w700),
          ),
        ),
        for (final r in replies) _replyTile(parent, r, inThread: true),
        if (loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Center(
              child: SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: Colors.white38),
              ),
            ),
          )
        else if (!ended && replies.isNotEmpty)
          Center(
            child: TextButton(
              onPressed: () => _loadReplies(parent, more: true),
              child: const Text('加载更多回复',
                  style: TextStyle(color: Colors.white54, fontSize: 12)),
            ),
          )
        else if (replies.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(
              child: Text('还没有回复',
                  style: TextStyle(color: Colors.white38, fontSize: 12)),
            ),
          ),
      ],
    );
  }

  Widget _avatar(FeedComment c, double radius) {
    final hasAvatar = c.avatarUrl.isNotEmpty;
    return CircleAvatar(
      radius: radius,
      backgroundColor: Colors.white24,
      backgroundImage: hasAvatar ? NetworkImage(c.avatarUrl) : null,
      child: hasAvatar
          ? null
          : Text(
              c.name.isEmpty ? '?' : c.name.characters.first,
              style: TextStyle(color: Colors.white, fontSize: radius * 0.7),
            ),
    );
  }

  /// 评论附带的图片：最多显示 3 张 84 大小缩略图。
  Widget _commentMediaRow(List<CommentMedia> media) {
    if (media.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (var i = 0; i < media.length && i < 3; i++)
            GestureDetector(
              onTap: () => _openCommentMediaViewer(media, i),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: SizedBox(
                  width: 84,
                  height: 84,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _CommentThumb(media: media[i]),
                      if (media[i].hasVideo || media[i].isAnimated || media[i].isSticker)
                        Positioned(
                          right: 3,
                          bottom: 3,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 4, vertical: 1),
                            decoration: BoxDecoration(
                              color: Colors.black54,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              media[i].hasVideo
                                  ? '实况'
                                  : (media[i].isSticker ? '表情' : '动图'),
                              style: const TextStyle(
                                  color: Colors.white, fontSize: 9),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _openCommentMediaViewer(List<CommentMedia> media, int index) {
    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: '关闭图片预览',
      barrierColor: Colors.black,
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (ctx, _, _) => _CommentMediaViewer(
        media: media,
        initialIndex: index,
      ),
      transitionBuilder: (ctx, anim, _, child) => FadeTransition(
        opacity: anim,
        child: child,
      ),
    );
  }

  Widget _inputBar() {
    final target = _replyTarget;
    return SafeArea(
      top: false,
      // 独立输入框组件：自带底色与顶部分隔线，不随面板高度变化。
      child: Container(
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: Colors.white12)),
        ),
        child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 回复态提示条：回复 @xxx + 取消。
          if (target != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(16, 6, 8, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '回复 @${target.name}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: Color(0xFFFF6B85),
                          fontSize: 12,
                          fontWeight: FontWeight.w600),
                    ),
                  ),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _cancelReply,
                    child: const Padding(
                      padding: EdgeInsets.all(4),
                      child: Icon(Icons.close_rounded,
                          color: Colors.white54, size: 16),
                    ),
                  ),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _input,
                    focusNode: _inputFocus,
                    style: const TextStyle(color: Colors.white, fontSize: 14),
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _send(),
                    decoration: InputDecoration(
                      hintText: target == null
                          ? '留下你的评论…'
                          : '回复 @${target.name}…',
                      hintStyle: const TextStyle(
                          color: Colors.white38, fontSize: 13),
                      isDense: true,
                      filled: true,
                      fillColor: Colors.white10,
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(20),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
                _sending
                    ? const Padding(
                        padding: EdgeInsets.all(14),
                        child: SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Color(0xFFFF2C55)),
                        ),
                      )
                    : IconButton(
                        tooltip: '发送',
                        onPressed: _send,
                        icon: const Icon(Icons.send_rounded,
                            color: Color(0xFFFF2C55)),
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

/// 评论区设置页（评论区面板里点齿轮后在同一面板内切过去）：视频同步上移 + 评论区高度。
class _CommentSettingsView extends StatelessWidget {
  const _CommentSettingsView({required this.controller, this.onHeightChanged});

  final FeedController controller;
  final ValueChanged<double>? onHeightChanged;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller.settings,
      builder: (context, _) {
        final s = controller.settings;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('打开评论区时视频同步上移',
                  style: TextStyle(color: Colors.white, fontSize: 14)),
              subtitle: const Text('开启后视频缩放到评论区上方；关闭则评论区覆盖在视频上',
                  style: TextStyle(color: Colors.white38, fontSize: 11)),
              value: s.commentPushVideoUp,
              onChanged: controller.setCommentPushVideoUp,
            ),
            const SizedBox(height: 12),
            // 高度调节把手（可调 tap）：上下拖动直接改高度，连续调、不再用 seekbar。
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onVerticalDragUpdate: (d) {
                final screenH = MediaQuery.sizeOf(context).height;
                final next =
                    (controller.settings.commentHeight - d.delta.dy / screenH)
                        .clamp(0.3, 0.95);
                controller.settings.setCommentHeight(next);
                onHeightChanged?.call(next);
              },
              child: Container(
                margin: const EdgeInsets.symmetric(vertical: 4),
                padding: const EdgeInsets.symmetric(vertical: 12),
                decoration: BoxDecoration(
                  color: Colors.white10,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.white24),
                ),
                child: Column(
                  children: [
                    const Icon(Icons.unfold_more_rounded,
                        color: Colors.white70, size: 22),
                    const SizedBox(height: 4),
                    Text(
                      '上下拖动这里调整评论区高度 · ${(s.commentHeight * 100).round()}%',
                      style: const TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 4),
            const Text('在评论区顶部按住那条横条上下拖动也可以，松手后记住高度。',
                style: TextStyle(color: Colors.white38, fontSize: 11)),
            const SizedBox(height: 14),
            const Text('评论区手势',
                style: TextStyle(
                    color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            const Text(
              '· 最上面继续慢慢往下拉：出现刷新指示器，松手刷新评论；\n· 最上面再用力快速下拉：收起评论区。',
              style: TextStyle(color: Colors.white38, fontSize: 11, height: 1.5),
            ),
          ],
        );
      },
    );
  }
}



String _formatDuration(Duration d) {
  final totalSeconds = d.inSeconds;
  final minutes = (totalSeconds ~/ 60).toString().padLeft(2, '0');
  final seconds = (totalSeconds % 60).toString().padLeft(2, '0');
  return '$minutes:$seconds';
}

/// 界面控件透明度编辑器：背景就是当前视频，点任意控件弹出水滴气泡设置透明度/暂停显隐。
class LayoutEditorPage extends StatefulWidget {
  const LayoutEditorPage({super.key, required this.controller});

  final FeedController controller;

  @override
  State<LayoutEditorPage> createState() => _LayoutEditorPageState();
}

class _LayoutEditorPageState extends State<LayoutEditorPage> {
  final Map<String, GlobalKey> _keys = <String, GlobalKey>{
    for (final c in kUiControls) c.$1: GlobalKey(),
  };
  String? _selected;
  Rect? _anchor;

  void _select(String id, GlobalKey key) {
    final ctx = key.currentContext;
    if (ctx == null) return;
    final box = ctx.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    setState(() {
      _selected = id;
      _anchor = rect;
    });
  }

  void _closeBubble() {
    if (_selected == null) return;
    setState(() {
      _selected = null;
      _anchor = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return Scaffold(
      backgroundColor: Colors.black,
      body: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          if (!controller.hasFeed || controller.items.isEmpty) {
            return const Center(
              child: Text('还没有视频', style: TextStyle(color: Colors.white54)),
            );
          }
          final item = controller.current;
          final texId = controller.textureIdFor(controller.index);
          final aspect = controller.aspectFor(controller.index);
          final screen = MediaQuery.sizeOf(context);
          final rect = _anchor;
          final selected = _selected;
          return Stack(
            fit: StackFit.expand,
            children: [
              // 当前视频画面（编辑器背景）
              if (texId != null)
                ClipRect(
                  child: FittedBox(
                    fit: BoxFit.cover,
                    child: SizedBox(
                      width: aspect,
                      height: 1,
                      child: Texture(textureId: texId),
                    ),
                  ),
                ),
              const ColoredBox(color: Color(0x33000000)),
              // 控件预览（全部显示、可点选）
              Positioned.fill(
                child: _HudLayout(
                  controller: controller,
                  item: item,
                  paused: true,
                  editorKeys: _keys,
                  onSelect: _select,
                  onOpenProfile: () {},
                  onOpenComments: () {},
                  onOpenSettings: () {},
                  onOpenSearch: () {},
                ),
              ),
              // 左上角小标签（不整条盖住顶栏控件，顶栏也能点选）。
              Positioned(
                top: 0,
                left: 0,
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: Container(
                      padding: const EdgeInsets.only(right: 10),
                      decoration: BoxDecoration(
                        color: const Color(0xCC000000),
                        borderRadius: BorderRadius.circular(22),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.arrow_back_rounded,
                                color: Colors.white, size: 20),
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                          const Text(
                            '点控件设置透明度',
                            style: TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                                fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (selected != null && rect != null)
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTap: _closeBubble,
                  ),
                ),
              if (selected != null && rect != null)
                _buildBubble(context, screen, selected, rect),
            ],
          );
        },
      ),
    );
  }

  Widget _buildBubble(
      BuildContext context, Size screen, String id, Rect anchor) {
    final controller = widget.controller;
    final style = controller.settings.styleOfControl(id);
    var label = id;
    for (final c in kUiControls) {
      if (c.$1 == id) {
        label = c.$2;
        break;
      }
    }
    const bubbleW = 280.0;
    const bubbleH = 206.0;
    final centerX = anchor.center.dx.clamp(16.0, screen.width - 16.0);
    final left = (centerX - bubbleW / 2).clamp(8.0, screen.width - bubbleW - 8.0);
    final preferBelow = anchor.center.dy < screen.height / 2;
    var top = preferBelow ? anchor.bottom + 16 : anchor.top - bubbleH - 16;
    top = top.clamp(8.0, screen.height - bubbleH - 8.0);
    final tailX = (centerX - left).clamp(20.0, bubbleW - 20.0);

    return Positioned(
      left: left,
      top: top,
      width: bubbleW,
      child: CustomPaint(
        painter: _BubblePainter(
          color: const Color(0xF51B1E28),
          borderColor: Colors.white24,
          radius: 16,
          tailAtTop: preferBelow,
          tailX: tailX,
          tailSize: 10,
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
              14, preferBelow ? 22 : 12, 14, preferBelow ? 12 : 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Text(label,
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w700)),
                  const Spacer(),
                  InkWell(
                    onTap: _closeBubble,
                    child: const Padding(
                      padding: EdgeInsets.all(2),
                      child: Icon(Icons.close_rounded,
                          color: Colors.white54, size: 18),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  const Text('透明度',
                      style: TextStyle(color: Colors.white70, fontSize: 13)),
                  Expanded(
                    child: Slider(
                      min: 0,
                      max: 1,
                      value: style.opacity,
                      onChanged: (v) => controller.setControlStyle(
                        id,
                        style.copyWith(opacity: (v * 100).round() / 100),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 40,
                    child: Text('${(style.opacity * 100).round()}%',
                        textAlign: TextAlign.right,
                        style:
                            const TextStyle(color: Colors.white, fontSize: 12)),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Row(
                children: [
                  const Expanded(
                    child: Text('暂停时也不显示',
                        style: TextStyle(color: Colors.white70, fontSize: 13)),
                  ),
                  Switch(
                    value: style.hideWhenPaused,
                    onChanged: (v) => controller.setControlStyle(
                      id,
                      style.copyWith(hideWhenPaused: v),
                    ),
                  ),
                ],
              ),
              const Text(
                '0% = 播放时完全隐藏并自动补位；>0 时播放中也按该透明度显示；暂停时默认全部显示。',
                style: TextStyle(color: Colors.white38, fontSize: 11, height: 1.4),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 水滴气泡：圆角矩形 + 指向控件的小尖角。
class _BubblePainter extends CustomPainter {
  _BubblePainter({
    required this.color,
    required this.borderColor,
    required this.radius,
    required this.tailAtTop,
    required this.tailX,
    required this.tailSize,
  });

  final Color color;
  final Color borderColor;
  final double radius;
  final bool tailAtTop;
  final double tailX;
  final double tailSize;

  @override
  void paint(Canvas canvas, Size size) {
    final bodyTop = tailAtTop ? tailSize : 0.0;
    final bodyBottom = tailAtTop ? size.height : size.height - tailSize;
    final body = RRect.fromLTRBR(0, bodyTop, size.width, bodyBottom, Radius.circular(radius));
    final path = Path()..addRRect(body);
    if (tailAtTop) {
      path.moveTo(tailX - tailSize, bodyTop + 1);
      path.lineTo(tailX, bodyTop - tailSize);
      path.lineTo(tailX + tailSize, bodyTop + 1);
      path.close();
    } else {
      path.moveTo(tailX - tailSize, bodyBottom - 1);
      path.lineTo(tailX, bodyBottom + tailSize);
      path.lineTo(tailX + tailSize, bodyBottom - 1);
      path.close();
    }
    canvas.drawPath(path, Paint()..color = color);
    canvas.drawPath(
      path,
      Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(covariant _BubblePainter oldDelegate) =>
      oldDelegate.tailAtTop != tailAtTop ||
      oldDelegate.tailX != tailX ||
      oldDelegate.color != color;
}

/// unix 秒 → yyyy-MM-dd HH:mm（视频发布时间、评论区时间都用它）。
String _formatFullTime(int unixSeconds) {
  if (unixSeconds <= 0) return '';
  final dt = DateTime.fromMillisecondsSinceEpoch(unixSeconds * 1000);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${dt.year}-${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}';
}

String _formatCount(int count) {
  if (count >= 10000) {
    final w = count / 10000;
    return '${w.toStringAsFixed(w >= 10 ? 0 : 1)}万';
  }
  return '$count';
}


/// 可调时长的翻页物理：吸附动画固定跑 `durationMs` 毫秒（越小越快、越大越慢）。
class _SwitchSpeedPhysics extends PageScrollPhysics {
  const _SwitchSpeedPhysics({super.parent, required this.durationMs});

  final int durationMs;

  @override
  _SwitchSpeedPhysics applyTo(ScrollPhysics? ancestor) {
    return _SwitchSpeedPhysics(
      durationMs: durationMs,
      parent: buildParent(ancestor),
    );
  }

  @override
  double applyBoundaryConditions(ScrollMetrics position, double value) {
    final max = position.maxScrollExtent;
    const allow = 130.0;
    // 末尾允许额外下拉一点露出底部「加载中」，最多 130px；松手后由下方吸附模拟回到当前页。
    if (value > max) {
      if (value > max + allow) return value - (max + allow);
      return 0.0;
    }
    if (value < position.minScrollExtent) {
      return value - position.minScrollExtent;
    }
    return 0.0;
  }

  @override
  Simulation? createBallisticSimulation(ScrollMetrics position, double velocity) {
    if (!position.hasContentDimensions) return null;
    final tolerance = toleranceFor(position);
    final viewport = position.viewportDimension;
    if (viewport <= 0) return super.createBallisticSimulation(position, velocity);
    final page = position.pixels / viewport;
    double targetPage;
    if (velocity.abs() < tolerance.velocity) {
      targetPage = page.roundToDouble();
    } else if (velocity > 0) {
      targetPage = page.floorToDouble() + 1;
    } else {
      targetPage = page.ceilToDouble() - 1;
    }
    final maxPage = position.maxScrollExtent / viewport;
    targetPage = targetPage.clamp(0.0, maxPage < 0 ? 0.0 : maxPage);
    final target = targetPage * viewport;
    if ((target - position.pixels).abs() < tolerance.distance) return null;
    return _TimedPageSimulation(
      start: position.pixels,
      end: target,
      durationMs: durationMs.clamp(30, 1500),
    );
  }
}

/// 固定时长 + easeOutCubic 的翻页模拟（不受手指速度影响，时长可配）。
class _TimedPageSimulation extends Simulation {
  _TimedPageSimulation({
    required this.start,
    required this.end,
    required this.durationMs,
  });

  final double start;
  final double end;
  final int durationMs;

  double _progress(double time) =>
      (time * 1000.0 / durationMs).clamp(0.0, 1.0);

  @override
  double x(double time) {
    final t = _progress(time);
    final u = 1.0 - t;
    final eased = 1.0 - u * u * u;
    return start + (end - start) * eased;
  }

  @override
  double dx(double time) {
    final t = _progress(time);
    if (t >= 1.0) return 0.0;
    final u = 1.0 - t;
    return (end - start) * 3.0 * u * u * (1000.0 / durationMs);
  }

  @override
  bool isDone(double time) => _progress(time) >= 1.0;
}

/// 评论缩略图：普通图片/动图/表情包直接网络显示；HEIC/HDR 等 Flutter 解不了的走原生解码兜底。
class _CommentThumb extends StatelessWidget {
  const _CommentThumb({required this.media});

  final CommentMedia media;

  @override
  Widget build(BuildContext context) {
    final fit = media.isSticker ? BoxFit.contain : BoxFit.cover;
    return Image.network(
      media.url,
      fit: fit,
      gaplessPlayback: true,
      headers: const {
        'Referer': 'https://www.douyin.com/',
        'User-Agent':
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/155.0.0.0 Safari/537.36',
      },
      errorBuilder: (_, _, _) =>
          _NativeImageBytes(url: media.url, fit: fit, thumb: true),
    );
  }
}

/// 原生解码图片（支持 HEIC/AVIF/HDR 转 JPEG；GIF/WebP 原始字节保留动画）。
class _NativeImageBytes extends StatefulWidget {
  const _NativeImageBytes({
    required this.url,
    required this.fit,
    this.thumb = false,
  });

  final String url;
  final BoxFit fit;
  final bool thumb;

  @override
  State<_NativeImageBytes> createState() => _NativeImageBytesState();
}

class _NativeImageBytesState extends State<_NativeImageBytes> {
  late Future<Uint8List?> _future;

  @override
  void initState() {
    super.initState();
    _future = NativeVideoPlayer.instance.decodeImage(widget.url);
  }

  @override
  void didUpdateWidget(covariant _NativeImageBytes oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _future = NativeVideoPlayer.instance.decodeImage(widget.url);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List?>(
      future: _future,
      builder: (context, snap) {
        final bytes = snap.data;
        if (bytes != null && bytes.isNotEmpty) {
          return Image.memory(
            bytes,
            fit: widget.fit,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => _broken(),
          );
        }
        if (snap.connectionState != ConnectionState.done) {
          return const Center(
            child: SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(
                  strokeWidth: 2, color: Colors.white54),
            ),
          );
        }
        // 原生解码失败：退回 Flutter 网络图片再试一次。
        return Image.network(
          widget.url,
          fit: widget.fit,
          headers: const {
            'Referer': 'https://www.douyin.com/',
            'User-Agent':
                'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/155.0.0.0 Safari/537.36',
          },
          errorBuilder: (_, _, _) => _broken(),
        );
      },
    );
  }

  Widget _broken() => Center(
        child: Icon(Icons.broken_image_outlined,
            color: Colors.white24, size: widget.thumb ? 18 : 42),
      );
}

/// 评论图片/表情包全屏预览：左右滑动、双指缩放；动图/表情包自动播放；实况图片播放视频。
class _CommentMediaViewer extends StatefulWidget {
  const _CommentMediaViewer({required this.media, required this.initialIndex});

  final List<CommentMedia> media;
  final int initialIndex;

  @override
  State<_CommentMediaViewer> createState() => _CommentMediaViewerState();
}

class _CommentMediaViewerState extends State<_CommentMediaViewer> {
  late final PageController _pc;
  late int _index;

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex.clamp(0, widget.media.length - 1);
    _pc = PageController(initialPage: _index);
  }

  @override
  void dispose() {
    _pc.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          PageView.builder(
            controller: _pc,
            scrollDirection: Axis.vertical,
            itemCount: widget.media.length,
            onPageChanged: (i) => setState(() => _index = i),
            itemBuilder: (context, i) {
              final m = widget.media[i];
              if (m.hasVideo) return _LivePhotoView(media: m);
              return InteractiveViewer(
                minScale: 1,
                maxScale: 4,
                child: Center(
                  child: _NativeImageBytes(
                    url: m.url,
                    fit: m.isSticker ? BoxFit.contain : BoxFit.contain,
                  ),
                ),
              );
            },
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Row(
                children: [
                  IconButton(
                    tooltip: '关闭',
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.close_rounded,
                        color: Colors.white, size: 26),
                  ),
                  const Spacer(),
                  if (widget.media.length > 1)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: Colors.black54,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        '${_index + 1}/${widget.media.length}',
                        style: const TextStyle(
                            color: Colors.white, fontSize: 12),
                      ),
                    ),
                  const SizedBox(width: 6),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 实况图片预览：用独立原生播放器循环播放视频（静图作兜底/未就绪时显示）。
class _LivePhotoView extends StatefulWidget {
  const _LivePhotoView({required this.media});

  final CommentMedia media;

  @override
  State<_LivePhotoView> createState() => _LivePhotoViewState();
}

class _LivePhotoViewState extends State<_LivePhotoView> {
  int? _playerId;
  int? _textureId;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    final res = await NativeVideoPlayer.instance.create();
    if (!mounted) {
      final pid = (res?['playerId'] as num?)?.toInt();
      if (pid != null) await NativeVideoPlayer.instance.dispose(pid);
      return;
    }
    if (res == null) {
      setState(() => _failed = true);
      return;
    }
    final pid = (res['playerId'] as num).toInt();
    final tid = (res['textureId'] as num).toInt();
    setState(() {
      _playerId = pid;
      _textureId = tid;
    });
    try {
      await NativeVideoPlayer.instance.setLoop(pid, true);
      await NativeVideoPlayer.instance.prepare(
        pid,
        widget.media.videoUrl,
        autoPlay: true,
      );
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    final pid = _playerId;
    _playerId = null;
    if (pid != null) {
      unawaited(NativeVideoPlayer.instance.dispose(pid));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tid = _textureId;
    if (_failed || tid == null) {
      return Center(
        child: _NativeImageBytes(
          url: widget.media.url,
          fit: BoxFit.contain,
        ),
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        Center(
          child: FittedBox(
            fit: BoxFit.contain,
            child: SizedBox(
              width: 9 / 16,
              height: 1,
              child: Texture(textureId: tid),
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 26,
          child: Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Text('实况',
                  style: TextStyle(color: Colors.white, fontSize: 11)),
            ),
          ),
        ),
      ],
    );
  }
}

