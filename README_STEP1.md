# myDV 复刻（Flutter + Kotlin）— 第 1 步

## 已完成（第 1 步）
- Flutter UI + Kotlin 原生 ExoPlayer（TextureView 渲染，PlatformView：`mydv/player_view`）。
- 抖音式竖向 PageView 滑屏切换（上滑下一条、下滑上一条）。
- 控件（顶部「关注/推荐」、右侧头像/点赞/评论/分享、左下作者文案音乐、底部进度条与设置、中央继续播放图标）**只在暂停时显示**；播放中隐藏；滑动切换后保持隐藏（切走即复位为播放态）。
- 点击屏幕：暂停/继续；暂停时出现控件与评论入口。
- 设置面板（暂停时点右下角 tune 图标）：画面显示 裁剪至全屏（默认）/ 适应屏幕 / 拉伸铺满；单视频循环开关；写入 SharedPreferences 持久化。
- 评论按钮打开占位评论面板（演示数据）。
- 切后台自动暂停（回来自动停在暂停态，控件可见）。

## 目录
- `lib/main.dart` 入口、依赖组装
- `lib/feed/feed_page.dart` 竖滑 PageView + 暂停 HUD + 设置/评论 Sheet
- `lib/feed/feed_controller.dart` 状态机（暂停=控件可见、滑动复位、进度/缓冲/错误）
- `lib/feed/sample_feed.dart` 4 条演示片源（w3.org / vjs.zencdn.net 公开 mp4）
- `lib/player/native_player.dart` 方法/事件通道桥
- `lib/player/native_video_surface.dart` AndroidView 承载
- `lib/player/video_scale_mode.dart` 画面模式枚举
- `lib/settings/settings_controller.dart` 设置持久化
- `android/.../player/NativeVideoPlugin.kt` 插件（mydv/player, mydv/player_events）
- `android/.../player/NativeVideoView.kt` ExoPlayer + ScaledTextureView（矩阵缩放）

## 构建/安装
```
$env:PATH='D:\flutter-sdk\bin;'+$env:PATH
cd D:\DSH\Temp\mydv_clone
flutter build apk --release
# 产物: build/app/outputs/flutter-apk/app-release.apk
adb install -r build/app/outputs/flutter-apk/app-release.apk
adb shell am start -n xdc.sohoad.xx.qingyu/.MainActivity
```
已拷一份到 `D:\DSH\Temp\myDV\mydv_clone_step1.apk`。

## 下一步（计划）
- 第 2 步：Kotlin 数据层 —— DouyinDirectApi（公共参数/头部模板/端点表/UIFID/msToken/ttwid）、纯 Java a_bogus + QuickJS 回落、bd-ticket-guard 签名。
- 第 3 步：凭据入口（仿 submit.html: Cookie+security+private_key → /api/submit）与 `douyin_auth` 存储。
- 第 4 步：真实推荐流/详情/评论接口接入 FeedController + 数据模型。
- 第 5 步：直播 / 弹幕（sign.js getMSSDKSignature）、搜索、用户页、收藏/稍后再看等。
- 第 6 步：小组件、后台音频、PIP、更新等外围功能。
