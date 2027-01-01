import 'package:material_ui/material_ui.dart';

import 'feed_item.dart';

/// 演示片源（抖音数据接口未接通/无 Cookie 时使用）。
const List<FeedItem> kSampleFeed = <FeedItem>[
  FeedItem(
    id: 'oceans',
    defaultUrl: 'https://vjs.zencdn.net/v/oceans.mp4',
    author: '@海边的风',
    caption: '海浪、礁石与海鸥，一分钟的蓝色治愈 #海洋 #风景',
    music: '原声 - 海边的风',
    likes: 12800,
    shares: 42,
    commentCount: 3,
    accent: Color(0xFF2F6BFF),
    followers: 532000,
    bio: '记录海边的每一天 | 航拍 / 延时 / 治愈系风景',
    comments: [
      FeedComment(name: '路过的风', text: '画面好治愈，收藏了', likes: 128),
      FeedComment(name: '小柠檬', text: '这个滤镜叫什么名字？', likes: 86),
      FeedComment(name: '夜航船', text: '看完心情都变好了', likes: 42),
    ],
  ),
  FeedItem(
    id: 'sintel',
    defaultUrl: 'https://media.w3.org/2010/05/sintel/trailer.mp4',
    author: '@Blender 短片',
    caption: 'Sintel 预告片：少女与幼龙的奇幻旅程 #动画 #短片',
    music: 'Sintel OST - Jan Morgenstern',
    likes: 25400,
    shares: 96,
    commentCount: 2,
    accent: Color(0xFFB46A2C),
    followers: 1280000,
    bio: 'Blender 基金会开源动画短片合集',
    comments: [
      FeedComment(name: '动画迷', text: '这一段龙飞起来的时候太震撼了', likes: 231),
      FeedComment(name: 'Momo', text: '小时候看过，现在依然感动', likes: 97),
    ],
  ),
  FeedItem(
    id: 'bunny',
    defaultUrl: 'https://media.w3.org/2010/05/bunny/trailer.mp4',
    author: '@大雄兔',
    caption: 'Big Buck Bunny 预告：草地上的小小反击 #动画',
    music: '原声 - Big Buck Bunny',
    likes: 9800,
    shares: 31,
    commentCount: 3,
    accent: Color(0xFF39A861),
    followers: 286000,
    bio: '大雄兔的日常：不欺负弱小',
    comments: [
      FeedComment(name: '蝴蝶飞飞', text: '兔子好可爱哈哈', likes: 64),
      FeedComment(name: '松鼠先生', text: '这片草地做得太真了', likes: 21),
      FeedComment(name: '路人甲', text: '谁欺负兔子谁倒霉', likes: 9),
    ],
  ),
  FeedItem(
    id: 'movie300',
    defaultUrl: 'https://media.w3.org/2010/05/video/movie_300.mp4',
    author: '@示例片场',
    caption: '演示片段：轻量 300k 片源，测试播放与切换 #演示',
    music: '原声 - 示例片场',
    likes: 421,
    shares: 3,
    commentCount: 1,
    accent: Color(0xFF8A56C9),
    followers: 3200,
    bio: '小成本，大想法',
    comments: [
      FeedComment(name: '蓝格子', text: '测试用片源，加载挺快的', likes: 5),
    ],
  ),
];
