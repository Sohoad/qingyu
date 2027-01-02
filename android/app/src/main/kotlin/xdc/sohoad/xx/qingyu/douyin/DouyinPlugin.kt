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

/** 抖音数据层桥：qingyu/douyin（cookie 存取 + 推荐流拉取 + 网页登录）。 */
class DouyinPlugin : FlutterPlugin, MethodChannel.MethodCallHandler, ActivityAware {

    private var channel: MethodChannel? = null
    private var client: DouyinClient? = null
    private var activity: Activity? = null
    private var appContext: android.content.Context? = null
    private var loginDialog: Dialog? = null
    private var uifidWeb: WebView? = null
    private var uifidTries = 0
    private var webSyncedThisLaunch = false
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        appContext = binding.applicationContext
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
            "cookieStatus" -> result.success(c?.cookieStatus() ?: emptyMap<String, Any?>())
            "refreshCookie" -> {
                refreshCookieFromWebView()
                result.success(c?.cookieStatus() ?: emptyMap<String, Any?>())
            }
            "getVersionName" -> {
                var v = ""
                try {
                    val ctx = appContext
                    if (ctx != null) {
                        @Suppress("DEPRECATION")
                        val info = ctx.packageManager.getPackageInfo(ctx.packageName, 0)
                        v = info.versionName ?: ""
                    }
                } catch (_: Throwable) {
                }
                result.success(v)
            }
            "loginWeb" -> startLoginWeb(result)
            "fetchFeed" -> {
                val count = call.argument<Int>("count") ?: 18
                val refreshIndex = call.argument<Int>("refreshIndex") ?: 1
                val cursor = call.argument<String>("cursor") ?: "0"
                val watchIds = call.argument<List<*>>("watchIds")?.mapNotNull { it?.toString() } ?: emptyList()
                val likeIds = call.argument<List<*>>("likeIds")?.mapNotNull { it?.toString() } ?: emptyList()
                c?.fetchFeed(count, refreshIndex, cursor, watchIds, likeIds) { res ->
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
            "fetchUserProfile" -> {
                val secUid = call.argument<String>("secUid") ?: ""
                c?.fetchUserProfile(secUid) { res ->
                    res.fold(
                        onSuccess = { result.success(it) },
                        onFailure = { result.error("PROFILE_FAILED", it.message ?: "资料获取失败", null) },
                    )
                } ?: result.error("NO_CLIENT", "client 未初始化", null)
            }
            "fetchUserPosts" -> {
                val secUid = call.argument<String>("secUid") ?: ""
                val maxCursor = (call.argument<Number>("maxCursor") ?: 0).toLong()
                val count = call.argument<Int>("count") ?: 18
                c?.fetchUserPosts(secUid, maxCursor, count) { res ->
                    res.fold(
                        onSuccess = { result.success(it) },
                        onFailure = { result.error("POSTS_FAILED", it.message ?: "作品获取失败", null) },
                    )
                } ?: result.error("NO_CLIENT", "client 未初始化", null)
            }
            "followUser" -> {
                val userId = call.argument<String>("userId") ?: ""
                val follow = call.argument<Boolean>("follow") ?: true
                c?.followUser(userId, follow) { res ->
                    res.fold(
                        onSuccess = { result.success(it) },
                        onFailure = { result.error("FOLLOW_FAILED", it.message ?: "关注失败", null) },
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
        mainHandler.postDelayed({ refreshCookieFromWebView() }, 800)
        mainHandler.postDelayed({ ensureUifidCookies() }, 1000)
    }

    override fun onDetachedFromActivityForConfigChanges() {
        activity = null
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        activity = binding.activity
        mainHandler.postDelayed({ refreshCookieFromWebView() }, 800)
        mainHandler.postDelayed({ ensureUifidCookies() }, 1000)
    }

    override fun onDetachedFromActivity() {
        activity = null
        loginDialog?.dismiss()
        loginDialog = null
    }

    private fun isMainThread(): Boolean = Looper.myLooper() == Looper.getMainLooper()

    /** 把 WebView CookieStore 里当前有效（未过期）的 Cookie 合并回本地保存的 Cookie。
     *  CookieManager.getCookie 只返回未过期的项，过期会话会自然消失；启动时对齐一次，
     *  避免 App 侧一直带着登录时拷出的过期快照去请求。 */
    private fun refreshCookieFromWebView() {
        val cl = client ?: return
        val run: () -> Unit = {
            try {
                val stored = cl.cookie
                if (stored.isNotBlank()) {
                    val cm = CookieManager.getInstance()
                    val c1 = cm.getCookie("https://www.douyin.com") ?: ""
                    val c2 = cm.getCookie("https://creator.douyin.com") ?: ""
                    val web = mergeCookies(c1, c2)
                    if (web.isNotBlank()) {
                        val merged = mergeCookies(stored, web)
                        if (merged != stored) {
                            cl.cookie = merged
                            android.util.Log.i(
                                "qingyuDouyin",
                                "cookie refresh webKeys=${web.split(';').size} len=${merged.length} login=${cl.hasLogin()} expired=${cl.loginExpired()}",
                            )
                        }
                    }
                }
            } catch (t: Throwable) {
                android.util.Log.w("qingyuDouyin", "cookie refresh failed: ${t.message}")
            }
        }
        if (isMainThread()) run() else mainHandler.post(run)
    }
    /** 静默 WebView 访问抖音首页，等它种下 UIFID/ttwid/msToken 等 Cookie。
     *  部分接口（推荐/收藏/相关推荐/搜索）缺 UIFID 会被 Argus 风控直接挡住。 */
    private fun ensureUifidCookies() {
        val act = activity ?: return
        val cl = client ?: return
        if (cl.cookie.isBlank()) return
        if (webSyncedThisLaunch) return
        if (uifidWeb != null) return
        webSyncedThisLaunch = true
        act.runOnUiThread {
            try {
                val cm = CookieManager.getInstance()
                cm.setAcceptCookie(true)
                val web = WebView(act)
                cm.setAcceptThirdPartyCookies(web, true)
                web.settings.javaScriptEnabled = true
                web.settings.domStorageEnabled = true
                web.settings.userAgentString = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/155.0.0.0 Safari/537.36"
                web.alpha = 0f
                val content = act.findViewById<ViewGroup>(android.R.id.content)
                content?.addView(web, ViewGroup.LayoutParams(1, 1))
                web.loadUrl("https://www.douyin.com/?recommend=1")
                uifidWeb = web
                uifidTries = 0
                val poll = object : Runnable {
                    override fun run() {
                        uifidTries++
                        try { cm.flush() } catch (_: Throwable) {}
                        val c1 = cm.getCookie("https://www.douyin.com") ?: ""
                        val merged = mergeCookies(cl.cookie, c1)
                        val found = merged.contains("UIFID=") || merged.contains("UIFID_TEMP=")
                        if (uifidTries == 3 || uifidTries == 6 || uifidTries == 9 || uifidTries == 12) {
                            extractGuardCredentials(web)
                        }
                        if ((found && uifidTries >= 6) || uifidTries > 18) {
                            if (merged.isNotBlank() && merged != cl.cookie) cl.cookie = merged
                            android.util.Log.i("qingyuDouyin", "uifid bootstrap tries=$uifidTries found=$found len=${cl.cookie.length} guard=${cl.hasGuardKey()}")
                            if (cl.hasGuardKey()) {
                                cleanupUifidWeb()
                                return
                            }
                            // 互动安全凭据存在 creator.douyin.com 源的 localStorage 里，切到该页读取。
                            try {
                                web.loadUrl("https://creator.douyin.com/")
                                mainHandler.postDelayed({ extractGuardCredentials(web) }, 2600)
                                mainHandler.postDelayed({ extractGuardCredentials(web) }, 5200)
                                mainHandler.postDelayed({ cleanupUifidWeb() }, 6500)
                            } catch (_: Throwable) {
                                cleanupUifidWeb()
                            }
                            return
                        }
                        mainHandler.postDelayed(this, 700)
                    }
                }
                mainHandler.postDelayed(poll, 1500)
            } catch (t: Throwable) {
                android.util.Log.w("qingyuDouyin", "uifid bootstrap failed: ${t.message}")
                cleanupUifidWeb()
            }
        }
    }

    /// 从抖音网页 localStorage（creator.douyin.com 源）里提取互动安全凭据（bd-ticket-guard 签名用）：
    /// 扫描含 sdk/security 的 key，JSON 解析后取 ticket / ts_sign / client_cert / private_key / cert。
    private fun extractGuardCredentials(web: WebView) {
        val js = "(function(){try{var out={};function take(o){if(!o||typeof o!=='object')return;" +
            "if(!out.ticket&&o.ticket)out.ticket=o.ticket;if(!out.ts_sign&&o.ts_sign)out.ts_sign=o.ts_sign;" +
            "if(!out.client_cert&&o.client_cert)out.client_cert=o.client_cert;" +
            "if(!out.private_key&&o.private_key)out.private_key=o.private_key;if(!out.private_key&&o.ec_privateKey)out.private_key=o.ec_privateKey;" +
            "if(!out.server_cert&&typeof o.cert==='string')out.server_cert=o.cert;if(!out.server_cert&&typeof o.server_cert==='string')out.server_cert=o.server_cert;}" +
            "for(var i=0;i<localStorage.length;i++){var k=localStorage.key(i)||'';if(k.indexOf('sdk')<0&&k.indexOf('security')<0&&k.indexOf('crypt')<0)continue;" +
            "var v=localStorage.getItem(k);if(!v)continue;var j=null;try{j=JSON.parse(v);}catch(e){continue;}if(!j||typeof j!=='object')continue;" +
            "take(j);if(typeof j.data==='string'){try{take(JSON.parse(j.data));}catch(e){}}" +
            "}return JSON.stringify(out);}catch(e){return '{}';}})()"
        try {
            web.evaluateJavascript(js) { value ->
                try {
                    val raw = value?.toString() ?: return@evaluateJavascript
                    val unwrapped = org.json.JSONTokener(raw).nextValue()
                    if (unwrapped is String && unwrapped.length > 2) {
                        val o = org.json.JSONObject(unwrapped)
                        val pk = o.optString("private_key", "")
                        if (pk.isNotBlank()) {
                            client?.saveGuardCredentials(
                                ticket = o.optString("ticket", ""),
                                tsSign = o.optString("ts_sign", ""),
                                clientCert = o.optString("client_cert", ""),
                                privateKey = pk,
                                serverCert = o.optString("server_cert", ""),
                            )
                            android.util.Log.i("qingyuDouyin", "guard extract ok pkLen=" + pk.length + " ticket=" + o.optString("ticket", "").length + " ts=" + o.optString("ts_sign", "").length)
                        } else {
                            android.util.Log.i("qingyuDouyin", "guard extract empty")
                        }
                    }
                } catch (t: Throwable) {
                    android.util.Log.w("qingyuDouyin", "guard extract failed: ${t.message}")
                }
            }
        } catch (t: Throwable) {
            android.util.Log.w("qingyuDouyin", "guard evaluate failed: ${t.message}")
        }
    }

    private fun cleanupUifidWeb() {
        val w = uifidWeb ?: return
        uifidWeb = null
        try { (w.parent as? ViewGroup)?.removeView(w) } catch (_: Throwable) {}
        try { w.destroy() } catch (_: Throwable) {}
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
                // 移动网页版没有登录入口，用 PC UA 打开创作者中心（有扫码/验证码登录）。
                web.settings.userAgentString =
                    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/155.0.0.0 Safari/537.36"
                web.settings.useWideViewPort = true
                web.settings.loadWithOverviewMode = true
                web.settings.setSupportZoom(true)
                web.webViewClient = WebViewClient()
                val dm = act.resources.displayMetrics
                fun dp(v: Int) = (v * dm.density).toInt()
                val sbRes = act.resources.getIdentifier("status_bar_height", "dimen", "android")
                val sb = if (sbRes > 0) act.resources.getDimensionPixelSize(sbRes) else dp(24)
                val root = LinearLayout(act).apply {
                    orientation = LinearLayout.VERTICAL
                    setBackgroundColor(Color.BLACK)
                }
                val bar = LinearLayout(act).apply {
                    orientation = LinearLayout.HORIZONTAL
                    gravity = android.view.Gravity.CENTER_VERTICAL
                    setBackgroundColor(Color.parseColor("#17191E"))
                    setPadding(dp(16), sb + dp(6), dp(12), dp(8))
                }
                val tip = TextView(act).apply {
                    text = "抖音登录"
                    setTextColor(Color.WHITE)
                    textSize = 17f
                    setTypeface(typeface, android.graphics.Typeface.BOLD)
                    layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
                }
                val close = TextView(act).apply {
                    text = "✕"
                    setTextColor(Color.WHITE)
                    textSize = 15f
                    gravity = android.view.Gravity.CENTER
                    background = android.graphics.drawable.GradientDrawable().apply {
                        shape = android.graphics.drawable.GradientDrawable.OVAL
                        setColor(Color.parseColor("#2A2E3A"))
                    }
                    layoutParams = LinearLayout.LayoutParams(dp(34), dp(34))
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
                var ticks = 0
                val poll = object : Runnable {
                    override fun run() {
                        if (finished) return
                        val c1 = cm.getCookie("https://www.douyin.com") ?: ""
                        val c2 = cm.getCookie("https://creator.douyin.com") ?: ""
                        val cookie = mergeCookies(c1, c2)
                        if (cookie.contains("sessionid=") || cookie.contains("sid_tt=")) {
                            finished = true
                            cm.flush()
                            cl.cookie = cookie
                            android.util.Log.i("qingyuDouyin", "login success cookieLen=${cookie.length}")
                            try {
                                result.success(cookie)
                            } catch (_: Throwable) {
                            }
                            dialog.dismiss()
                            webSyncedThisLaunch = false
                            mainHandler.postDelayed({ ensureUifidCookies() }, 1200)
                            return
                        }
                        if (ticks % 5 == 0) {
                            val names = cookie.split(";").mapNotNull { seg ->
                                val n = seg.trim().substringBefore("=", "").trim()
                                n.ifEmpty { null }
                            }
                            android.util.Log.i("qingyuDouyin", "login poll names=$names")
                        }
                        ticks++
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
                web.loadUrl("https://creator.douyin.com/")
                mainHandler.postDelayed(poll, 1500)
            } catch (t: Throwable) {
                result.error("LOGIN_FAILED", t.message ?: "打开登录页失败", null)
            }
        }
    }

    /** 合并多个 Cookie 字符串（同名后者覆盖前者）。 */
    private fun mergeCookies(a: String, b: String): String {
        val map = LinkedHashMap<String, String>()
        for (src in listOf(a, b)) {
            for (part in src.split(";")) {
                val p = part.trim()
                if (p.isEmpty()) continue
                val idx = p.indexOf('=')
                if (idx <= 0) continue
                map[p.substring(0, idx).trim()] = p.substring(idx + 1).trim()
            }
        }
        return map.entries.joinToString("; ") { "${it.key}=${it.value}" }
    }

    companion object {
        const val CHANNEL = "qingyu/douyin"
    }
}