import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'download/download_api.dart';
import 'douyin/emoji_catalog.dart';
import 'feed/feed_controller.dart';
import 'feed/feed_page.dart';
import 'player/native_player.dart';
import 'settings/settings_controller.dart';
import 'stat/stat_service.dart';
import 'update/app_version.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 横竖屏都支持：随设备旋转（不含倒置竖屏）。
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: Colors.black,
    systemNavigationBarIconBrightness: Brightness.light,
  ));

  final prefs = await SharedPreferences.getInstance();
  await loadAppVersion();
  final settings = SettingsController(prefs);
  final player = NativeVideoPlayer.instance;
  player.attachEventStream();
  DownloadApi.attach();
  final controller = FeedController(player: player, settings: settings);
  // 百度统计：同意免责声明前只初始化不上报；同意后下次启动直接启用。
  final consented = settings.disclaimerAccepted;
  AppStat.setAuthorized(consented);
  if (consented) AppStat.start();
  // 预拉网页版表情表（拉不到就自动退回系统 Emoji，不阻塞启动）。
  EmojiCatalog.instance.ensureLoaded();

  runApp(QingyuApp(controller: controller));
}

class QingyuApp extends StatelessWidget {
  const QingyuApp({super.key, required this.controller});

  final FeedController controller;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '轻遇',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: Colors.black,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFFFF2C55),
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: FeedPage(controller: controller),
    );
  }
}
