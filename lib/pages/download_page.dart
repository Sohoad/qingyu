import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../download/download_api.dart';
import '../feed/feed_item.dart';
import '../widgets/top_toast.dart';

/// 下载子页：列出当前视频的全部清晰度/码率/帧率、音频、图集图片；
/// 图集提供可左右滑动的预览与选择/全选；点击下载后由原生前台服务写入 系统Download/QingYu。
class DownloadPage extends StatefulWidget {
  const DownloadPage({super.key, required this.item});

  final FeedItem item;

  @override
  State<DownloadPage> createState() => _DownloadPageState();
}

class _DownloadPageState extends State<DownloadPage> {
  late List<VideoVariant> _qualityList;
  int _qualityIndex = 0;
  bool _includeAudio = true;
  final Set<int> _selectedImages = <int>{};
  final PageController _imgPc = PageController();
  int _imgPage = 0;

  bool _downloading = false;
  String _taskId = '';
  final List<String> _itemLabels = <String>[];
  final Map<int, double> _progress = <int, double>{};
  final Set<int> _itemDone = <int>{};
  final Set<int> _itemFailed = <int>{};
  int _completed = 0;
  int _failed = 0;
  int _count = 0;
  double _overall = 0;
  StreamSubscription<Map<String, dynamic>>? _sub;

  List<FeedImage> get _gallery => widget.item.galleryImages;
  bool get _isGallery => widget.item.isGallery;

  @override
  void initState() {
    super.initState();
    final list = <VideoVariant>[...widget.item.variants];
    // 按 像素数*码率 降序；同 URL 去重
    final seen = <String>{};
    list.removeWhere((v) => v.url.isEmpty || !seen.add(v.url));
    list.sort((a, b) {
      final ap = a.width * a.height;
      final bp = b.width * b.height;
      final c = bp.compareTo(ap);
      if (c != 0) return c;
      return b.bitrate.compareTo(a.bitrate);
    });
    if (list.isEmpty && !_isGallery) {
      final url = widget.item.bestQualityUrl.isNotEmpty
          ? widget.item.bestQualityUrl
          : widget.item.defaultUrl;
      if (url.isNotEmpty) {
        list.add(VideoVariant(
          url: url,
          width: widget.item.width,
          height: widget.item.height,
        ));
      }
    }
    _qualityList = list;
    for (var i = 0; i < _gallery.length; i++) {
      _selectedImages.add(i);
    }
    _sub = DownloadApi.events.listen(_onEvent);
  }

  @override
  void dispose() {
    _sub?.cancel();
    _imgPc.dispose();
    super.dispose();
  }

  void _onEvent(Map<String, dynamic> e) {
    if (_taskId.isEmpty || e['taskId'] != _taskId) return;
    final type = '${e['type'] ?? ''}';
    if (!mounted) return;
    setState(() {
      if (type == 'start') {
        _count = (e['count'] as num?)?.toInt() ?? _count;
      } else if (type == 'progress') {
        final idx = (e['index'] as num?)?.toInt() ?? 0;
        final pct = (e['pct'] as num?)?.toDouble() ?? 0;
        _progress[idx] = (pct / 100).clamp(0, 1);
        _completed = (e['completed'] as num?)?.toInt() ?? _completed;
        _failed = (e['failed'] as num?)?.toInt() ?? _failed;
        _count = (e['count'] as num?)?.toInt() ?? _count;
        _overall = _count > 0
            ? ((_completed + _failed + (_progress[idx] ?? 0)) / _count).clamp(0, 1)
            : 0;
      } else if (type == 'item') {
        final idx = (e['index'] as num?)?.toInt() ?? 0;
        final st = '${e['state'] ?? ''}';
        if (st == 'done') {
          _progress[idx] = 1;
          _itemDone.add(idx);
        } else if (st == 'failed') {
          _itemFailed.add(idx);
          _progress[idx] = 0;
          _itemDone.remove(idx);
        }
        _completed = (e['completed'] as num?)?.toInt() ?? _completed;
        _failed = (e['failed'] as num?)?.toInt() ?? _failed;
        _count = (e['count'] as num?)?.toInt() ?? _count;
        _overall = _count > 0 ? ((_completed + _failed) / _count).clamp(0, 1) : _overall;
      } else if (type == 'done') {
        _downloading = false;
        _completed = (e['completed'] as num?)?.toInt() ?? _completed;
        _failed = (e['failed'] as num?)?.toInt() ?? _failed;
        _count = (e['count'] as num?)?.toInt() ?? _count;
        _overall = _count > 0 ? ((_completed + _failed) / _count).clamp(0, 1) : 1;
      }
    });
    if (type == 'done') {
      final fail = (e['failed'] as num?)?.toInt() ?? 0;
      final done = (e['completed'] as num?)?.toInt() ?? 0;
      showTopToast(context, fail == 0 ? '下载完成（$done 个文件）' : '下载完成 $done 个，失败 $fail 个');
    }
  }

  String _two(int v) => v.toString().padLeft(2, '0');

  String _fmtPub(int seconds) {
    if (seconds <= 0) return '0';
    final d = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
    return '${d.year}${_two(d.month)}${_two(d.day)}${_two(d.hour)}${_two(d.minute)}';
  }

  /// 用户名（uid）+ 文案截取 + 发布时间 + 下载时间毫秒 + index，整体控制编码后长度。
  String _fileName(String slug, int nowMs, int index, String ext) {
    var base = '${slug}_${nowMs}_$index';
    var name = '$base.$ext';
    // 文件名（UTF-8）超过 180 字节就从文案尾部开始截，绝不超过 255。
    while (utf8.encode(name).length > 180 && base.length > 20) {
      base = base.substring(0, base.length - 1);
      name = '$base.$ext';
    }
    return name;
  }

  String _slug() {
    final it = widget.item;
    final uidRaw = it.authorId.isNotEmpty ? it.authorId : (it.secUid.isNotEmpty ? it.secUid : 'uid');
    final uid = uidRaw.replaceAll(RegExp(r'[^0-9A-Za-z_-]'), '');
    var cap = it.caption
        .replaceAll(RegExp(r'[\\/:*?"<>|\r\n\t]'), '')
        .replaceAll('#', '')
        .replaceAll('@', '')
        .replaceAll(RegExp(r'\s+'), '');
    if (cap.length > 12) cap = cap.substring(0, 12);
    return '${uid.isEmpty ? 'uid' : uid}_${cap}_${_fmtPub(it.createTime)}';
  }

  String _extOf(String url, String fallback) {
    try {
      final u = Uri.parse(url);
      final segs = u.pathSegments.where((s) => s.isNotEmpty).toList();
      if (segs.isNotEmpty) {
        final seg = segs.last;
        final dot = seg.lastIndexOf('.');
        if (dot >= 0 && dot < seg.length - 1) {
          final e = seg.substring(dot + 1).toLowerCase();
          if (RegExp(r'^[a-z0-9]{2,5}$').hasMatch(e)) return e;
        }
      }
    } catch (_) {}
    return fallback;
  }

  String _imageMime(String url) {
    final e = _extOf(url, 'jpg');
    switch (e) {
      case 'png':
        return 'image/png';
      case 'webp':
        return 'image/webp';
      case 'gif':
        return 'image/gif';
      case 'heic':
        return 'image/heic';
      case 'avif':
        return 'image/avif';
      default:
        return 'image/jpeg';
    }
  }

  Future<void> _startDownload() async {
    if (_downloading) return;
    final items = <DownloadTaskItem>[];
    final labels = <String>[];
    final now = DateTime.now().millisecondsSinceEpoch;
    final slug = _slug();
    var idx = 0;
    if (_qualityList.isNotEmpty) {
      final v = _qualityList[_qualityIndex];
      final ext = _extOf(v.url, 'mp4');
      items.add(DownloadTaskItem(
        url: v.url,
        name: _fileName(slug, now, idx, ext),
        subdir: 'video',
        mime: ext == 'mp4' ? 'video/mp4' : 'video/$ext',
      ));
      labels.add('视频 ${v.resolutionLabel}');
      idx++;
    }
    if (_includeAudio && widget.item.musicUrl.isNotEmpty) {
      final ext = _extOf(widget.item.musicUrl, 'mp3');
      items.add(DownloadTaskItem(
        url: widget.item.musicUrl,
        name: _fileName(slug, now, idx, ext),
        subdir: 'audio',
        mime: ext == 'mp3' ? 'audio/mpeg' : 'audio/$ext',
      ));
      labels.add('音频');
      idx++;
    }
    if (_isGallery) {
      final sel = _selectedImages.toList()..sort();
      for (final i in sel) {
        final img = _gallery[i];
        final ext = _extOf(img.url, 'jpg');
        items.add(DownloadTaskItem(
          url: img.url,
          name: _fileName(slug, now, idx, ext),
          subdir: 'image',
          mime: _imageMime(img.url),
        ));
        labels.add('图片 ${i + 1}');
        idx++;
      }
    }
    if (items.isEmpty) {
      showTopToast(context, '没有可下载的内容');
      return;
    }
    var granted = await DownloadApi.notificationPermission();
    if (!granted) {
      granted = await DownloadApi.requestNotificationPermission();
    }
    if (!mounted) return;
    if (!granted) {
      showTopToast(context, '未授予通知权限，后台下载进度将无法在通知栏显示');
    }
    final taskId = 'dl${DateTime.now().microsecondsSinceEpoch}';
    setState(() {
      _downloading = true;
      _taskId = taskId;
      _itemLabels
        ..clear()
        ..addAll(labels);
      _progress.clear();
      _itemDone.clear();
      _itemFailed.clear();
      _completed = 0;
      _failed = 0;
      _count = items.length;
      _overall = 0;
    });
    final ok = await DownloadApi.enqueue(
      items,
      title: '轻遇下载 · ${widget.item.author}',
      taskId: taskId,
    );
    if (ok == null) {
      if (!mounted) return;
      setState(() => _downloading = false);
      showTopToast(context, '启动下载失败');
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    return Scaffold(
      backgroundColor: const Color(0xFF101114),
      appBar: AppBar(
        backgroundColor: const Color(0xFF101114),
        title: const Text('下载'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          _headCard(item),
          if (_qualityList.isNotEmpty) ...[
            _title('视频清晰度（共 ${_qualityList.length} 档）'),
            for (var i = 0; i < _qualityList.length; i++) _qualityTile(i),
          ],
          if (item.musicUrl.isNotEmpty) ...[
            const SizedBox(height: 10),
            _title('音频'),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFF1A1D26),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  const Icon(Icons.music_note_rounded,
                      color: Color(0xFFFF2C55), size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.music.isEmpty ? '背景音乐' : item.music,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white, fontSize: 13),
                        ),
                        if (item.musicAuthor.isNotEmpty)
                          Text(
                            item.musicAuthor,
                            style: const TextStyle(
                                color: Colors.white54, fontSize: 11),
                          ),
                      ],
                    ),
                  ),
                  Switch(
                    value: _includeAudio,
                    onChanged: (v) => setState(() => _includeAudio = v),
                  ),
                ],
              ),
            ),
          ],
          if (_isGallery) ...[
            const SizedBox(height: 10),
            _title('图集图片（已选 ${_selectedImages.length}/${_gallery.length}）'),
            _galleryPreviewCard(),
            const SizedBox(height: 10),
            _gallerySelector(),
          ],
          const SizedBox(height: 18),
          if (_downloading || _overall > 0 || _itemDone.isNotEmpty)
            _progressCard(),
          const SizedBox(height: 10),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFFF2C55),
              minimumSize: const Size.fromHeight(46),
            ),
            onPressed: _downloading ? null : _startDownload,
            icon: Icon(_downloading
                ? Icons.downloading_rounded
                : Icons.download_rounded),
            label: Text(_downloading
                ? '下载中… $_completed/$_count'
                : '下载所选（${_qualityList.isNotEmpty ? 1 : 0}${_includeAudio && item.musicUrl.isNotEmpty ? ' + 1' : ''}${_isGallery ? ' + ${_selectedImages.length}' : ''} 个文件）'),
          ),
          const SizedBox(height: 8),
          const Text(
            '保存位置：系统「下载」目录 / QingYu/{video, audio, image}；文件名 = 用户id_文案_发布时间_下载毫秒_index。后台下载会在通知栏显示进度，完成后点击通知可用系统应用选择器打开。',
            style: TextStyle(color: Colors.white38, fontSize: 11, height: 1.5),
          ),
        ],
      ),
    );
  }

  Widget _title(String text) => Padding(
        padding: const EdgeInsets.only(top: 14, bottom: 6),
        child: Text(text,
            style: const TextStyle(
                color: Colors.white60,
                fontSize: 12,
                fontWeight: FontWeight.w600)),
      );

  Widget _headCard(FeedItem item) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF1A1D26),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.author,
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                Text(
                  item.caption.isEmpty ? '（无文案）' : item.caption,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white54, fontSize: 12),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            _isGallery ? '图集 ${_gallery.length} 图' : '视频',
            style: const TextStyle(color: Color(0xFFFF6B85), fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget _qualityTile(int i) {
    final v = _qualityList[i];
    final selected = _qualityIndex == i;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() => _qualityIndex = i),
      child: Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: const Color(0xFF1A1D26),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? const Color(0xFFFF2C55) : Colors.transparent,
            width: 1.4,
          ),
        ),
        child: Row(
          children: [
            Icon(
              selected
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_off_rounded,
              color: selected ? const Color(0xFFFF2C55) : Colors.white38,
              size: 20,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    v.resolutionLabel,
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      if (v.bitrateLabel.isNotEmpty) v.bitrateLabel,
                      if (v.fps > 0) '${v.fps} fps',
                      if (v.codec.isNotEmpty) v.codec.toUpperCase(),
                      if (v.isH265) 'H.265' else 'H.264',
                    ].join(' · '),
                    style: const TextStyle(color: Colors.white54, fontSize: 11),
                  ),
                ],
              ),
            ),
            if (v.dataSize > 0)
              Text(
                _fmtSize(v.dataSize),
                style: const TextStyle(color: Colors.white38, fontSize: 11),
              ),
          ],
        ),
      ),
    );
  }

  String _fmtSize(int bytes) {
    if (bytes <= 0) return '';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }

  Widget _galleryPreviewCard() {
    final imgs = _gallery;
    final cur = _imgPage.clamp(0, imgs.length - 1);
    final curImgs = imgs[cur];
    return Column(
      children: [
        AspectRatio(
          aspectRatio: 1.0,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Stack(
              fit: StackFit.expand,
              children: [
                PageView.builder(
                  controller: _imgPc,
                  itemCount: imgs.length,
                  onPageChanged: (i) => setState(() => _imgPage = i),
                  itemBuilder: (context, i) {
                    final img = imgs[i];
                    final sel = _selectedImages.contains(i);
                    return Stack(
                      fit: StackFit.expand,
                      children: [
                        ColoredBox(color: const Color(0xFF0C0D11)),
                        Image.network(
                          img.url,
                          fit: BoxFit.contain,
                          headers: const {
                            'Referer': 'https://www.douyin.com/',
                            'User-Agent':
                                'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/155.0.0.0 Safari/537.36',
                          },
                          errorBuilder: (_, _, _) => const Center(
                            child: Icon(Icons.broken_image_outlined,
                                color: Colors.white24, size: 36),
                          ),
                        ),
                        if (!sel)
                          const ColoredBox(color: Color(0x66000000)),
                        if (sel)
                          const Positioned(
                            left: 8,
                            top: 8,
                            child: Icon(Icons.check_circle_rounded,
                                color: Color(0xFFFF2C55), size: 22),
                          ),
                      ],
                    );
                  },
                ),
                Positioned(
                  right: 6,
                  top: 6,
                  child: Row(
                    children: [
                      _previewAction(
                        _selectedImages.contains(cur)
                            ? Icons.check_box_rounded
                            : Icons.check_box_outline_blank_rounded,
                        '选择',
                        () {
                          setState(() {
                            if (!_selectedImages.add(cur)) {
                              _selectedImages.remove(cur);
                            }
                          });
                        },
                      ),
                      const SizedBox(width: 6),
                      _previewAction(
                        _selectedImages.length == imgs.length
                            ? Icons.deselect_rounded
                            : Icons.select_all_rounded,
                        _selectedImages.length == imgs.length ? '全不选' : '全选',
                        () {
                          setState(() {
                            if (_selectedImages.length == imgs.length) {
                              _selectedImages.clear();
                            } else {
                              _selectedImages
                                ..clear()
                                ..addAll(List.generate(imgs.length, (i) => i));
                            }
                          });
                        },
                      ),
                    ],
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 8,
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 3),
                      decoration: BoxDecoration(
                        color: Colors.black54,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        '${cur + 1}/${imgs.length}',
                        style: const TextStyle(
                            color: Colors.white, fontSize: 12),
                      ),
                    ),
                  ),
                ),
                if (curImgs.isLive)
                  const Positioned(
                    left: 8,
                    top: 8,
                    child: Text('实况',
                        style: TextStyle(color: Colors.white70, fontSize: 11)),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
        const Text('左右滑动选择要下载的图片',
            style: TextStyle(color: Colors.white38, fontSize: 11)),
      ],
    );
  }

  Widget _previewAction(IconData icon, String label, VoidCallback onTap) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: Colors.black54,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: Colors.white, size: 16),
            const SizedBox(width: 3),
            Text(label,
                style: const TextStyle(color: Colors.white, fontSize: 11)),
          ],
        ),
      ),
    );
  }

  Widget _gallerySelector() {
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (var i = 0; i < _gallery.length; i++)
          GestureDetector(
            onTap: () {
              setState(() {
                if (!_selectedImages.add(i)) _selectedImages.remove(i);
              });
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: _selectedImages.contains(i)
                    ? const Color(0x33FF2C55)
                    : const Color(0xFF1A1D26),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: _selectedImages.contains(i)
                      ? const Color(0xFFFF2C55)
                      : Colors.white12,
                ),
              ),
              child: Text(
                '${i + 1}',
                style: TextStyle(
                  color: _selectedImages.contains(i)
                      ? const Color(0xFFFF6B85)
                      : Colors.white60,
                  fontSize: 12,
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _progressCard() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF1A1D26),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                _downloading ? '正在下载' : (_failed > 0 ? '部分失败' : '下载完成'),
                style: const TextStyle(
                    color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              Text(
                '${(_overall * 100).round()}%',
                style: const TextStyle(
                    color: Color(0xFFFF6B85),
                    fontSize: 14,
                    fontWeight: FontWeight.w700),
              ),
            ],
          ),
          const SizedBox(height: 8),
          _GlowProgressBar(value: _overall, active: _downloading),
          const SizedBox(height: 10),
          for (var i = 0; i < _itemLabels.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  SizedBox(
                    width: 18,
                    height: 18,
                    child: _itemDone.contains(i)
                        ? const Icon(Icons.check_circle_rounded,
                            color: Color(0xFF6BE39A), size: 18)
                        : _itemFailed.contains(i)
                            ? const Icon(Icons.error_rounded,
                                color: Color(0xFFFF6B6B), size: 18)
                            : const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _itemLabels[i],
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: Colors.white70, fontSize: 12),
                    ),
                  ),
                  Text(
                    _itemFailed.contains(i)
                        ? '失败'
                        : '${((_progress[i] ?? 0) * 100).round()}%',
                    style: const TextStyle(color: Colors.white54, fontSize: 11),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// 炫酷渐变进度条：流动高光 + 光晕（Material 3 风格）。
class _GlowProgressBar extends StatefulWidget {
  const _GlowProgressBar({required this.value, required this.active});

  final double value;
  final bool active;

  @override
  State<_GlowProgressBar> createState() => _GlowProgressBarState();
}

class _GlowProgressBarState extends State<_GlowProgressBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.value.clamp(0.0, 1.0);
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: SizedBox(
        height: 10,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final w = constraints.maxWidth;
            return Stack(
              children: [
                const Positioned.fill(
                  child: ColoredBox(color: Color(0xFF262B38)),
                ),
                AnimatedContainer(
                  duration: const Duration(milliseconds: 260),
                  curve: Curves.easeOutCubic,
                  width: w * v,
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        Color(0xFF7C4DFF),
                        Color(0xFFFF2C55),
                        Color(0xFFFFA24C),
                      ],
                    ),
                  ),
                ),
                if (widget.active)
                  Positioned.fill(
                    child: AnimatedBuilder(
                      animation: _ctrl,
                      builder: (context, _) {
                        final t = _ctrl.value;
                        return IgnorePointer(
                          child: FractionallySizedBox(
                            alignment: Alignment(-1 + t * 2, 0),
                            widthFactor: 0.35,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  colors: [
                                    Colors.white.withAlpha(0),
                                    Colors.white.withAlpha(90),
                                    Colors.white.withAlpha(0),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}