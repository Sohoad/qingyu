import 'package:flutter_test/flutter_test.dart';
import 'package:qingyu/player/video_scale_mode.dart';

void main() {
  test('VideoScaleMode fallback / legacy migration', () {
    // 旧版 crop 已移除，读回来走默认「补全适应」。
    expect(VideoScaleMode.fromId('crop'), VideoScaleMode.ambient);
    expect(VideoScaleMode.fromId('unknown'), VideoScaleMode.ambient);
    expect(VideoScaleMode.fromId('fit'), VideoScaleMode.fit);
    expect(VideoScaleMode.fromId('fill'), VideoScaleMode.fill);
  });
}
