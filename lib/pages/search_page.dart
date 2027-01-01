import 'package:material_ui/material_ui.dart';

import '../feed/feed_item.dart';

/// 搜索页：输入关键词过滤演示数据；点结果返回其在 Feed 里的下标。
class SearchPage extends StatefulWidget {
  const SearchPage({super.key, required this.items});

  final List<FeedItem> items;

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  String _query = '';

  static const List<String> _hot = <String>[
    '海洋',
    '动画',
    'Sintel',
    '治愈',
    '演示',
  ];

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  List<int> _matchedIndexes() {
    final q = _query.toLowerCase();
    final result = <int>[];
    for (var i = 0; i < widget.items.length; i++) {
      final item = widget.items[i];
      final haystack =
          '${item.author} ${item.caption} ${item.music} ${item.id}'.toLowerCase();
      if (haystack.contains(q)) result.add(i);
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final matched = _matchedIndexes();
    return Scaffold(
      backgroundColor: const Color(0xFF101114),
      appBar: AppBar(
        backgroundColor: const Color(0xFF101114),
        leading: IconButton(
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(Icons.arrow_back_rounded),
        ),
        titleSpacing: 0,
        title: Container(
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: const Color(0xFF1E2128),
            borderRadius: BorderRadius.circular(19),
          ),
          child: Row(
            children: [
              const Icon(Icons.search_rounded, color: Colors.white38, size: 20),
              const SizedBox(width: 6),
              Expanded(
                child: TextField(
                  controller: _controller,
                  focusNode: _focusNode,
                  autofocus: true,
                  style: const TextStyle(color: Colors.white, fontSize: 14),
                  cursorColor: Colors.white70,
                  decoration: const InputDecoration(
                    isCollapsed: true,
                    border: InputBorder.none,
                    hintText: '搜索作者 / 文案',
                    hintStyle: TextStyle(color: Colors.white38, fontSize: 14),
                  ),
                  onChanged: (value) =>
                      setState(() => _query = value.trim()),
                ),
              ),
              if (_query.isNotEmpty)
                GestureDetector(
                  onTap: () {
                    _controller.clear();
                    setState(() => _query = '');
                  },
                  child: const Icon(Icons.close_rounded,
                      color: Colors.white38, size: 18),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
        ],
      ),
      body: _query.isEmpty ? _buildHot() : _buildResults(matched),
    );
  }

  Widget _buildHot() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        const Text(
          '热门搜索',
          style: TextStyle(
            color: Colors.white,
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final word in _hot)
              ActionChip(
                label: Text(word),
                onPressed: () {
                  _controller.text = word;
                  setState(() => _query = word);
                },
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildResults(List<int> matched) {
    if (matched.isEmpty) {
      return const Center(
        child: Text(
          '没有找到相关内容',
          style: TextStyle(color: Colors.white38),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: matched.length,
      separatorBuilder: (_, _) =>
          const Divider(height: 1, color: Colors.white10),
      itemBuilder: (context, i) {
        final index = matched[i];
        final item = widget.items[index];
        return ListTile(
          leading: Container(
            width: 44,
            height: 60,
            decoration: BoxDecoration(
              color: item.accent,
              borderRadius: BorderRadius.circular(6),
            ),
            child: const Icon(Icons.play_arrow_rounded, color: Colors.white),
          ),
          title: Text(
            item.caption,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white, fontSize: 14),
          ),
          subtitle: Text(
            item.author,
            style: const TextStyle(color: Colors.white54, fontSize: 12),
          ),
          onTap: () => Navigator.of(context).pop(index),
        );
      },
    );
  }
}
