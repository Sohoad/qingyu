import 'feed_item.dart';

/// 视频内容分类：用于顶栏自动分类 tab、按分类拉取过滤、以及设置里隐藏不需要的 tab。
class VideoCategory {
  const VideoCategory({required this.id, required this.label, required this.keywords});

  final String id;
  final String label;
  final List<String> keywords;
}

class VideoCategories {
  VideoCategories._();

  /// 自动判断用的分类表（顺序即顶栏默认顺序）。
  static const List<VideoCategory> all = <VideoCategory>[
    VideoCategory(id: 'beauty', label: '美女', keywords: ['美女', '小姐姐', '颜值', '性感', '御姐', '甜妹', '纯欲', '女神', '街拍', '写真', '模特', '丝袜', '美腿', '大长腿', '身材', '仙女', '甜美', '公主', 'plmm', '高颜值', '氛围感', '自拍', '女生', '女孩', '好看']),
    VideoCategory(id: 'fashion', label: '穿搭', keywords: ['穿搭', '搭配', 'ootd', '衣服', '外套', '裙子', '裤子', '鞋子', '包包', '配饰', '时尚', '潮流', '显瘦', '显高', '单品', '羽绒服', '大衣', '靴子', '衣柜']),
    VideoCategory(id: 'science', label: '科普', keywords: ['科普', '冷知识', '为什么', '原理', '实验', '物理', '化学', '生物', '天文', '宇宙', '地理', '历史', '揭秘', '真相', '科学', '医学', '涨知识', '讲解', '博物']),
    VideoCategory(id: 'food', label: '美食', keywords: ['美食', '好吃', '做饭', '菜谱', '探店', '吃播', '味道', '口感', '餐厅', '火锅', '烧烤', '烘焙', '甜品', '奶茶', '零食', '下饭', '厨房', '厨艺', '食欲', '烹饪']),
    VideoCategory(id: 'game', label: '游戏', keywords: ['游戏', '攻略', '上分', '手游', '端游', '主机', 'steam', '王者', '原神', '和平精英', '我的世界', '玩家', '通关', '副本', 'boss', '电竞', '实况', '抽卡']),
    VideoCategory(id: 'movie', label: '影视', keywords: ['电影', '影视', '电视剧', '解说', '剧集', '影评', '大片', '导演', '演员', '剧情', '悬疑', '动作片', '港片', '美剧', '韩剧', '预告', '片段', '高分电影']),
    VideoCategory(id: 'music', label: '音乐', keywords: ['音乐', '歌曲', '翻唱', '原创', '乐器', '吉他', '钢琴', '旋律', '唱歌', '歌手', '单曲', '听歌', '演奏', '编曲', '说唱', '民谣', '演唱会', '声乐']),
    VideoCategory(id: 'dance', label: '舞蹈', keywords: ['舞蹈', '跳舞', '街舞', '翻跳', '韩舞', '编舞', '手势舞', '古典舞', '爵士舞', '芭蕾', '舞姿']),
    VideoCategory(id: 'pet', label: '萌宠', keywords: ['萌宠', '猫咪', '狗狗', '宠物', '铲屎官', '喵', '汪', '小动物', '猫猫', '狗子', '毛孩子']),
    VideoCategory(id: 'travel', label: '旅行', keywords: ['旅行', '旅游', '景点', '打卡', '风景', '自驾', '民宿', '酒店', '露营', '徒步', '海边', '出游', '假期', '攻略', 'citywalk']),
    VideoCategory(id: 'car', label: '汽车', keywords: ['汽车', '试驾', '提车', '新能源', '电动车', '跑车', '改装', '轮胎', '机油', '驾驶', '车主', '车型', '马力', 'suv', '充电']),
    VideoCategory(id: 'fitness', label: '健身', keywords: ['健身', '锻炼', '运动', '减脂', '增肌', '腹肌', '马甲线', '瑜伽', '跑步', '塑形', '训练', '肌肉', '拉伸', '体态', '练背']),
    VideoCategory(id: 'funny', label: '搞笑', keywords: ['搞笑', '沙雕', '段子', '喜剧', '整活', '笑死', '哈哈哈', '爆笑', '幽默', '名场面', '吐槽', '逗比']),
    VideoCategory(id: 'tech', label: '科技', keywords: ['科技', '手机', '电脑', '数码', '芯片', '评测', '开箱', '编程', '代码', 'ai', '人工智能', '大模型', '互联网', '软件', '硬件', '显卡', '苹果', '华为', '小米', '发布会']),
    VideoCategory(id: 'anime', label: '二次元', keywords: ['二次元', '动漫', '动画', '番剧', '漫画', 'cos', '手办', '火影', '海贼', '柯南', '奥特曼', '特摄', '虚拟主播', 'vtuber', '漫展']),
    VideoCategory(id: 'emotion', label: '情感', keywords: ['情感', '恋爱', '爱情', '分手', '婚姻', '男朋友', '女朋友', '情侣', '治愈', '心事', '人生', '感悟', '共鸣', '成长', '关系', '文案']),
    VideoCategory(id: 'life', label: '生活', keywords: ['生活', '日常', '记录', '家居', '装修', '收纳', '好物', '分享', 'vlog', '农村', '家庭', '手工', 'diy', '省钱', '记录生活']),
  ];

  static VideoCategory? byId(String id) {
    for (final c in all) {
      if (c.id == id) return c;
    }
    return null;
  }

  static String _textOf(FeedItem item) =>
      '${item.caption} ${item.author} ${item.music} ${item.location}'.toLowerCase();

  /// 该条视频对某个分类的关键词命中数。
  static int scoreOf(FeedItem item, VideoCategory c) {
    final text = _textOf(item);
    var score = 0;
    for (final k in c.keywords) {
      if (text.contains(k.toLowerCase())) score++;
    }
    return score;
  }

  /// 自动判断：返回命中数最高的分类 id；都不命中返回 null。
  static String? detect(FeedItem item) {
    String? bestId;
    var best = 0;
    for (final c in all) {
      final s = scoreOf(item, c);
      if (s > best) {
        best = s;
        bestId = c.id;
      }
    }
    return bestId;
  }

  /// 该条视频是否属于指定分类 tab。
  static bool matches(FeedItem item, String tabId) {
    final c = byId(tabId);
    if (c == null) return false;
    return scoreOf(item, c) > 0;
  }

  /// 美女分类命中分数（推荐 tab 排序加权用）。
  static int beautyScore(FeedItem item) {
    final c = byId('beauty');
    if (c == null) return 0;
    return scoreOf(item, c);
  }
}
