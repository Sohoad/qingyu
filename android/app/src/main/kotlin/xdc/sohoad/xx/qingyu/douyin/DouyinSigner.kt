package xdc.sohoad.xx.qingyu.douyin

import android.annotation.SuppressLint
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.webkit.WebView
import android.webkit.WebViewClient
import org.json.JSONObject
import org.json.JSONTokener

/**
 * 在隐藏 WebView 里执行抖音 web 端同款 bdms 脚本（assets/abogus_dy.js），
 * 调它的 getABogus(query, data, uri, userAgent) 得到 a_bogus。
 */
@SuppressLint("SetJavaScriptEnabled")
class DouyinSigner(context: Context) {

    private val main = Handler(Looper.getMainLooper())
    private val pending = ArrayDeque<(WebView) -> Unit>()
    private var webView: WebView? = null
    private var ready = false

    init {
        val appContext = context.applicationContext
        main.post { initWebView(appContext) }
    }

    private fun initWebView(context: Context) {
        try {
            val wv = WebView(context)
            wv.settings.javaScriptEnabled = true
            wv.settings.domStorageEnabled = true
            wv.settings.allowFileAccess = true
            @Suppress("DEPRECATION")
            wv.settings.allowFileAccessFromFileURLs = true
            wv.webViewClient = object : WebViewClient() {
                override fun onPageFinished(view: WebView?, url: String?) {
                    ready = true
                    android.util.Log.i("qingyuDouyin", "signer page finished")
                    while (pending.isNotEmpty()) pending.removeFirst()(wv)
                }
            }
            webView = wv
            wv.loadUrl("file:///android_asset/abogus.html")
        } catch (t: Throwable) {
            webView = null
        }
    }

    fun sign(
        query: String,
        data: String,
        uri: String,
        userAgent: String,
        callback: (String) -> Unit,
    ) {
        main.post {
            val wv = webView
            if (wv == null) {
                callback("")
                return@post
            }
            val action: (WebView) -> Unit = { view ->
                val js = "(typeof getABogus === 'function') ? getABogus(" +
                    JSONObject.quote(query) + "," +
                    JSONObject.quote(data) + "," +
                    JSONObject.quote(uri) + "," +
                    JSONObject.quote(userAgent) + ") : ''"
                view.evaluateJavascript(js) { raw -> callback(parseRaw(raw)) }
            }
            if (ready) action(wv) else pending.addLast(action)
        }
    }

    private fun parseRaw(raw: String?): String {
        android.util.Log.i("qingyuDouyin", "signer raw len=${raw?.length ?: 0} head=${raw?.take(120)}")
        if (raw == null || raw == "null") return ""
        return try {
            val first = JSONTokener(raw).nextValue()
            val inner = first as? String ?: return ""
            val obj = JSONObject(inner)
            if (obj.optBoolean("ok")) obj.optString("value", "") else ""
        } catch (t: Throwable) {
            ""
        }
    }
}
