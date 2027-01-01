import 'package:material_ui/material_ui.dart';

import '../feed/feed_controller.dart';
import '../feed/feed_item.dart';

/// 播放历史：记录播过的视频；点一条会先用详情接口拿新鲜播放地址再播。
/// 最多保留 200 条、超过 14 天的自动清掉；也可以在这里手动清空。
class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key, required this.controller});

  final FeedController controller;

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  bool _busy = false;

  Future<void> _play(FeedItem item) async {
    if (_busy) return;
    setState(() => _busy = true);
    final error = await widget.controller.playFromHistory(item);
    if (!mounted) return;
    setState(() => _busy = false);
    if (error != null) {
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(SnackBar(
          content: Text(error),
          behavior: SnackBarBehavior.floating,
        ));
      return;
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF101114),
      appBar: AppBar(
        backgroundColor: const Color(0xFF101114),
        foregroundColor: Colors.white,
        title: const Text('播放历史'),
        actions: [
          IconButton(
            tooltip: '清空历史',
            onPressed: () async {
              await widget.controller.settings.clearHistory();
            },
            icon: const Icon(Icons.delete_sweep_rounded),
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: widget.controller.settings,
        builder: (context, _) {
          final items = widget.controller.settings.history;
          if (items.isEmpty) {
            return const Center(
              child: Text('还没有播放记录',
                  style: TextStyle(color: Colors.white38, fontSize: 13)),
            );
          }
          return ListView.separated(
            itemCount: items.length,
            separatorBuilder: (_, _) =>
                const Divider(height: 1, color: Colors.white12),
            itemBuilder: (context, index) {
              final item = items[index];
              final hasAvatar = item.avatarUrl.isNotEmpty;
              return ListTile(
                leading: CircleAvatar(
                  radius: 20,
                  backgroundColor: item.accent,
                  backgroundImage:
                      hasAvatar ? NetworkImage(item.avatarUrl) : null,
                  child: hasAvatar
                      ? null
                      : Text(
                          item.author.isEmpty
                              ? '?'
                              : item.author.characters.first,
                          style: const TextStyle(color: Colors.white),
                        ),
                ),
                title: Text(
                  item.author,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 14),
                ),
                subtitle: Text(
                  item.caption,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white54, fontSize: 12),
                ),
                trailing: const Icon(Icons.play_circle_outline_rounded,
                    color: Colors.white54),
                onTap: () => _play(item),
              );
            },
          );
        },
      ),
    );
  }
}
