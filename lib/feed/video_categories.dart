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

  /// 自动判断用的分类表（顺序即顶栏默认顺序）。词表偏宽，保证分类 tab 翻几页就能命中。
  static const List<VideoCategory> all = <VideoCategory>[
    VideoCategory(id: 'beauty', label: '美女', keywords: ['美女', '小姐姐', '颜值', '性感', '御姐', '甜妹', '纯欲', '女神', '街拍', '写真', '模特', '丝袜', '美腿', '大长腿', '身材', '仙女', '甜美', '公主', 'plmm', '高颜值', '氛围感', '自拍', '女生', '女孩', '好看', '变美', '妆容', '发型', '护肤', '微胖', '显瘦', '气质', '美妆', '漂亮', '可爱']),
    VideoCategory(id: 'fashion', label: '穿搭', keywords: ['穿搭', '搭配', 'ootd', '衣服', '外套', '裙子', '裤子', '鞋子', '包包', '配饰', '时尚', '潮流', '显瘦', '显高', '单品', '羽绒服', '大衣', '靴子', '衣柜', '发型', '妆容', '护肤', '微胖', '变美', '美甲', '首饰', '眼镜', '帽子', '围巾', '上衣', '短裙', '牛仔', '衬衫', '卫衣', '西装', '连衣裙', '显白', '遮肉', '女生', '韩系', '法式', '复古']),
    VideoCategory(id: 'science', label: '科普', keywords: ['科普', '冷知识', '为什么', '原理', '实验', '物理', '化学', '生物', '天文', '宇宙', '地理', '历史', '揭秘', '真相', '科学', '医学', '涨知识', '讲解', '博物', '知识', '医生', '健康', '疾病', '细胞', '基因', '量子', '航天', '火箭', '工程', '机械', '数学', '算法', '密码', '解密', '考古', '文物', '世界史', '心理', '认知']),
    VideoCategory(id: 'food', label: '美食', keywords: ['美食', '好吃', '做饭', '菜谱', '探店', '吃播', '味道', '口感', '餐厅', '火锅', '烧烤', '烘焙', '甜品', '奶茶', '零食', '下饭', '厨房', '厨艺', '食欲', '烹饪', '豆腐', '牛肉', '面条', '米饭', '早餐', '午餐', '晚餐', '夜宵', '小吃', '街边', '复刻', '教程', '酱', '烤', '炸', '蒸', '煮', '炒', '好喝', '饮品', '咖啡']),
    VideoCategory(id: 'game', label: '游戏', keywords: ['游戏', '攻略', '上分', '手游', '端游', '主机', '玩家', '通关', '副本', 'boss', '电竞', '实况', '抽卡', '我的世界', '王者', '原神', '和平精英', '荒野大镖客', '地平线', '塞尔达', 'steam', 'ps5', 'xbox', '手柄', '联机', '英雄', '皮肤', '赛季', '版本', '更新', 'fps', '射击', '角色扮演']),
    VideoCategory(id: 'movie', label: '影视', keywords: ['电影', '影视', '电视剧', '解说', '剧集', '影评', '大片', '导演', '演员', '剧情', '悬疑', '动作片', '港片', '美剧', '韩剧', '预告', '片段', '高分电影', '名场面', '主演', '系列', '剧场', '动画电影', '纪录片', '影帝', '台词', '豆瓣', '第一集', '第二集', '结局', '结局解说']),
    VideoCategory(id: 'music', label: '音乐', keywords: ['音乐', '歌曲', '翻唱', '原创', '乐器', '吉他', '钢琴', '旋律', '唱歌', '歌手', '单曲', '听歌', '演奏', '编曲', '说唱', '民谣', '演唱会', '声乐', '原声', '配乐', 'bgm', '歌词', '合唱', '演奏', '歌', '翻奏']),
    VideoCategory(id: 'dance', label: '舞蹈', keywords: ['舞蹈', '跳舞', '街舞', '翻跳', '韩舞', '编舞', '手势舞', '古典舞', '爵士舞', '芭蕾', '舞姿', '广场舞', '现代舞', '国风', '舞', '舞者']),
    VideoCategory(id: 'pet', label: '萌宠', keywords: ['萌宠', '猫咪', '狗狗', '宠物', '铲屎官', '喵', '汪', '小动物', '猫猫', '狗子', '毛孩子', '小猫', '小狗', '熊猫', '仓鼠', '兔子', '鹦鹉', '鱼', '猫', '狗']),
    VideoCategory(id: 'travel', label: '旅行', keywords: ['旅行', '旅游', '景点', '打卡', '风景', '自驾', '民宿', '酒店', '露营', '徒步', '海边', '出游', '假期', '攻略', '城市', '骑行', '爬山', '火车', '飞机', '古镇', '海岛', '雪山', '草原', '街头', '夜景', 'vlog', '路线', '门票', '日出', '旅游攻略']),
    VideoCategory(id: 'car', label: '汽车', keywords: ['汽车', '试驾', '提车', '新能源', '电动车', '跑车', '改装', '轮胎', '机油', '驾驶', '车主', '车型', '马力', 'suv', '充电', '续航', '油耗', '发动机', '底盘', '刹车', '车评', '车企', '特斯拉', '小米汽车', '比亚迪', '宝马', '奔驰', '奥迪', '保时捷', '越野', '车']),
    VideoCategory(id: 'fitness', label: '健身', keywords: ['健身', '锻炼', '运动', '减脂', '增肌', '腹肌', '马甲线', '瑜伽', '跑步', '塑形', '训练', '肌肉', '拉伸', '体态', '练背', '减肥', '瘦身', '有氧', '力量', '深蹲', '俯卧撑', '引体', '打卡', '私教', '健身房', '燃脂', '运动']),
    VideoCategory(id: 'funny', label: '搞笑', keywords: ['搞笑', '沙雕', '段子', '喜剧', '整活', '笑死', '哈哈哈', '爆笑', '幽默', '名场面', '吐槽', '逗比', '笑死', '综艺', '小品', '相声', '整蛊', '恶搞', '反转', '破防', '笑不活', '离谱', '尴尬', '社死', '好笑', '笑']),
    VideoCategory(id: 'tech', label: '科技', keywords: ['科技', '手机', '电脑', '数码', '芯片', '评测', '开箱', '编程', '代码', 'ai', '人工智能', '大模型', '互联网', '软件', '硬件', '显卡', '苹果', '华为', '小米', '发布会', '开发者', '系统', '鸿蒙', '安卓', '笔记本', '平板', '耳机', '智能', '机器人', '自动驾驶', '小程序', '工具']),
    VideoCategory(id: 'anime', label: '二次元', keywords: ['二次元', '动漫', '动画', '番剧', '漫画', '手办', '火影', '海贼', '柯南', '奥特曼', '特摄', '虚拟主播', 'vtuber', '漫展', '角色', '声优', 'cos', '国漫', '日漫', '画师', '原画', '插画', '手书', 'mmd', '谷子', '痛包']),
    VideoCategory(id: 'emotion', label: '情感', keywords: ['情感', '恋爱', '爱情', '分手', '婚姻', '男朋友', '女朋友', '情侣', '治愈', '心事', '人生', '感悟', '共鸣', '成长', '关系', '文案', '喜欢', '暗恋', '表白', '失恋', '家庭', '父母', '孩子', '朋友', '孤独', '温暖', '陪伴', '情绪', '心理', '亲密关系', '深情']),
    VideoCategory(id: 'life', label: '生活', keywords: ['生活', '日常', '记录', '家居', '装修', '收纳', '好物', '分享', 'vlog', '农村', '家庭', '手工', 'diy', '省钱', '记录生活', '租房', '改造', '清洁', '家务', '绿植', '整理', '种草', '上班', '打工人', '独居', '生活碎片', '实用', '技巧', '小妙招']),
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

  /// 宽松兜底词（单字/短词）：严格关键词 0 命中时按这些字模糊匹配，避免冷门分类拉空。
  static const Map<String, String> _loose = {
    'beauty': '美妆发颜身材瘦甜女可爱姐姐妹',
    'fashion': '穿搭衣裙裤鞋包妆发瘦高配潮风格',
    'science': '科知识理实验物理化学生物宇宙历史医解真',
    'food': '食吃喝做菜饭面肉汤锅烤炸蒸煮炒甜奶零食餐',
    'game': '游戏攻略玩关boss副电竞英雄皮肤装备赛',
    'movie': '影视剧影解电导演员片集悬疑动作',
    'music': '音乐歌乐琴吉他唱曲旋律演奏',
    'dance': '舞跳街芭拉编姿',
    'pet': '宠物猫狗汪喵鸟鱼兔仓鼠',
    'travel': '旅游景打卡行山海边城市民宿驾攻略',
    'car': '汽车试提新能电跑改装轮胎机油驾驶车主',
    'fitness': '健身运动脂肌瑜伽跑塑训拉伸体重',
    'funny': '搞笑沙雕段子喜剧整活笑幽默吐槽综艺',
    'tech': '科技手机电数码芯片评测编程代码智能软件硬件',
    'anime': '二次元动漫番漫手办火影海贼柯南特摄cos',
    'emotion': '情感恋爱爱分手婚男女情侣治愈心事人生感悟',
    'life': '生活日常记录家装收纳好物分享vlog手工省钱租房',
  };

  static bool looseMatches(FeedItem item, String tabId) {
    final chars = _loose[tabId];
    if (chars == null) return false;
    final text = _textOf(item);
    for (final rune in chars.runes) {
      if (text.contains(String.fromCharCode(rune))) return true;
    }
    return false;
  }

  /// 美女分类命中分数（推荐 tab 排序加权用）。
  static int beautyScore(FeedItem item) {
    final c = byId('beauty');
    if (c == null) return 0;
    return scoreOf(item, c);
  }
}
