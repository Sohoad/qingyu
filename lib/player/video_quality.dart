/// 全局视频清晰度。
enum VideoQuality {
  auto('auto', '自动', '自动选择最高可用清晰度'),
  p1080('1080p', '1080P', '优先 1080P 档'),
  p720('720p', '720P', '优先 720P 档'),
  p540('540p', '540P', '优先 540P 档');

  const VideoQuality(this.id, this.label, this.description);

  final String id;
  final String label;
  final String description;

  static VideoQuality fromId(String? id) {
    for (final q in VideoQuality.values) {
      if (q.id == id) return q;
    }
    return VideoQuality.auto;
  }
}
