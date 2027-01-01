package xdc.sohoad.xx.qingyu.stat

import android.content.Context
import android.util.Log
import com.baidu.mobstat.StatService
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** 百度移动统计桥：qingyu/stat（按隐私合规要求：同意免责声明前只 init 不上报）。 */
class StatPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private var channel: MethodChannel? = null
    private var context: Context? = null
    private var inited = false
    private var started = false

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val ctx = binding.applicationContext
        context = ctx
        channel = MethodChannel(binding.binaryMessenger, "qingyu/stat").also {
            it.setMethodCallHandler(this)
        }
        try {
            StatService.init(ctx, APP_KEY, "qingyu")
            StatService.setAuthorizedState(ctx, false)
            inited = true
        } catch (_: Throwable) {
        }
        // 百度统计测试设备信息（logcat tag BaiduMobStat）：测试设备 ID / 设备名称 / AndroidId。
        try {
            val testDeviceId = StatService.getTestDeviceId(ctx)
            Log.d("BaiduMobStat", "Test DeviceId : $testDeviceId")
        } catch (t: Throwable) {
            Log.d("BaiduMobStat", "getTestDeviceId failed: ${t.message}")
        }
        try {
            val deviceName = "${android.os.Build.MANUFACTURER} ${android.os.Build.MODEL}"
            val androidId = android.provider.Settings.Secure.getString(
                ctx.contentResolver, android.provider.Settings.Secure.ANDROID_ID,
            )
            Log.d("BaiduMobStat", "Device Name : $deviceName | AndroidId : $androidId")
        } catch (_: Throwable) {
        }
    }

    private fun logDevice(ctx: Context) {
        try {
            val testDeviceId = StatService.getTestDeviceId(ctx)
            val deviceName = "${android.os.Build.MANUFACTURER} ${android.os.Build.MODEL}"
            val androidId = android.provider.Settings.Secure.getString(
                ctx.contentResolver, android.provider.Settings.Secure.ANDROID_ID,
            )
            Log.d("BaiduMobStat", "afterStart Test DeviceId : $testDeviceId")
            Log.d("BaiduMobStat", "Device Name : $deviceName | AndroidId : $androidId")
        } catch (_: Throwable) {
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val ctx = context
        when (call.method) {
            "setAuthorized" -> {
                val ok = call.argument<Boolean>("authorized") ?: false
                try {
                    if (ctx != null && inited) StatService.setAuthorizedState(ctx, ok)
                    Log.d("BaiduMobStat", "setAuthorized=$ok")
                } catch (_: Throwable) {
                }
                result.success(null)
            }
            "start" -> {
                try {
                    if (ctx != null && inited && !started) {
                        StatService.start(ctx)
                        started = true
                        logDevice(ctx)
                    }
                } catch (t: Throwable) {
                    Log.d("BaiduMobStat", "start failed: ${t.message}")
                }
                result.success(null)
            }
            "onEvent" -> {
                val name = call.argument<String>("name") ?: ""
                val label = call.argument<String>("label") ?: ""
                try {
                    if (ctx != null && started && name.isNotEmpty()) {
                        StatService.onEvent(ctx, name, label)
                    }
                } catch (_: Throwable) {
                }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    companion object {
        private const val APP_KEY = "ceb8c48a3a"
    }
}
