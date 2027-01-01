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
}
