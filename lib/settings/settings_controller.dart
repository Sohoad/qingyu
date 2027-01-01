import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../feed/feed_item.dart';
import '../player/video_quality.dart';
import '../player/video_scale_mode.dart';

/// 长按分区可指定的功能。
const String kZoneActionNone = 'none';
const String kZoneActionSettings = 'settings';
const String kZoneActionComments = 'comments';

/// 可配置透明度的界面控件（id → 中文名）。
const List<(String, String)> kUiControls = <(String, String)>[
  ('topBar', '顶部标签栏'),
  ('actionRail', '右侧按钮栏'),
  ('caption', '文案区'),
  ('progress', '进度条/设置'),
  ('playIcon', '暂停播放图标'),
];

/// 单个控件的显示样式。
class ControlStyle {
  const ControlStyle({this.opacity = 0, this.hideWhenPaused = false});

  /// 播放中显示的不透明度：0 = 完全隐藏；>0 时播放中也按该透明度显示。
  final double opacity;

  /// 暂停时也隐藏（默认 false：暂停时所有控件都显示）。
  final bool hideWhenPaused;

  ControlStyle copyWith({double? opacity, bool? hideWhenPaused}) => ControlStyle(
        opacity: opacity ?? this.opacity,
        hideWhenPaused: hideWhenPaused ?? this.hideWhenPaused,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'opacity': opacity,
        'hideWhenPaused': hideWhenPaused,
      };

  static ControlStyle fromJson(Object? raw) {
    if (raw is! Map) return const ControlStyle();
    final op = (raw['opacity'] as num?)?.toDouble() ?? 0;
    return ControlStyle(
      opacity: op.clamp(0.0, 1.0),
      hideWhenPaused: raw['hideWhenPaused'] == true,
    );
  }
}

const Map<String, String> kZoneActionLabels = <String, String>{
  kZoneActionSettings: '设置',
  kZoneActionComments: '打开评论区',
};

/// 全部持久化的播放设置。
class SettingsController extends ChangeNotifier {
  SettingsController(this._prefs)
      : _scaleMode = VideoScaleMode.fromId(_prefs.getString(_scaleKey)),
        _quality = VideoQuality.fromId(_prefs.getString(_qualityKey)),
        _loop = _prefs.getBool(_loopKey) ?? true,
        _zones = _loadZones(_prefs.getString(_zonesKey)),
        _danmakuEnabled = _prefs.getBool(_danmakuOnKey) ?? true,
        _danmakuSize = (_prefs.getInt(_danmakuSizeKey) ?? 0).clamp(0, 2),
        _danmakuRows = (_prefs.getInt(_danmakuRowsKey) ?? 3).clamp(1, 6),
        _danmakuOpacity =
            (_prefs.getDouble(_danmakuOpacityKey) ?? 0.8).clamp(0.2, 1.0),
        _commentHeight =
            (_prefs.getDouble(_commentHeightKey) ?? 0.7).clamp(0.3, 0.95),
        _pushVideoUp = _prefs.getBool(_pushVideoUpKey) ?? false,
        _autoMaxQuality = _prefs.getBool(_autoMaxQualityKey) ?? false,
        _switchMs = (_prefs.getInt(_switchMsKey) ?? 280).clamp(30, 1500),
        _historyRaw = _loadHistory(_prefs.getString(_historyKey)),
        _playbackSpeed =
            (_prefs.getDouble(_playbackSpeedKey) ?? 1.0).clamp(0.25, 4.0),
        _feedCursor = _prefs.getString(_feedCursorKey) ?? '0',
        _controlStyles = _loadControlStyles(_prefs.getString(_controlStylesKey)),
        _disclaimerAccepted = _prefs.getBool(_disclaimerKey) ?? false,
        _resumeId = _prefs.getString(_resumeIdKey) ?? '',
        _resumePosMs = _prefs.getInt(_resumePosKey) ?? 0,
        _hideBarsWhenPlaying = _prefs.getBool(_hideBarsKey) ?? true,
        _showBarsWhenPaused = _prefs.getBool(_showBarsKey) ?? true,
        _miniPlayerEnabled = _prefs.getBool(_miniPlayerKey) ?? false,
        _nodeAutoSelect = _prefs.getBool(_nodeAutoKey) ?? true,
        _preferredNode = _prefs.getString(_preferredNodeKey) ?? '',
        _nodeResultsRaw = _prefs.getString(_nodeResultsKey) ?? '',
        _topTabsSnapshotRaw = _prefs.getString(_topTabsSnapshotKey) ?? '',
        _feedTab = _prefs.getString(_feedTabKey) ?? 'recommend',
        _hiddenFeedTabs = (_prefs.getString(_hiddenFeedTabsKey) ?? '')
            .split(',')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toSet();

  static const String _scaleKey = 'video_scale_mode';
  static const String _qualityKey = 'video_quality';
  static const String _loopKey = 'video_loop';
  static const String _zonesKey = 'long_press_zones_v2';
  static const String _danmakuOnKey = 'danmaku_enabled';
  static const String _danmakuSizeKey = 'danmaku_size';
  static const String _danmakuRowsKey = 'danmaku_rows';
  static const String _danmakuOpacityKey = 'danmaku_opacity';
  static const String _commentHeightKey = 'comment_sheet_height';
  static const String _pushVideoUpKey = 'comment_push_video_up';
  static const String _autoMaxQualityKey = 'auto_max_quality';
  static const String _switchMsKey = 'page_switch_ms';
  static const String _historyKey = 'play_history_v1';
  static const String _playbackSpeedKey = 'playback_speed';
  static const String _feedCursorKey = 'feed_cursor_v1';
  static const String _controlStylesKey = 'control_styles_v1';
  static const String _disclaimerKey = 'disclaimer_accepted_v1';
  static const String _resumeIdKey = 'resume_play_id_v1';
  static const String _resumePosKey = 'resume_play_pos_ms_v1';
  static const String _hideBarsKey = 'hide_bars_when_playing';
  static const String _showBarsKey = 'show_bars_when_paused';
  static const String _miniPlayerKey = 'mini_player_enabled';
  static const String _feedTabKey = 'feed_tab_v1';
  static const String _nodeAutoKey = 'node_auto_select_v1';
  static const String _preferredNodeKey = 'preferred_node_v1';
  static const String _nodeResultsKey = 'node_results_v1';
  static const String _topTabsSnapshotKey = 'top_tabs_snapshot_v1';
  static const String _hiddenFeedTabsKey = 'hidden_feed_tabs_v1';

  /// 默认播放倍率的常规档位（显示两位小数）。
  static const List<double> playbackSpeedOptions = <double>[
    0.75,
    1.00,
    1.15,
    1.20,
    1.25,
    1.50,
    2.00,
  ];
  static const int _historyMax = 200;
  static const int _historyMaxAgeDays = 14;

  final SharedPreferences _prefs;

  VideoScaleMode _scaleMode;
  VideoQuality _quality;
  bool _loop;
  Map<int, String> _zones;
  bool _danmakuEnabled;
  int _danmakuSize;
  int _danmakuRows;
  double _danmakuOpacity;
  double _commentHeight;
  bool _pushVideoUp;
  bool _autoMaxQuality;
  int _switchMs;
  List<Map<String, dynamic>> _historyRaw;
  double _playbackSpeed;
  String _feedCursor;
  Map<String, ControlStyle> _controlStyles;
  bool _disclaimerAccepted;
  String _resumeId;
  int _resumePosMs;
  bool _hideBarsWhenPlaying;
  bool _showBarsWhenPaused;
  bool _miniPlayerEnabled;
  String _feedTab;
  Set<String> _hiddenFeedTabs;
  bool _nodeAutoSelect;
  String _preferredNode;
  String _nodeResultsRaw;
  String _topTabsSnapshotRaw;

  VideoScaleMode get scaleMode => _scaleMode;
  VideoQuality get quality => _quality;
  bool get loop => _loop;

  /// 3×3 长按分区：zone 0..8（0=左上角，按行优先）。缺省为 {0: 设置}。
  Map<int, String> get longPressZones => Map<int, String>.unmodifiable(_zones);

  bool get danmakuEnabled => _danmakuEnabled;
  int get danmakuSize => _danmakuSize;
  int get danmakuRows => _danmakuRows;
  double get danmakuOpacity => _danmakuOpacity;
  double get danmakuFontSize => const <double>[13, 17, 21][_danmakuSize];

  /// 评论区高度占比（0.3–0.95）。
  double get commentHeight => _commentHeight;

  /// 打开评论区时是否把视频顶到评论区上方（自动缩放比例）。
  bool get commentPushVideoUp => _pushVideoUp;

  /// 自动清晰度模式下始终取视频最高可用画质。
  bool get autoMaxQuality => _autoMaxQuality;

  /// 上下切换动画时长（毫秒）：越小越快，越大越慢。
  int get pageSwitchMs => _switchMs;

  /// 常规播放倍率（长按快进松手后恢复到这个倍率）。
  double get playbackSpeed => _playbackSpeed;

  /// 推荐流翻页游标（持久化：重启后从上次刷到的位置继续拉，避免又是默认那几条）。
  String get feedCursor => _feedCursor;

  /// 首次启动的免责声明是否已阅读并同意（同意后不再弹）。
  bool get disclaimerAccepted => _disclaimerAccepted;

  /// 播放时隐藏系统状态栏/导航栏（沉浸式）。
  bool get hideBarsWhenPlaying => _hideBarsWhenPlaying;

  Future<void> setHideBarsWhenPlaying(bool v) async {
    if (v == _hideBarsWhenPlaying) return;
    _hideBarsWhenPlaying = v;
    notifyListeners();
    await _prefs.setBool(_hideBarsKey, v);
  }

  /// 暂停时显示系统状态栏。
  bool get showBarsWhenPaused => _showBarsWhenPaused;

  Future<void> setShowBarsWhenPaused(bool v) async {
    if (v == _showBarsWhenPaused) return;
    _showBarsWhenPaused = v;
    notifyListeners();
    await _prefs.setBool(_showBarsKey, v);
  }

  /// 顶栏分区：recommend（推荐）/ featured（精选）/ 各内容分类 id（如 beauty、science…）。
  String get feedTab => _feedTab.isEmpty ? 'recommend' : _feedTab;

  Future<void> setFeedTab(String v) async {
    final tab = v.trim().isEmpty ? 'recommend' : v.trim();
    if (tab == _feedTab) return;
    _feedTab = tab;
    notifyListeners();
    await _prefs.setString(_feedTabKey, tab);
  }

  /// 顶栏分类 tab 隐藏管理：隐藏后顶栏不再显示该分类（推荐固定显示）。
  Set<String> get hiddenFeedTabs => _hiddenFeedTabs;
  bool isFeedTabHidden(String id) => _hiddenFeedTabs.contains(id);

  Future<void> setFeedTabHidden(String id, bool hidden) async {
    final changed = hidden ? _hiddenFeedTabs.add(id) : _hiddenFeedTabs.remove(id);
    if (!changed) return;
    notifyListeners();
    await _prefs.setString(_hiddenFeedTabsKey, _hiddenFeedTabs.join(','));
  }

  /// 顶栏分类 tab 快照：首次识别后固定，不再随翻页/刷流变化；可在设置里手动重新识别。
  List<String> get topTabSnapshot => _topTabsSnapshotRaw.isEmpty
      ? const <String>[]
      : _topTabsSnapshotRaw
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();

  Future<void> setTopTabSnapshot(List<String> ids) async {
    final raw = ids.join(',');
    if (raw == _topTabsSnapshotRaw) return;
    _topTabsSnapshotRaw = raw;
    notifyListeners();
    await _prefs.setString(_topTabsSnapshotKey, raw);
  }

  /// 播放节点：启动时自动测速并优选最快节点 / 手动指定节点。
  bool get nodeAutoSelect => _nodeAutoSelect;
  String get preferredNode => _preferredNode;
  List<Map<String, dynamic>> get nodeResults {
    if (_nodeResultsRaw.isEmpty) return const <Map<String, dynamic>>[];
    try {
      final v = jsonDecode(_nodeResultsRaw);
      if (v is List) {
        return v
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      }
    } catch (_) {}
    return const <Map<String, dynamic>>[];
  }

  Future<void> setNodeAutoSelect(bool v) async {
    if (v == _nodeAutoSelect) return;
    _nodeAutoSelect = v;
    notifyListeners();
    await _prefs.setBool(_nodeAutoKey, v);
  }

  Future<void> setPreferredNode(String host) async {
    final h = host.trim();
    if (h == _preferredNode) return;
    _preferredNode = h;
    notifyListeners();
    await _prefs.setString(_preferredNodeKey, h);
  }

  Future<void> setNodeResults(List<Map<String, dynamic>> list) async {
    _nodeResultsRaw = jsonEncode(list);
    notifyListeners();
    await _prefs.setString(_nodeResultsKey, _nodeResultsRaw);
  }

  /// 后台悬浮小窗播放（切到后台用系统悬浮窗继续播放，需悬浮窗权限）。
  bool get miniPlayerEnabled => _miniPlayerEnabled;

  Future<void> setMiniPlayerEnabled(bool v) async {
    if (v == _miniPlayerEnabled) return;
    _miniPlayerEnabled = v;
    notifyListeners();
    await _prefs.setBool(_miniPlayerKey, v);
  }

  /// 上次播放的视频 id 与进度（关闭 App 再打开接着播）。
  String get resumeId => _resumeId;
  int get resumePosMs => _resumePosMs;

  Future<void> setResumeState(String id, int posMs) async {
    if (id.isEmpty) return;
    if (id == _resumeId && (posMs - _resumePosMs).abs() < 300) return;
    _resumeId = id;
    _resumePosMs = posMs < 0 ? 0 : posMs;
    await _prefs.setString(_resumeIdKey, _resumeId);
    await _prefs.setInt(_resumePosKey, _resumePosMs);
  }

  Future<void> acceptDisclaimer() async {
    if (_disclaimerAccepted) return;
    _disclaimerAccepted = true;
    notifyListeners();
    await _prefs.setBool(_disclaimerKey, true);
  }

  /// 界面控件透明度/显示配置（缺省全部 opacity=0：播放时不显示，暂停时全显示）。
  Map<String, ControlStyle> get controlStyles =>
      Map<String, ControlStyle>.unmodifiable(_controlStyles);

  /// 默认样式：文案区默认 50% 常驻显示（播放时也半透明显示），其余默认 0（播放隐藏）。
  ControlStyle styleOfControl(String id) =>
      _controlStyles[id] ??
      (id == 'caption' ? const ControlStyle(opacity: 0.5) : const ControlStyle());

  static Map<String, ControlStyle> _loadControlStyles(String? raw) {
    final map = <String, ControlStyle>{};
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          decoded.forEach((k, v) {
            map['$k'] = ControlStyle.fromJson(v);
          });
        }
      } catch (_) {
        // 坏数据忽略，走默认。
      }
    }
    return map;
  }

  Future<void> setControlStyle(String id, ControlStyle style) async {
    _controlStyles = <String, ControlStyle>{..._controlStyles, id: style};
    notifyListeners();
    await _prefs.setString(
      _controlStylesKey,
      jsonEncode(_controlStyles.map((k, v) => MapEntry<String, dynamic>(k, v.toJson()))),
    );
  }

  Future<void> setFeedCursor(String value) async {
    if (value.isEmpty || value == _feedCursor) return;
    _feedCursor = value;
    await _prefs.setString(_feedCursorKey, value);
  }

  Future<void> setPlaybackSpeed(double value) async {
    final v = double.parse(value.clamp(0.25, 4.0).toStringAsFixed(2));
    if ((v - _playbackSpeed).abs() < 0.001) return;
    _playbackSpeed = v;
    notifyListeners();
    await _prefs.setDouble(_playbackSpeedKey, v);
  }

  /// 播放历史（最近的在前），最多 200 条、超过 14 天的自动清掉。
  List<FeedItem> get history {
    final out = <FeedItem>[];
    for (final m in _historyRaw) {
      final item = feedItemFromJson(m);
      if (item != null) out.add(item);
    }
    return out;
  }

  static List<Map<String, dynamic>> _loadHistory(String? raw) {
    final list = <Map<String, dynamic>>[];
    if (raw == null || raw.isEmpty) return list;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        for (final e in decoded) {
          if (e is Map) list.add(Map<String, dynamic>.from(e));
        }
      }
    } catch (_) {
      // 坏数据忽略。
    }
    return list;
  }

  /// 记录一条播放历史：同一条移到最前，超量/过期的自动清掉（长远缓存自动清）。
  Future<void> addHistory(FeedItem item) async {
    if (item.id.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final minTime = now - _historyMaxAgeDays * 24 * 3600 * 1000;
    final next = <Map<String, dynamic>>[
      <String, dynamic>{...item.toJson(), 'savedAt': now},
      ..._historyRaw.where((m) => m['id'] != item.id),
    ]
        .where((m) => ((m['savedAt'] as num?)?.toInt() ?? 0) >= minTime)
        .take(_historyMax)
        .toList();
    _historyRaw = next;
    notifyListeners();
    await _prefs.setString(_historyKey, jsonEncode(next));
  }

  Future<void> clearHistory() async {
    _historyRaw = <Map<String, dynamic>>[];
    notifyListeners();
    await _prefs.remove(_historyKey);
  }

  /// 默认长按分区：左上 = 设置，最下方 3 格 = 打开评论区。
  static Map<int, String> _defaultZones() => <int, String>{
        0: kZoneActionSettings,
        6: kZoneActionComments,
        7: kZoneActionComments,
        8: kZoneActionComments,
      };

  static Map<int, String> _loadZones(String? raw) {
    final zones = <int, String>{};
    if (raw == null || raw.isEmpty) {
      return _defaultZones();
    }
    if (raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          decoded.forEach((key, value) {
            final zone = int.tryParse('$key');
            if (zone == null || zone < 0 || zone > 8) return;
            if (value == kZoneActionSettings || value == kZoneActionComments) {
              zones[zone] = '$value';
            }
          });
        }
      } catch (_) {
        // 坏数据忽略，走默认。
      }
    }
    // 9 个分区里必须至少有一个「设置」；没有就默认左上角。
    if (!zones.values.contains(kZoneActionSettings)) {
      zones[0] = kZoneActionSettings;
    }
    return zones;
  }

  /// 设置某分区的功能。action 为 none 时清空该分区。
  /// 返回值：true 表示因为“至少要有一个设置分区”而被迫把左上角设成了默认值。
  Future<bool> setZoneAction(int zone, String action) async {
    if (zone < 0 || zone > 8) return false;
    final next = Map<int, String>.from(_zones);
    if (action == kZoneActionSettings || action == kZoneActionComments) {
      next[zone] = action;
    } else {
      next.remove(zone);
    }
    var forced = false;
    if (!next.values.contains(kZoneActionSettings)) {
      next[0] = kZoneActionSettings;
      forced = true;
    }
    _zones = next;
    notifyListeners();
    await _prefs.setString(
      _zonesKey,
      jsonEncode(next.map((k, v) => MapEntry<String, String>('$k', v))),
    );
    return forced;
  }

  Future<void> setScaleMode(VideoScaleMode mode) async {
    if (mode == _scaleMode) return;
    _scaleMode = mode;
    notifyListeners();
    await _prefs.setString(_scaleKey, mode.id);
  }

  Future<void> setQuality(VideoQuality quality) async {
    if (quality == _quality) return;
    _quality = quality;
    notifyListeners();
    await _prefs.setString(_qualityKey, quality.id);
  }

  Future<void> setLoop(bool value) async {
    if (value == _loop) return;
    _loop = value;
    notifyListeners();
    await _prefs.setBool(_loopKey, value);
  }

  Future<void> setDanmakuEnabled(bool value) async {
    if (value == _danmakuEnabled) return;
    _danmakuEnabled = value;
    notifyListeners();
    await _prefs.setBool(_danmakuOnKey, value);
  }

  Future<void> setDanmakuSize(int size) async {
    final v = size.clamp(0, 2);
    if (v == _danmakuSize) return;
    _danmakuSize = v;
    notifyListeners();
    await _prefs.setInt(_danmakuSizeKey, v);
  }

  Future<void> setDanmakuRows(int rows) async {
    final v = rows.clamp(1, 6);
    if (v == _danmakuRows) return;
    _danmakuRows = v;
    notifyListeners();
    await _prefs.setInt(_danmakuRowsKey, v);
  }

  Future<void> setDanmakuOpacity(double opacity) async {
    final v = opacity.clamp(0.2, 1.0);
    if ((v - _danmakuOpacity).abs() < 0.001) return;
    _danmakuOpacity = v;
    notifyListeners();
    await _prefs.setDouble(_danmakuOpacityKey, v);
  }

  Future<void> setCommentHeight(double value) async {
    final v = value.clamp(0.3, 0.95);
    if ((v - _commentHeight).abs() < 0.001) return;
    _commentHeight = v;
    notifyListeners();
    await _prefs.setDouble(_commentHeightKey, v);
  }

  Future<void> setCommentPushVideoUp(bool value) async {
    if (value == _pushVideoUp) return;
    _pushVideoUp = value;
    notifyListeners();
    await _prefs.setBool(_pushVideoUpKey, value);
  }

  Future<void> setAutoMaxQuality(bool value) async {
    if (value == _autoMaxQuality) return;
    _autoMaxQuality = value;
    notifyListeners();
    await _prefs.setBool(_autoMaxQualityKey, value);
  }

  Future<void> setPageSwitchMs(int value) async {
    final v = value.clamp(30, 1500);
    if (v == _switchMs) return;
    _switchMs = v;
    notifyListeners();
    await _prefs.setInt(_switchMsKey, v);
  }
}
