package xdc.sohoad.xx.qingyu

import xdc.sohoad.xx.qingyu.douyin.DouyinPlugin
import xdc.sohoad.xx.qingyu.player.NativeVideoPlugin
import xdc.sohoad.xx.qingyu.stat.StatPlugin
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        flutterEngine.plugins.add(NativeVideoPlugin())
        flutterEngine.plugins.add(DouyinPlugin())
        flutterEngine.plugins.add(StatPlugin())
    }

    override fun onResume() {
        super.onResume()
        // 回到 App：收起悬浮小窗，把当时的视频索引/进度交给 Flutter 对齐。
        NativeVideoPlugin.onAppForeground()
    }

    override fun onPause() {
        super.onPause()
        // 退后台立刻暂停应用内播放器（悬浮小窗用独立播放器，不受影响）。
        NativeVideoPlugin.onAppBackground()
    }

    override fun onStop() {
        super.onStop()
        NativeVideoPlugin.onAppBackground()
    }
}
