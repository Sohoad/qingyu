import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../douyin/emoji_catalog.dart';

/// 带抖音表情的文本：`[赞]` 渲染成抖音表情贴纸图片，拉不到表情表或图片失败时
/// 退回系统 Emoji 字符；不认识的 `[xxx]` 原样显示。
class EmojiText extends StatefulWidget {
  const EmojiText(
    this.text, {
    super.key,
    this.style,
    this.maxLines,
    this.overflow,
    this.textAlign,
  });

  final String text;
  final TextStyle? style;
  final int? maxLines;
  final TextOverflow? overflow;
  final TextAlign? textAlign;

  @override
  State<EmojiText> createState() => _EmojiTextState();
}

class _EmojiTextState extends State<EmojiText> {
  @override
  void initState() {
    super.initState();
    EmojiCatalog.instance.ensureLoaded();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: EmojiCatalog.instance,
      builder: (context, _) {
        final base = DefaultTextStyle.of(context).style.merge(widget.style);
        final size = base.fontSize ?? 14;
        final tokens = splitEmojiTokens(widget.text);
        final spans = <InlineSpan>[];
        for (final t in tokens) {
          if (!t.isEmoji) {
            spans.add(TextSpan(text: t.value));
            continue;
          }
          final url = EmojiCatalog.instance.stickerUrl(t.value);
          if (url == null) {
            spans.add(TextSpan(text: emojiFallbackChar(t.value)));
            continue;
          }
          spans.add(WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 1),
              child: _EmojiSticker(
                name: t.value,
                url: url,
                size: size + 4,
                style: base,
              ),
            ),
          ));
        }
        return RichText(
          text: TextSpan(style: base, children: spans),
          maxLines: widget.maxLines,
          overflow: widget.overflow ?? TextOverflow.clip,
          textAlign: widget.textAlign ?? TextAlign.start,
        );
      },
    );
  }
}

/// 单个表情贴纸：内存缓存图片，失败时回退系统 Emoji 字符。
class _EmojiSticker extends StatelessWidget {
  const _EmojiSticker({
    required this.name,
    required this.url,
    required this.size,
    required this.style,
  });

  final String name;
  final String url;
  final double size;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List?>(
      future: loadEmojiImage(url),
      builder: (context, snap) {
        final bytes = snap.data;
        if (bytes != null && bytes.isNotEmpty) {
          return Image.memory(
            bytes,
            width: size,
            height: size,
            fit: BoxFit.contain,
            gaplessPlayback: true,
          );
        }
        if (snap.connectionState != ConnectionState.done) {
          return SizedBox(width: size, height: size);
        }
        return Text(emojiFallbackChar(name), style: style);
      },
    );
  }
}
