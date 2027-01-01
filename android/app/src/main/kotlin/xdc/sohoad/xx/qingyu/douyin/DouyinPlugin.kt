package xdc.sohoad.xx.qingyu.douyin

import android.app.Activity
import android.app.Dialog
import android.graphics.Color
import android.os.Handler
import android.os.Looper
import android.view.ViewGroup
import android.view.Window
import android.webkit.CookieManager
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** 抖音数据层桥：mydv/douyin（cookie 存取 + 推荐流拉取 + 网页登录）。 */
class DouyinPlugin : FlutterPlugin, MethodChannel.MethodCallHandler, ActivityAware {

    private var channel: MethodChannel? = null
    private var client: DouyinClient? = null
    private var activity: Activity? = null
    private var loginDialog: Dialog? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        client = DouyinClient(binding.applicationContext)
        channel = MethodChannel(binding.binaryMessenger, CHANNEL).also {
            it.setMethodCallHandler(this)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
        client = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val c = client
        when (call.method) {
            "setCookie" -> {
                c?.cookie = call.argument<String>("cookie") ?: ""
                result.success(null)
            }
            "getCookie" -> result.success(c?.cookie ?: "")
            "hasLogin" -> result.success(c?.hasLogin() ?: false)
            "loginWeb" -> startLoginWeb(result)
            "fetchFeed" -> {
                val count = call.argument<Int>("count") ?: 18
                val refreshIndex = call.argument<Int>("refreshIndex") ?: 1
                val cursor = call.argument<String>("cursor") ?: "0"
                c?.fetchFeed(count, refreshIndex, cursor) { res ->
                    res.fold(
                        onSuccess = { result.success(it) },
                        onFailure = { result.error("FEED_FAILED", it.message ?: "请求失败", null) },
                    )
                } ?: result.error("NO_CLIENT", "client 未初始化", null)
            }
            "fetchComments" -> {
                val awemeId = call.argument<String>("awemeId") ?: ""
                val cursor = call.argument<Int>("cursor") ?: 0
                val count = call.argument<Int>("count") ?: 20
                c?.fetchComments(awemeId, cursor, count) { res ->
                    res.fold(
                        onSuccess = { result.success(it) },
                        onFailure = { result.error("COMMENTS_FAILED", it.message ?: "评论获取失败", null) },
                    )
                } ?: result.error("NO_CLIENT", "client 未初始化", null)
            }
            "fetchReplies" -> {
                val awemeId = call.argument<String>("awemeId") ?: ""
                val commentId = call.argument<String>("commentId") ?: ""
                val cursor = call.argument<Int>("cursor") ?: 0
                val count = call.argument<Int>("count") ?: 10
                c?.fetchReplies(awemeId, commentId, cursor, count) { res ->
                    res.fold(
                        onSuccess = { result.success(it) },
                        onFailure = { result.error("REPLIES_FAILED", it.message ?: "回复获取失败", null) },
                    )
                } ?: result.error("NO_CLIENT", "client 未初始化", null)
            }
            "dislikeAweme" -> {
                val awemeId = call.argument<String>("awemeId") ?: ""
                c?.dislikeAweme(awemeId) { res ->
                    res.fold(
                        onSuccess = { result.success(it) },
                        onFailure = { result.error("DISLIKE_FAILED", it.message ?: "操作失败", null) },
                    )
                } ?: result.error("NO_CLIENT", "client 未初始化", null)
            }
            "diggAweme" -> {
                val awemeId = call.argument<String>("awemeId") ?: ""
                val digg = call.argument<Boolean>("digg") ?: true
                c?.diggAweme(awemeId, digg) { res ->
                    res.fold(
                        onSuccess = { result.success(it) },
                        onFailure = { result.error("DIGG_FAILED", it.message ?: "点赞失败", null) },
                    )
                } ?: result.error("NO_CLIENT", "client 未初始化", null)
            }
            "publishComment" -> {
                val awemeId = call.argument<String>("awemeId") ?: ""
                val text = call.argument<String>("text") ?: ""
                val replyId = call.argument<String>("replyId") ?: ""
                val replyToReplyId = call.argument<String>("replyToReplyId") ?: ""
                c?.publishComment(awemeId, text, replyId, replyToReplyId) { res ->
                    res.fold(
                        onSuccess = { result.success(it) },
                        onFailure = { result.error("COMMENT_FAILED", it.message ?: "评论失败", null) },
                    )
                } ?: result.error("NO_CLIENT", "client 未初始化", null)
            }
            "diggComment" -> {
                val awemeId = call.argument<String>("awemeId") ?: ""
                val commentId = call.argument<String>("commentId") ?: ""
                val digg = call.argument<Boolean>("digg") ?: true
                c?.diggComment(awemeId, commentId, digg) { res ->
                    res.fold(
                        onSuccess = { result.success(it) },
                        onFailure = { result.error("DIGG_C_FAILED", it.message ?: "评论点赞失败", null) },
                    )
                } ?: result.error("NO_CLIENT", "client 未初始化", null)
            }
            "fetchEmojiList" -> {
                c?.fetchEmojiList { res ->
                    res.fold(
                        onSuccess = { result.success(it) },
                        onFailure = { result.error("EMOJI_FAILED", it.message ?: "表情获取失败", null) },
                    )
                } ?: result.error("NO_CLIENT", "client 未初始化", null)
            }
            "fetchAwemeDetail" -> {
                val awemeId = call.argument<String>("awemeId") ?: ""
                c?.fetchAwemeDetail(awemeId) { res ->
                    res.fold(
                        onSuccess = { result.success(it) },
                        onFailure = { result.error("DETAIL_FAILED", it.message ?: "作品详情获取失败", null) },
                    )
                } ?: result.error("NO_CLIENT", "client 未初始化", null)
            }
            "fetchDanmaku" -> {
                val awemeId = call.argument<String>("awemeId") ?: ""
                val durationMs = call.argument<Number>("durationMs")?.toLong() ?: 0L
                c?.fetchDanmaku(awemeId, durationMs) { res ->
                    res.fold(
                        onSuccess = { result.success(it) },
                        onFailure = { result.error("DANMAKU_FAILED", it.message ?: "弹幕获取失败", null) },
                    )
                } ?: result.error("NO_CLIENT", "client 未初始化", null)
            }
            "probeFeed" -> {
                c?.probeFeed(call.argument<String>("awemeId") ?: "")
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
    }

    override fun onDetachedFromActivityForConfigChanges() {
        activity = null
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        activity = binding.activity
    }

    override fun onDetachedFromActivity() {
        activity = null
        loginDialog?.dismiss()
        loginDialog = null
    }

    /** 弹出全屏 WebView 加载抖音网页版登录（扫码 / 验证码），轮询 Cookie 直到拿到 sessionid。 */
    private fun startLoginWeb(result: MethodChannel.Result) {
        val act = activity
        val cl = client
        if (act == null || cl == null) {
            result.error("NO_ACTIVITY", "没有可用界面", null)
            return
        }
        if (loginDialog != null) {
            result.error("BUSY", "登录窗口已打开", null)
            return
        }
        act.runOnUiThread {
            try {
                val cm = CookieManager.getInstance()
                cm.setAcceptCookie(true)
                val web = WebView(act)
                cm.setAcceptThirdPartyCookies(web, true)
                web.settings.javaScriptEnabled = true
                web.settings.domStorageEnabled = true
                web.webViewClient = WebViewClient()
                val root = LinearLayout(act).apply {
                    orientation = LinearLayout.VERTICAL
                    setBackgroundColor(Color.BLACK)
                }
                val bar = LinearLayout(act).apply {
                    orientation = LinearLayout.HORIZONTAL
                    setPadding(28, 28, 20, 12)
                }
                val tip = TextView(act).apply {
                    text = "登录抖音（扫码或手机号验证）"
                    setTextColor(Color.WHITE)
                    textSize = 16f
                    layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
                }
                val close = Button(act).apply {
                    text = "关闭"
                    setOnClickListener { loginDialog?.dismiss() }
                }
                bar.addView(tip)
                bar.addView(close)
                root.addView(bar)
                root.addView(web, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f))
                val dialog = Dialog(act, android.R.style.Theme_DeviceDefault_NoActionBar_Fullscreen)
                dialog.requestWindowFeature(Window.FEATURE_NO_TITLE)
                dialog.setContentView(root)
                dialog.setCancelable(false)
                loginDialog = dialog
                var finished = false
                val poll = object : Runnable {
                    override fun run() {
                        if (finished) return
                        val cookie = cm.getCookie("https://www.douyin.com") ?: ""
                        if (cookie.contains("sessionid=") || cookie.contains("sid_tt=")) {
                            finished = true
                            cm.flush()
                            cl.cookie = cookie
                            try {
                                result.success(cookie)
                            } catch (_: Throwable) {
                            }
                            dialog.dismiss()
                            return
                        }
                        mainHandler.postDelayed(this, 1200)
                    }
                }
                dialog.setOnDismissListener {
                    if (loginDialog === dialog) loginDialog = null
                    if (!finished) {
                        finished = true
                        try {
                            result.error("LOGIN_CANCEL", "已取消登录", null)
                        } catch (_: Throwable) {
                        }
                    }
                    mainHandler.removeCallbacks(poll)
                    try {
                        web.destroy()
                    } catch (_: Throwable) {
                    }
                }
                dialog.show()
                web.loadUrl("https://www.douyin.com/")
                mainHandler.postDelayed(poll, 1500)
            } catch (t: Throwable) {
                result.error("LOGIN_FAILED", t.message ?: "打开登录页失败", null)
            }
        }
    }

    companion object {
        const val CHANNEL = "mydv/douyin"
    }
}
