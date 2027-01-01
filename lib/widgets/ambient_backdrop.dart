import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../feed/feed_controller.dart';

/// 视频氛围背景：把当前视频纹理放大铺满 + 高斯模糊 + 压暗。
/// 给评论区/设置/高级设置等面板当背景用（Android 上 BackdropFilter 采不到
/// 外部纹理，所以直接复用同一路视频纹理自己模糊，保证能“采样视频氛围”）。
class AmbientBackdrop extends StatelessWidget {
  const AmbientBackdrop({
    super.key,
    required this.controller,
    this.blur = 30,
    this.alignment = Alignment.center,
  });

  final FeedController controller;
  final double blur;

  /// 采样视频的哪一块：底部面板用 bottomCenter（采样视频底边），全屏用 center。
  final Alignment alignment;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final textureId = controller.textureIdFor(controller.index);
        if (textureId == null) {
          return const ColoredBox(color: Color(0xFF14161C));
        }
        final aspect = controller.aspectFor(controller.index);
        return ClipRect(
          child: Stack(
            fit: StackFit.expand,
            children: [
              ImageFiltered(
                imageFilter: ui.ImageFilter.blur(
                    sigmaX: blur, sigmaY: blur, tileMode: ui.TileMode.clamp),
                // 放大 1.3 倍再模糊：模糊边缘落在面板外被裁剪，四周不会因为取样不足变透明。
                child: Transform.scale(
                  scale: 1.3,
                  child: FittedBox(
                  fit: BoxFit.cover,
                  alignment: alignment,
                    child: SizedBox(
                      width: aspect,
                      height: 1,
                      child: Texture(textureId: textureId),
                    ),
                  ),
                ),
              ),
              const ColoredBox(color: Color(0x66000000)),
            ],
          ),
        );
      },
    );
  }
}
