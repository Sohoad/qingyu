import 'package:material_ui/material_ui.dart';

import '../feed/feed_controller.dart';
import '../widgets/ambient_backdrop.dart';
import '../widgets/top_toast.dart';

/// 播放节点子页面：节点测速 / 自动优选 / 手动选择节点（返回回到高级设置）。
class NodeSettingsPage extends StatefulWidget {
  const NodeSettingsPage({super.key, required this.controller});

  final FeedController controller;

  @override
  State<NodeSettingsPage> createState() => _NodeSettingsPageState();
}

class _NodeSettingsPageState extends State<NodeSettingsPage> {
  bool _testing = false;

  FeedController get _controller => widget.controller;

  Future<void> _runTest() async {
    if (_testing) return;
    setState(() => _testing = true);
    showTopToast(context, '节点测速中，请稍候…');
    try {
      await _controller.runNodeSpeedTest(manual: true);
    } finally {
      if (mounted) setState(() => _testing = false);
    }
    if (!mounted) return;
    final node = _controller.settings.preferredNode;
    showTopToast(context, '测速完成，当前节点：${node.isEmpty ? '保持原始' : node}');
  }

  @override
  Widget build(BuildContext context) {
    final settings = _controller.settings;
    return Scaffold(
      backgroundColor: Colors.black,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const Text('播放节点'),
        foregroundColor: Colors.white,
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          AmbientBackdrop(controller: _controller, blur: 34),
          const ColoredBox(color: Color(0x99000000)),
          SafeArea(
            child: ListenableBuilder(
              listenable: Listenable.merge([_controller, settings]),
              builder: (context, _) {
                final s = settings;
                return ListView(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
                  children: [
                    Text(
                      '当前节点：${s.preferredNode.isEmpty ? '未测速（使用视频原始节点）' : s.preferredNode}',
                      style: const TextStyle(color: Colors.white70, fontSize: 13),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          onPressed: _testing ? null : _runTest,
                          icon: _testing
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2, color: Colors.white),
                                )
                              : const Icon(Icons.speed_rounded, size: 16),
                          label: Text(_testing ? '测速中…' : '节点测速'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => _controller.setAutoNodePreferred(),
                          icon: const Icon(Icons.star_rounded, size: 16),
                          label: const Text('自动优选（推荐）'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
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
                          await s.setNodeAutoSelect(false);
                        }
                      },
                    ),
                    const Divider(height: 20, color: Colors.white12),
                    Text('测速结果（点击选择节点）',
                        style: TextStyle(color: Colors.white60, fontSize: 12)),
                    const SizedBox(height: 8),
                    if (s.nodeResults.isEmpty)
                      const Text('还没有测速结果，点上面「节点测速」试一次。',
                          style: TextStyle(color: Colors.white38, fontSize: 12))
                    else
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          ChoiceChip(
                            label: const Text('自动优选',
                                style: TextStyle(fontSize: 11)),
                            selected: s.nodeAutoSelect,
                            onSelected: (_) => _controller.setAutoNodePreferred(),
                          ),
                          for (final e in s.nodeResults.take(16))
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
                    const SizedBox(height: 10),
                    const Text(
                      '测速方式：用当前视频真实播放地址（含多个 CDN 节点）实际下载一小段，按可用优先、耗时从短到长排序。自动优选会用最快可用节点；也可以手动点选某个节点，当前视频会按新节点重载并保持进度。',
                      style: TextStyle(color: Colors.white54, fontSize: 12, height: 1.5),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
