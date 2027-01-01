import '../about_info.dart';
import '../douyin/douyin_api.dart';

/// 当前安装包的真实版本名（Omini 同款 yy.MM.dd-HHmm；取不到时退回常量）。
String appVersion = kAppVersion;

Future<void> loadAppVersion() async {
  try {
    final v = await DouyinApi.getAppVersion();
    if (v.isNotEmpty) appVersion = v;
  } catch (_) {}
}
