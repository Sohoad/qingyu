package xdc.sohoad.xx.qingyu.stat

import android.content.Context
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
                } catch (_: Throwable) {
                }
                result.success(null)
            }
            "start" -> {
                try {
                    if (ctx != null && inited && !started) {
                        StatService.start(ctx)
                        started = true
                    }
                } catch (_: Throwable) {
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
