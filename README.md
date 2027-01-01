# 轻遇（qingyu）

轻遇是一个仿抖音交互的第三方视频客户端：Flutter 界面 + Kotlin 原生播放/数据层。

## 功能
- 竖屏推荐流、上下切换、倍速/长按快进、弹幕、缩放
- 评论、回复链、评论图片、评论点赞、表情贴纸（抖音网页版表情表）
- 画质切换、补全适应/适应屏幕/拉伸铺满
- 抖音网页扫码登录（Cookie 手动输入保留）、未登录时互动拦截
- 关闭重开接着上次播放、播放历史、搜索、不感兴趣
- 高级设置：控件透明度编辑器、3×3 长按分区、系统状态栏显隐、横屏圆角适配
- 百度移动统计（崩溃/启动统计，同意免责声明后可关闭）
- 检查更新：走 GitHub Releases

## 构建
```powershell
$env:PATH='D:\flutter-sdk\bin;'+$env:PATH
flutter pub get
flutter build apk --release
```
- 需要 JDK 17、Android SDK、Flutter 3.x。
- 发布版开启 R8 混淆 + 资源压缩，并接入 StringFog 5.3.0 字符串加密（`android/stringfog-repo` 已随仓库提供）。

## 签名与版本
- 发布签名读取 `android/keystore.properties`（已 gitignore，不入库；内容示例：`storeFile=../key/key0`、`storePassword=...`、`keyAlias=key0`、`keyPassword=...`）。
- 缺签名文件时可传 `-PuseDebugSign` 用 debug 签名出可安装包。
- 版本号每次构建自动生成：`versionCode = 当前毫秒时间戳前 5 位`；`versionName = yy.MM.dd-HHmm`。

## 发布与更新
- 仓库：https://github.com/Sohoad/qingyu
- 推送 `v*` tag 触发 `.github/workflows/release.yml` 自动构建并发布 GitHub Release。
- 应用内「高级设置 → 关于 → 检查更新」读取本仓库 latest release 的 APK 资源。

## 目录
- `lib/`：Flutter 层（feed、douyin、player、pages、settings、stat、update、widgets）
- `android/app/src/main/kotlin/xdc/sohoad/xx/qingyu/`：Kotlin 插件（douyin、player、stat）
- `android/app/src/main/assets/`：a_bogus 签名脚本
