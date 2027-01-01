import 'package:material_ui/material_ui.dart';

import '../feed/feed_controller.dart';
import '../feed/video_categories.dart';
import '../feed/feed_page.dart' show LayoutEditorPage;
import '../player/native_player.dart';
import '../player/video_quality.dart';
import '../settings/settings_controller.dart';
import '../widgets/ambient_backdrop.dart';
import '../about_info.dart';
import '../update/app_version.dart';
import '../update/update_checker.dart';
import '../widgets/top_toast.dart';
import 'credentials_page.dart';

/// 高级设置：清晰度策略、上下切换速度、弹幕、循环、账号、3×3 长按分区。
/// 主「设置」面板只保留画面显示；其余都放到这里。
class AdvancedSettingsPage extends StatefulWidget {
  const AdvancedSettingsPage({super.key, required this.controller});

  final FeedController controller;

  @override
  State<AdvancedSettingsPage> createState() => _AdvancedSettingsPageState();
}

class _AdvancedSettingsPageState extends State<AdvancedSettingsPage> {
  FeedController get _controller => widget.controller;
  SettingsController get _settings => widget.controller.settings;

  Future<void> _editZone(int zone) async {
    final current = _settings.longPressZones[zone] ?? kZoneActionNone;
    final chosen = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xFF17191E),
      showDragHandle: true,
      builder: (sheetContext) {
        return SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text(
                  '分区 ${zone + 1}（${_zoneName(zone)}）',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              _zoneOption(sheetContext, kZoneActionSettings, '设置', current),
              _zoneOption(sheetContext, kZoneActionComments, '打开评论区', current),
              _zoneOption(sheetContext, kZoneActionNone, '不设置', current),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
    if (chosen == null) return;
    final forced = await _settings.setZoneAction(zone, chosen);
    if (!mounted) return;
    if (forced) {
      showTopToast(context, '9 个分区里至少要有一个「设置」，已把左上角设为「设置」');
    }
  }

  Widget _zoneOption(
    BuildContext sheetContext,
    String action,
    String label,
    String current,
  ) {
    final selected = current == action;
    return ListTile(
      leading: Icon(
        selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
        color: selected ? const Color(0xFFFF2C55) : Colors.white38,
      ),
      title: Text(
        label,
        style: TextStyle(
          color: Colors.white,
          fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
        ),
      ),
      onTap: () => Navigator.of(sheetContext).pop(action),
    );
  }

  String _zoneName(int zone) {
    const row = ['上', '中', '下'];
    const col = ['左', '中', '右'];
    return '${row[zone ~/ 3]}${col[zone % 3]}';
  }

  Widget _sectionTitle(String text) => Padding(
        padding: const EdgeInsets.only(top: 16, bottom: 4),
        child: Text(
          text,
          style: const TextStyle(
            color: Colors.white70,
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
      );

  Future<void> _openUrl(String url) async {
    await _controller.player.openUrl(url);
  }

  Widget _aboutLink(String label, IconData icon, String url) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => _openUrl(url),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: Colors.white10,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.white12),
        ),
        child: Column(
          children: [
            Icon(icon, size: 18, color: Colors.white70),
            const SizedBox(height: 4),
            Text(label,
                style: const TextStyle(color: Colors.white, fontSize: 12)),
          ],
        ),
      ),
    );
  }

  Widget _aboutRow(String label, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            Expanded(
              child: Text(label,
                  style: const TextStyle(color: Colors.white70, fontSize: 13)),
            ),
            const Icon(Icons.chevron_right_rounded,
                color: Colors.white38, size: 18),
          ],
        ),
      ),
    );
  }

  /// 检查更新：走 GitHub Releases（github.com/<owner>/<repo>）。
  Future<void> _checkUpdate() async {
    showTopToast(context, '正在检查更新…',
        duration: const Duration(seconds: 1));
    final info = await fetchLatestRelease();
    if (!mounted) return;
    if (info == null) {
      await _showInfoDialog('检查更新失败',
          '连不上 GitHub，或仓库 $kGithubOwner/$kGithubRepo 还没有发布 Release。');
      return;
    }
    if (!isNewerVersion(info.tagName, appVersion)) {
      await _showInfoDialog('已是最新版本',
          '当前版本 v$appVersion，GitHub 最新版本 ${info.tagName.isEmpty ? '未知' : info.tagName}。');
      return;
    }
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF17191E),
        title: Text('发现新版本 ${info.tagName}',
            style: const TextStyle(color: Colors.white, fontSize: 16)),
        content: SingleChildScrollView(
          child: Text(
            (info.body.trim().isEmpty ? '暂无更新说明。' : info.body.trim()) +
                '\n\n当前版本：v$appVersion',
            style: const TextStyle(
                color: Colors.white70, fontSize: 13, height: 1.5),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('稍后',
                style: TextStyle(color: Colors.white54)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFFF2C55)),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('前往下载'),
          ),
        ],
      ),
    );
    if (go == true) {
      final url = info.downloadUrl.isNotEmpty
          ? info.downloadUrl
          : (info.htmlUrl.isNotEmpty ? info.htmlUrl : kGithubReleaseUrl);
      await _openUrl(url);
    }
  }

  Future<void> _showInfoDialog(String title, String body) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF17191E),
        title: Text(title,
            style: const TextStyle(color: Colors.white, fontSize: 16)),
        content: Text(body,
            style: const TextStyle(
                color: Colors.white70, fontSize: 13, height: 1.5)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('知道了',
                style: TextStyle(color: Color(0xFFFF2C55))),
          ),
        ],
      ),
    );
  }

  Future<void> _showPolicyDialog({bool disclaimer = false}) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF17191E),
        title: Text(
          disclaimer ? '免责声明' : '隐私策略',
          style: const TextStyle(color: Colors.white, fontSize: 16),
        ),
        content: SingleChildScrollView(
          child: Text(
            disclaimer ? kDisclaimerText : kPrivacyText,
            style: const TextStyle(
                color: Colors.white70, fontSize: 13, height: 1.6),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('我知道了',
                style: TextStyle(color: Color(0xFFFF2C55))),
          ),
        ],
      ),
    );
  }

  Widget _hint(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Text(
          text,
          style: const TextStyle(color: Colors.white38, fontSize: 11, height: 1.4),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const Text('高级设置'),
        foregroundColor: Colors.white,
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          // 高级设置也采样当前视频的模糊氛围当背景，不是纯黑。
          AmbientBackdrop(controller: _controller, blur: 34),
          const ColoredBox(color: Color(0x99000000)),
          ListenableBuilder(
            // 长按分区等设置存在 SettingsController 里，两个都监听改完才实时刷新。
            listenable: Listenable.merge([_controller, _settings]),
            builder: (context, _) {
              final s = _settings;
              final zones = s.longPressZones;
              final quality = _controller.quality;
              return SafeArea(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 48, 16, 28),
                  children: [
              _sectionTitle('视频清晰度（全局）'),
              SegmentedButton<VideoQuality>(
                showSelectedIcon: false,
                segments: [
                  for (final q in VideoQuality.values)
                    ButtonSegment<VideoQuality>(
                      value: q,
                      label: Text(q.label, style: const TextStyle(fontSize: 12)),
                    ),
                ],
                selected: <VideoQuality>{quality},
                onSelectionChanged: (selection) {
                  _controller.setQuality(selection.first);
                },
              ),
              const SizedBox(height: 8),
              Text(quality.description,
                  style: const TextStyle(color: Colors.white60, fontSize: 12)),
              _hint('自动：未开“自动最高画质”时按实测网速选档（≥2.5Mbps→1080P，≥1.2Mbps→720P，否则540P）'),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('自动最高画质',
                    style: TextStyle(color: Colors.white, fontSize: 14)),
                subtitle: const Text('开启后“自动”直接按视频最高可用清晰度播放',
                    style: TextStyle(color: Colors.white38, fontSize: 11)),
                value: s.autoMaxQuality,
                onChanged: _controller.setAutoMaxQuality,
              ),
              const Divider(height: 20, color: Colors.white12),
              _sectionTitle('播放节点（CDN 测速优选）'),
              Text(
                '当前节点：${s.preferredNode.isEmpty ? '未测速（使用视频原始节点）' : s.preferredNode}',
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: () async {
                      showTopToast(context, '节点测速中，请稍候…');
                      await _controller.runNodeSpeedTest(manual: true);
                      if (!mounted) return;
                      final node = _settings.preferredNode;
                      showTopToast(context, '测速完成，当前节点：${node.isEmpty ? '保持原始' : node}');
                    },
                    icon: const Icon(Icons.speed_rounded, size: 16),
                    label: const Text('节点测速'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _controller.setAutoNodePreferred(),
                    icon: const Icon(Icons.star_rounded, size: 16),
                    label: const Text('自动优选（推荐）'),
                  ),
                ],
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('启动时自动测速选最快节点',
                    style: TextStyle(color: Colors.white, fontSize: 14)),
                subtitle: const Text('每次启动用真实视频地址测各 CDN 节点，自动选最快的一个',
                    style: TextStyle(color: Colors.white38, fontSize: 11)),
                value: s.nodeAutoSelect,
                onChanged: (v) async {
                  if (v) {
                    await _controller.setAutoNodePreferred();
                  } else {
                    await _settings.setNodeAutoSelect(false);
                  }
                },
              ),
              if (s.nodeResults.isNotEmpty) ...[
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    ChoiceChip(
                      label: const Text('自动优选', style: TextStyle(fontSize: 11)),
                      selected: s.nodeAutoSelect,
                      onSelected: (_) => _controller.setAutoNodePreferred(),
                    ),
                    for (final e in s.nodeResults.take(12))
                      ChoiceChip(
                        label: Text(
                          '${e['host']}  ${e['ok'] == true ? '${e['ms']}ms' : '失败'}',
                          style: const TextStyle(fontSize: 11),
                        ),
                        selected: !s.nodeAutoSelect &&
                            s.preferredNode == '${e['host']}',
                        onSelected: (_) {
                          if (e['ok'] == true) {
                            _controller.selectNode('${e['host']}');
                          }
                        },
                      ),
                  ],
                ),
              ],
              _hint('测速 = 用当前视频地址替换 CDN 节点实测耗时（可用优先、耗时越短越快）；自动优选会用最快可用节点，也可手动点选某个节点。'),
              const Divider(height: 20, color: Colors.white12),
              _sectionTitle('上下切换速度'),
              Row(
                children: [
                  Text('${s.pageSwitchMs} ms',
                      style: const TextStyle(color: Colors.white, fontSize: 13)),
                  Expanded(
                    child: Slider(
                      min: 50,
                      max: 1200,
                      divisions: 23,
                      value: s.pageSwitchMs.clamp(50, 1200).toDouble(),
                      label: '${s.pageSwitchMs} ms',
                      onChanged: (v) =>
                          _controller.setSwitchSpeedMs(v.round()),
                    ),
                  ),
                ],
              ),
              _hint('切页吸附动画时长（毫秒）：越小越快，越大越慢，默认 280ms'),
              const Divider(height: 20, color: Colors.white12),
              _sectionTitle('默认播放倍率'),
              Row(
                children: [
                  Text('${s.playbackSpeed.toStringAsFixed(2)}x',
                      style: const TextStyle(color: Colors.white, fontSize: 13)),
                  Expanded(
                    child: Slider(
                      min: 0.50,
                      max: 3.00,
                      divisions: 50,
                      value: s.playbackSpeed.clamp(0.50, 3.00),
                      label: '${s.playbackSpeed.toStringAsFixed(2)}x',
                      onChanged: (v) => _controller
                          .setPlaybackSpeed(double.parse(v.toStringAsFixed(2))),
                    ),
                  ),
                ],
              ),
              _hint('滑条 0.50x–3.00x（步进 0.05，显示两位小数）；长按左右边缘快进松手后恢复到这个倍率'),
              const Divider(height: 20, color: Colors.white12),
              _sectionTitle('界面控件透明度'),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.tune_rounded, color: Colors.white70),
                title: const Text('打开控件透明度编辑器',
                    style: TextStyle(color: Colors.white, fontSize: 14)),
                subtitle: const Text(
                    '背景是当前视频，点任意控件弹出水滴气泡设置透明度 / 暂停时也不显示',
                    style: TextStyle(color: Colors.white38, fontSize: 11)),
                trailing: const Icon(Icons.chevron_right_rounded,
                    color: Colors.white38),
                onTap: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => LayoutEditorPage(controller: _controller),
                    ),
                  );
                },
              ),
              const Divider(height: 20, color: Colors.white12),
              _sectionTitle('弹幕'),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('显示弹幕',
                    style: TextStyle(color: Colors.white, fontSize: 14)),
                subtitle: const Text('优先用抖音弹幕接口，没有弹幕的视频用该视频评论充当',
                    style: TextStyle(color: Colors.white38, fontSize: 11)),
                value: s.danmakuEnabled,
                onChanged: _controller.setDanmakuEnabled,
              ),
              Row(
                children: [
                  const Text('弹幕大小',
                      style: TextStyle(color: Colors.white60, fontSize: 12)),
                  const Spacer(),
                  SegmentedButton<int>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment<int>(
                          value: 0,
                          label: Text('小', style: TextStyle(fontSize: 12))),
                      ButtonSegment<int>(
                          value: 1,
                          label: Text('中', style: TextStyle(fontSize: 12))),
                      ButtonSegment<int>(
                          value: 2,
                          label: Text('大', style: TextStyle(fontSize: 12))),
                    ],
                    selected: <int>{s.danmakuSize},
                    onSelectionChanged: (v) => _controller.setDanmakuSize(v.first),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Text('行数 ${s.danmakuRows}',
                      style: const TextStyle(color: Colors.white60, fontSize: 12)),
                  Expanded(
                    child: Slider(
                      min: 1,
                      max: 6,
                      divisions: 5,
                      value: s.danmakuRows.toDouble(),
                      onChanged: (v) => _controller.setDanmakuRows(v.round()),
                    ),
                  ),
                ],
              ),
              Row(
                children: [
                  Text('透明度 ${(s.danmakuOpacity * 100).round()}%',
                      style: const TextStyle(color: Colors.white60, fontSize: 12)),
                  Expanded(
                    child: Slider(
                      min: 0.2,
                      max: 1.0,
                      divisions: 8,
                      value: s.danmakuOpacity,
                      onChanged: _controller.setDanmakuOpacity,
                    ),
                  ),
                ],
              ),
              const Divider(height: 20, color: Colors.white12),
              _sectionTitle('播放与账号'),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('单个视频循环播放',
                    style: TextStyle(color: Colors.white, fontSize: 14)),
                subtitle: const Text('关闭后播完停在最后一帧',
                    style: TextStyle(color: Colors.white38, fontSize: 11)),
                value: _controller.looping,
                onChanged: _controller.setLoop,
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.key_rounded, color: Colors.white70),
                title: const Text('抖音登录凭据（Cookie）',
                    style: TextStyle(color: Colors.white, fontSize: 14)),
                subtitle: const Text('填写网页版 Cookie 后使用真实推荐流',
                    style: TextStyle(color: Colors.white38, fontSize: 11)),
                trailing: const Icon(Icons.chevron_right_rounded,
                    color: Colors.white38),
                onTap: () async {
                  final saved = await Navigator.of(context).push<bool>(
                    MaterialPageRoute<bool>(builder: (_) => const CredentialsPage()),
                  );
                  await _controller.refreshLogin();
                  if (saved == true) {
                    await _controller.reloadFeed();
                  }
                },
              ),
              const Divider(height: 20, color: Colors.white12),
              _sectionTitle('系统界面'),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('播放时隐藏系统状态栏',
                    style: TextStyle(color: Colors.white, fontSize: 14)),
                subtitle: const Text('播放中进入沉浸式，隐藏状态栏与导航栏',
                    style: TextStyle(color: Colors.white38, fontSize: 11)),
                value: s.hideBarsWhenPlaying,
                onChanged: s.setHideBarsWhenPlaying,
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('暂停时显示系统状态栏',
                    style: TextStyle(color: Colors.white, fontSize: 14)),
                subtitle: const Text('暂停时恢复状态栏显示（关闭则一直沉浸）',
                    style: TextStyle(color: Colors.white38, fontSize: 11)),
                value: s.showBarsWhenPaused,
                onChanged: s.setShowBarsWhenPaused,
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('后台悬浮小窗播放',
                    style: TextStyle(color: Colors.white, fontSize: 14)),
                subtitle: const Text('切到后台后用系统悬浮小窗继续播放（需悬浮窗权限）',
                    style: TextStyle(color: Colors.white38, fontSize: 11)),
                value: s.miniPlayerEnabled,
                onChanged: (v) async {
                  await s.setMiniPlayerEnabled(v);
                  NativeVideoPlayer.instance.setMiniEnabled(v);
                  if (v) {
                    final p = NativeVideoPlayer.instance;
                    final ok = await p.hasOverlayPermission();
                    if (!ok) {
                      await p.requestOverlayPermission();
                      if (mounted) {
                        showTopToast(context, '请在系统设置里允许「显示在其他应用上层」');
                      }
                    }
                  }
                },
              ),
              const Divider(height: 20, color: Colors.white12),
              _sectionTitle('顶栏分类管理'),
              _hint('点选要显示的分类 tab（推荐固定显示）；隐藏后顶栏不再出现，当前所在分类被隐藏会自动回到推荐流。'),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilterChip(
                    label: const Text('精选', style: TextStyle(fontSize: 12)),
                    selected: !s.isFeedTabHidden('featured'),
                    onSelected: (v) async {
                      await s.setFeedTabHidden('featured', !v);
                      await _controller.onCategoryTabsChanged();
                    },
                  ),
                  for (final c in VideoCategories.all)
                    FilterChip(
                      label: Text(c.label, style: const TextStyle(fontSize: 12)),
                      selected: !s.isFeedTabHidden(c.id),
                      onSelected: (v) async {
                        await s.setFeedTabHidden(c.id, !v);
                        await _controller.onCategoryTabsChanged();
                      },
                    ),
                ],
              ),
              const SizedBox(height: 12),
              const Divider(height: 20, color: Colors.white12),
              _sectionTitle('长按分区（3 × 3）'),
              _hint('把竖屏画面分成 9 块，长按某一块执行它绑定的功能；点下面的格子可以改绑。'),
              _hint('规则：9 个分区里必须至少有一个「设置」；如果改完一个都没有，会自动把左上角设为「设置」。'),
              const SizedBox(height: 8),
              Center(
                child: SizedBox(
                  // 压缩占位：固定高度 300，宽度铺满可用宽度（格子宽一点，不再被挤成竖条）。
                  height: 300,
                  child: AspectRatio(
                    aspectRatio: MediaQuery.sizeOf(context).width / 300,
                    child: Container(
                    decoration: BoxDecoration(
                      color: const Color(0xFF17191E),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: Colors.white12),
                    ),
                    padding: const EdgeInsets.all(6),
                    child: LayoutBuilder(
                      builder: (context, grid) {
                        // 按容器高度算每格高度，3×3 铺满整个预览框（屏幕实际比例），不留底部空白。
                        final cellHeight =
                            ((grid.maxHeight - 8) / 3).clamp(20.0, 2000.0);
                        return GridView.builder(
                          physics: const NeverScrollableScrollPhysics(),
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 3,
                            mainAxisExtent: cellHeight,
                            mainAxisSpacing: 4,
                            crossAxisSpacing: 4,
                          ),
                          itemCount: 9,
                      itemBuilder: (context, zone) {
                        final action = zones[zone];
                        final isSet = action != null;
                        final label = isSet ? kZoneActionLabels[action]! : '未设置';
                        return InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: () => _editZone(zone),
                          child: Container(
                            decoration: BoxDecoration(
                              color: isSet
                                  ? const Color(0x33FF2C55)
                                  : Colors.white10,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: isSet
                                    ? const Color(0x88FF2C55)
                                    : Colors.white12,
                              ),
                            ),
                            padding: const EdgeInsets.all(4),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  _zoneName(zone),
                                  style: const TextStyle(
                                    color: Colors.white38,
                                    fontSize: 10,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  label,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: isSet ? Colors.white : Colors.white38,
                                    fontSize: 12,
                                    fontWeight: isSet
                                        ? FontWeight.w700
                                        : FontWeight.w400,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                          },
                        );
                      },
                    ),
                  ),
                ),
              ),
              ),
              const SizedBox(height: 8),
              const Text(
                '示意预览：9 个格子按行对应屏幕的 3×3 区域（上左 → 下右）。',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white38, fontSize: 11),
              ),
              const SizedBox(height: 24),
              const Divider(color: Colors.white12, height: 24),
              _sectionTitle('关于'),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white10,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.white12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Icon(Icons.play_arrow_rounded,
                              color: Color(0xFF1E222C), size: 30),
                        ),
                        const SizedBox(width: 12),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('轻遇',
                                style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700)),
                            const SizedBox(height: 2),
                            Text('作者 $kAuthorName · v$appVersion',
                                style: const TextStyle(
                                    color: Colors.white54, fontSize: 12)),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                            child: _aboutLink('酷安', Icons.storefront_rounded,
                                kAuthorCoolapkUrl)),
                        const SizedBox(width: 8),
                        Expanded(
                            child: _aboutLink('Telegram', Icons.send_rounded,
                                kAuthorTelegramUrl)),
                        const SizedBox(width: 8),
                        Expanded(
                            child: _aboutLink('QQ 频道', Icons.forum_rounded,
                                kAuthorQqChannelUrl)),
                      ],
                    ),
                    const SizedBox(height: 4),
                    _aboutRow('检查更新', _checkUpdate),
                    _aboutRow('隐私策略', () => _showPolicyDialog()),
                    _aboutRow('免责声明',
                        () => _showPolicyDialog(disclaimer: true)),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                '部分代码来自网络开源信息交流，仅供学习交流，下载后请在 24 小时内删除。',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white38, fontSize: 11, height: 1.4),
              ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
