/// 画面显示方式（默认补全适应：上下用视频画面模糊铺底）。
enum VideoScaleMode {
  ambient('ambient', '补全适应', '上下用同一画面模糊铺底，完整显示视频（类似抖音的氛围背景）'),
  fit('fit', '适应屏幕', '完整显示视频，上下/左右留黑边'),
  fill('fill', '拉伸铺满', '不裁剪，直接拉伸到全屏（会变形）');

  const VideoScaleMode(this.id, this.label, this.description);

  final String id;
  final String label;
  final String description;

  static VideoScaleMode fromId(String? id) {
    // 旧版「裁剪至全屏」(crop) 已移除，读取到就走默认补全适应。
    for (final mode in VideoScaleMode.values) {
      if (mode.id == id) return mode;
    }
    return VideoScaleMode.ambient;
  }
}
