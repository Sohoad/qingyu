package xdc.sohoad.xx.qingyu.download

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray

/** 下载桥：qingyu/download（列出任务→前台服务下载→系统通知进度）。 */
class DownloadPlugin : FlutterPlugin, MethodChannel.MethodCallHandler, ActivityAware {

    private var channel: MethodChannel? = null
    private var activity: Activity? = null
    private var appContext: android.content.Context? = null
    private val main = Handler(Looper.getMainLooper())
    private var pendingPermissionResult: MethodChannel.Result? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        appContext = binding.applicationContext
        val ch = MethodChannel(binding.binaryMessenger, "qingyu/download")
        channel = ch
        ch.setMethodCallHandler(this)
        DownloadService.onEvent = { map ->
            main.post {
                try { channel?.invokeMethod("downloadEvent", map) } catch (_: Throwable) {}
            }
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        DownloadService.onEvent = null
        channel?.setMethodCallHandler(null)
        channel = null
        appContext = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "notificationPermission" -> result.success(hasNotifyPermission())
            "requestNotificationPermission" -> {
                if (hasNotifyPermission()) {
                    result.success(true)
                } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && activity != null) {
                    pendingPermissionResult = result
                    ActivityCompat.requestPermissions(
                        activity!!,
                        arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                        REQ_NOTIFY,
                    )
                } else {
                    result.success(hasNotifyPermission())
                }
            }
            "enqueue" -> {
                val ctx = appContext
                if (ctx == null) {
                    result.error("NO_CTX", "context 不可用", null)
                    return
                }
                val raw = call.argument<List<*>>("items") ?: emptyList<Any?>()
                val arr = JSONArray()
                for (e in raw) {
                    if (e is Map<*, *>) {
                        val o = org.json.JSONObject()
                        o.put("url", e["url"]?.toString() ?: "")
                        o.put("name", e["name"]?.toString() ?: "")
                        o.put("subdir", e["subdir"]?.toString() ?: "image")
                        o.put("mime", e["mime"]?.toString() ?: "application/octet-stream")
                        arr.put(o)
                    }
                }
                if (arr.length() == 0) {
                    result.error("EMPTY", "没有可下载的文件", null)
                    return
                }
                val title = call.argument<String>("title") ?: "轻遇下载"
                val taskId = call.argument<String>("taskId") ?: System.currentTimeMillis().toString()
                try {
                    DownloadService.start(ctx, arr.toString(), title, taskId)
                    result.success(taskId)
                } catch (t: Throwable) {
                    result.error("START_FAILED", t.message ?: "启动下载失败", null)
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun hasNotifyPermission(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return true
        val ctx = appContext ?: return false
        return ContextCompat.checkSelfPermission(ctx, Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
        binding.addRequestPermissionsResultListener { requestCode, _, grantResults ->
            if (requestCode == REQ_NOTIFY) {
                val granted = grantResults.isNotEmpty() &&
                    grantResults[0] == PackageManager.PERMISSION_GRANTED
                try {
                    pendingPermissionResult?.success(granted)
                } catch (_: Throwable) {}
                pendingPermissionResult = null
                true
            } else {
                false
            }
        }
    }

    override fun onDetachedFromActivityForConfigChanges() {
        activity = null
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        activity = binding.activity
    }

    override fun onDetachedFromActivity() {
        activity = null
    }

    companion object {
        private const val REQ_NOTIFY = 0x5141
    }
}