package xdc.sohoad.xx.qingyu.douyin

import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import java.security.SecureRandom
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLDecoder
import java.net.URLEncoder
import java.util.concurrent.Executors

/**
 * 抖音 Web 直连接口（网页版接口）：公共参数 / Chrome 头部 / a_bogus / cookie 引导。
 */
class DouyinClient(context: Context) {

    private val appContext = context.applicationContext
    private val prefs = appContext.getSharedPreferences("douyin_auth", Context.MODE_PRIVATE)
    private val signer = DouyinSigner(appContext)
    private val guard = BdTicketGuard(prefs)
    // 多页并发拉取（分类 tab 并行翻页）：固定 4 线程池。
    private val executor = Executors.newFixedThreadPool(4)
    private val main = Handler(Looper.getMainLooper())

    // 推荐流去重/偏好：记住最近下发过的 aweme_id（filterGids / videoPrefer.halfMin,min / view_count）。
    private val recentShown = ArrayDeque<String>()

    private val userAgent =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/155.0.0.0 Safari/537.36"

    private fun log(msg: String) = Log.i(TAG, msg)

    /// 记住推荐流已下发的 aweme_id，供后续请求过滤重复和回传观看偏好。
    @Synchronized
    private fun rememberShown(body: String) {
        try {
            val root = JSONObject(body)
            val awemes = ArrayList<JSONObject>()
            val list = root.optJSONArray("aweme_list")
            if (list != null) {
                for (i in 0 until list.length()) list.optJSONObject(i)?.let { awemes.add(it) }
            }
            if (awemes.isEmpty()) {
                val data = root.optJSONArray("data")
                if (data != null) {
                    for (i in 0 until data.length()) {
                        val o = data.optJSONObject(i) ?: continue
                        val aw = o.optJSONObject("aweme") ?: o.optJSONObject("aweme_info") ?: continue
                        awemes.add(aw)
                    }
                }
            }
            for (aw in awemes) {
                val id = aw.optString("aweme_id")
                if (id.isNotEmpty() && !recentShown.contains(id)) recentShown.addLast(id)
            }
            while (recentShown.size > 40) recentShown.removeFirst()
        } catch (_: Throwable) {
        }
    }

    @Synchronized
    private fun shownSnapshot(): List<String> = recentShown.toList()

    var cookie: String
        get() = prefs.getString("cookie_string", "") ?: ""
        set(value) {
            prefs.edit().putString("cookie_string", value.trim()).apply()
        }

    private fun cookieMap(): LinkedHashMap<String, String> {
        val map = LinkedHashMap<String, String>()
        cookie.split(';').forEach { part ->
            val i = part.indexOf('=')
            if (i > 0) map[part.substring(0, i).trim()] = part.substring(i + 1).trim()
        }
        return map
    }

    /// 从 Cookie 里的 sid_guard 解析登录态到期时间（毫秒）；解析不到返回 0。
    /// sid_guard 形如 <sessionid>|<签发秒>|<有效期秒>|<GMT 到期字符串>（URL 编码），实测有效期为 60 天。
    fun sessionExpiresAtMs(): Long {
        val raw = cookieMap()["sid_guard"].orEmpty()
        if (raw.isEmpty()) return 0L
        val decoded = try {
            URLDecoder.decode(raw, "UTF-8")
        } catch (_: Throwable) {
            raw
        }
        val parts = decoded.split('|')
        if (parts.size < 3) return 0L
        val issued = parts[1].trim().toLongOrNull() ?: return 0L
        val life = parts[2].trim().toLongOrNull() ?: return 0L
        if (issued <= 0L || life <= 0L) return 0L
        return (issued + life) * 1000L
    }

    /// 是否带会话 cookie（sessionid / sessionid_ss / sid_tt 任一非空）。
    private fun hasSessionCookie(m: Map<String, String>): Boolean =
        !(m["sessionid"].isNullOrBlank() &&
            m["sessionid_ss"].isNullOrBlank() &&
            m["sid_tt"].isNullOrBlank())

    /// 登录态是否已过期（有会话 cookie 且超过 sid_guard 的到期时间）。
    fun loginExpired(): Boolean {
        if (!hasSessionCookie(cookieMap())) return false
        val exp = sessionExpiresAtMs()
        return exp > 0L && System.currentTimeMillis() >= exp
    }

    /// 登录态概况（给界面显示 + 判断是否要提示重新登录）。
    fun cookieStatus(): Map<String, Any?> {
        val m = cookieMap()
        val hasSession = hasSessionCookie(m)
        val exp = sessionExpiresAtMs()
        val now = System.currentTimeMillis()
        val expired = hasSession && exp > 0L && now >= exp
        val out = LinkedHashMap<String, Any?>()
        out["hasSessionCookie"] = hasSession
        out["hasLogin"] = hasSession && !expired
        out["expired"] = expired
        out["expiresAt"] = exp
        out["now"] = now
        return out
    }

    /// 过期后不再下发的会话字段（避免把失效会话当有效请求带出去被风控当异常）。
    private val authCookieKeys = listOf(
        "sessionid", "sessionid_ss", "sid_tt", "sid_guard",
        "sid_ucp_v1", "ssid_ucp_v1", "uid_tt", "uid_tt_ss",
        "passport_auth_status", "passport_auth_status_ss",
        "session_tlb_tag", "x_tt_token", "passport_assist_user",
    )

    /// 本次请求实际携带的 Cookie：登录过期时剔除会话字段（保留 ttwid/UIFID 等设备字段）。
    private fun cookieHeader(): String {
        val c = cookie
        if (c.isEmpty() || !loginExpired()) return c
        val m = cookieMap()
        for (k in authCookieKeys) m.remove(k)
        return m.entries.joinToString("; ") { "${it.key}=${it.value}" }
    }

    private fun commonParams(): LinkedHashMap<String, String> = linkedMapOf(
        "device_platform" to "webapp",
        "aid" to "6383",
        "channel" to "channel_pc_web",
        "update_version_code" to "170400",
        "pc_client_type" to "1",
        "pc_libra_divert" to "Windows",
        "support_h265" to "1",
        "support_dash" to "1",
        "version_code" to "170400",
        "version_name" to "17.4.0",
        "cookie_enabled" to "true",
        "screen_width" to "2560",
        "screen_height" to "1440",
        "browser_language" to "zh-CN",
        "browser_platform" to "Win32",
        "browser_name" to "Chrome",
        "browser_version" to "155.0.0.0",
        "browser_online" to "true",
        "engine_name" to "Blink",
        "engine_version" to "155.0.0.0",
        "os_name" to "Windows",
        "os_version" to "10",
        "platform" to "PC",
        "downlink" to "10",
        "effective_type" to "4g",
        "round_trip_time" to "50",
    )

    private fun encode(params: Map<String, String>): String =
        params.entries.joinToString("&") { (k, v) ->
            URLEncoder.encode(k, "UTF-8") + "=" + URLEncoder.encode(v, "UTF-8")
        }

    @Volatile
    private var lastBootstrapMs = 0L

    private fun bootstrapCookiesIfNeeded() {
        // 需要 ttwid + Uifid（aweme/detail 这类接口缺 Uifid 会被 Argus 拦成 403）。
        val cm = cookieMap()
        val hasUifid = cm.containsKey("UIFID") || cm.containsKey("UIFID_TEMP")
        if (cookie.contains("ttwid=") && hasUifid) return
        val now = System.currentTimeMillis()
        if (now - lastBootstrapMs < 60000L) return
        lastBootstrapMs = now
        try {
            val map = cookieMap()
            if (!map.containsKey("fpk1")) {
                val uuid = java.util.UUID.randomUUID().toString().replace("-", "")
                map["fpk1"] = "U2FsdGVkX1/" + uuid + uuid + uuid
                map["fpk2"] = java.util.UUID.randomUUID().toString().replace("-", "")
            }
            val conn = URL("https://www.douyin.com/?recommend=1").openConnection() as HttpURLConnection
            conn.requestMethod = "GET"
            conn.connectTimeout = 12000
            conn.readTimeout = 15000
            conn.setRequestProperty("user-agent", userAgent)
            conn.setRequestProperty(
                "accept",
                "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
            )
            conn.setRequestProperty("accept-language", "zh-CN,zh;q=0.9,en;q=0.8")
            conn.setRequestProperty(
                "Cookie",
                map.entries.joinToString("; ") { "${it.key}=${it.value}" },
            )
            val code = conn.responseCode
            val setCookies: List<String> = conn.headerFields["Set-Cookie"] ?: emptyList()
            for (sc in setCookies) {
                val first = sc.split(';').firstOrNull() ?: continue
                val i = first.indexOf('=')
                if (i > 0) map[first.substring(0, i).trim()] = first.substring(i + 1).trim()
            }
            conn.disconnect()
            cookie = map.entries.joinToString("; ") { "${it.key}=${it.value}" }
            log("bootstrap http=$code setCookie=${setCookies.size} hasUifid=${hasUifid || map.containsKey("UIFID") || map.containsKey("UIFID_TEMP")} keys=${map.keys}")
        } catch (t: Throwable) {
            log("bootstrap failed: ${t.message}")
        }
    }

    private fun openGet(
        url: String,
        referer: String,
        method: String = "GET",
        path: String = "",
    ): HttpURLConnection =
        (URL(url).openConnection() as HttpURLConnection).apply {
            requestMethod = method
            connectTimeout = 12000
            readTimeout = 15000
            setRequestProperty("accept", "application/json, text/plain, */*")
            setRequestProperty("accept-language", "zh-CN,zh;q=0.9,en;q=0.8")
            setRequestProperty("cache-control", "no-cache")
            setRequestProperty("pragma", "no-cache")
            setRequestProperty("priority", "u=1, i")
            setRequestProperty("sec-ch-ua", "\"Not/A)Brand\";v=\"8\", \"Chromium\";v=\"155\", \"Google Chrome\";v=\"155\"")
            setRequestProperty("sec-ch-ua-mobile", "?0")
            setRequestProperty("sec-ch-ua-platform", "\"Windows\"")
            setRequestProperty("sec-fetch-dest", "empty")
            setRequestProperty("sec-fetch-mode", "cors")
            setRequestProperty("sec-fetch-site", "same-origin")
            setRequestProperty("user-agent", userAgent)
            setRequestProperty("referer", referer)
            setRequestProperty("origin", "https://www.douyin.com")
            setRequestProperty("x-secsdk-csrf-token", "DOWNGRADE")
            val cm = cookieMap()
            val uifid = cm["UIFID"] ?: cm["UIFID_TEMP"]
            if (!uifid.isNullOrBlank()) setRequestProperty("Uifid", uifid)
            val c = cookieHeader()
            if (c.isNotEmpty()) setRequestProperty("Cookie", c)
            if (path.isNotEmpty()) {
                for ((k, v) in guard.guardHeaders(path, cm)) setRequestProperty(k, v)
            }
        }

    private fun signedRequest(
        path: String,
        referer: String,
        params: LinkedHashMap<String, String>,
        tag: String,
        callback: (Result<String>) -> Unit,
    ) {
        val query = encode(params)
        signer.sign(query, "", path, userAgent) { bogus ->
            if (bogus.isBlank()) {
                post(callback, Result.failure(IllegalStateException("a_bogus 生成失败（签名脚本未就绪）")))
                return@sign
            }
            val url = "https://www.douyin.com" + path + "?" + query +
                "&a_bogus=" + URLEncoder.encode(bogus, "UTF-8")
            executor.execute {
                val result = try {
                    val conn = openGet(url, referer, path = path)
                    val code = conn.responseCode
                    val stream = if (code in 200..299) conn.inputStream else conn.errorStream
                    val body = stream?.bufferedReader()?.use { it.readText() } ?: ""
                    val headers = conn.headerFields
                    conn.disconnect()
                    log("$tag http=$code bodyLen=${body.length} head=${body.take(100)}")
                    val msTokenHeader = headers["x-ms-token"]?.firstOrNull()
                    if (!msTokenHeader.isNullOrBlank()) {
                        val map = cookieMap()
                        map["msToken"] = msTokenHeader
                        cookie = map.entries.joinToString("; ") { "${it.key}=${it.value}" }
                    }
                    if (code !in 200..299) {
                        Result.failure(IllegalStateException("HTTP $code: ${body.take(200)}"))
                    } else if (body.isBlank()) {
                        Result.failure(IllegalStateException("HTTP $code 但响应为空（a_bogus 或 Cookie 被拒）"))
                    } else {
                        Result.success(body)
                    }
                } catch (t: Throwable) {
                    Result.failure(t)
                }
                post(callback, result)
            }
        }
    }

    /// 保存从 WebView localStorage 提取的互动安全凭据（bd-ticket-guard 签名用）。
    fun saveGuardCredentials(
        ticket: String,
        tsSign: String,
        clientCert: String,
        privateKey: String,
        serverCert: String,
    ) {
        guard.saveCredentials(ticket, tsSign, clientCert, privateKey, serverCert)
        log("guard creds saved pk=${privateKey.length} ticket=${ticket.length} ts=${tsSign.length} cert=${serverCert.length}")
    }

    /// 是否有互动签名私钥（有才可能成功点赞/评论/关注）。
    fun hasGuardKey(): Boolean = guard.privateKey().isNotEmpty()

    /// 是否登录：带 sessionid / sessionid_ss / sid_tt，且未超过 sid_guard 的到期时间。
    fun hasLogin(): Boolean {
        if (!hasSessionCookie(cookieMap())) return false
        val exp = sessionExpiresAtMs()
        return exp <= 0L || System.currentTimeMillis() < exp
    }

    // ---------- 推荐流 /aweme/v1/web/tab/feed/（按 myDV 的 z0 参数逐个对齐） ----------
    private fun buildFeedParams(
        count: Int,
        refreshIndex: Int,
        filterGids: String = "",
        watchIds: List<String> = emptyList(),
        likeIds: List<String> = emptyList(),
        pullType: Int = 0,
        viewCount: Int = 0,
    ): LinkedHashMap<String, String> {
        val params = commonParams()
        params["filterGids"] = filterGids
        params["tag_id"] = ""
        params["share_aweme_id"] = ""
        params["live_insert_type"] = ""
        params["count"] = count.toString()
        params["refresh_index"] = refreshIndex.toString()
        params["video_type_select"] = "1"
        // myDV：首次 refresh_index=1 用基础串；之后把最近看过的 aweme_id 放进 videoPrefer.halfMin/min。
        val watched = watchIds.take(10).joinToString(",")
        val liked = likeIds.take(10).joinToString(",")
        // 已看完的都放 fsn；观看过的放 halfMin/min（真实偏好信号，用于账号个性化推荐）。
        val prefer = "{\"videoPrefer\":{\"fsn\":[\"$watched\"],\"like\":[\"$liked\"],\"halfMin\":[\"$watched\"],\"min\":[\"$watched\"]},\"seo_info\":\"\",\"is_client\":false,\"ff_danmaku_status\":1,\"danmaku_switch_status\":1,\"is_dash_user\":1,\"is_auto_play\":0,\"is_full_screen\":0,\"is_full_webscreen\":0,\"is_mute\":0,\"is_speed\":1,\"is_visible\":1,\"related_recommend\":1,\"is_xigua_user\":0}"
        params["aweme_pc_rec_raw_data"] = if (refreshIndex <= 1 && watchIds.isEmpty()) {
            "{\"is_client\":false,\"ff_danmaku_status\":1,\"danmaku_switch_status\":0,\"is_dash_user\":1,\"related_recommend\":1,\"is_xigua_user\":0}"
        } else {
            prefer
        }
        params["pull_type"] = pullType.toString()
        params["min_window"] = "0"
        params["free_right"] = "0"
        params["view_count"] = viewCount.toString()
        params["plug_block"] = "0"
        params["ug_source"] = ""
        params["creative_id"] = ""
        params["pc_libra_divert"] = "Windows"
        params["support_h265"] = "1"
        params["support_dash"] = "1"
        params["webcast_sdk_version"] = "170400"
        params["webcast_version_code"] = "170400"
        params["cpu_core_num"] = "24"
        params["device_memory"] = "8"
        // myDV：cookie 里带 webid（纯数字）时补 globalwid/webid。
        val cm = cookieMap()
        val webid = cm["webid"]?.takeIf { it.isNotEmpty() && it.all(Char::isDigit) }
        if (!webid.isNullOrBlank()) {
            params["globalwid"] = webid
            params["webid"] = webid
        }
        val msToken = cm["msToken"]
        if (!msToken.isNullOrBlank()) params["msToken"] = msToken
        return params
    }

    private var mobileProbed = false

    /// 诊断：用手机 UA / 竖屏尺寸请求一次推荐流，看服务端是否下发竖屏推荐（日志 mfeed stats）。
    private fun probeMobileOnce() {
        if (mobileProbed) return
        mobileProbed = true
        val mobileUa = "Mozilla/5.0 (Linux; Android 14; 23116PN5BC Build/UKQ1.230804.001; wv) AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Chrome/130.0.6723.103 Mobile Safari/537.36"
        val p = buildFeedParams(count = 20, refreshIndex = 1)
        p["screen_width"] = "1080"
        p["screen_height"] = "1920"
        p["browser_name"] = "Chrome"
        p["browser_version"] = "130.0.6723.103"
        p["engine_version"] = "130.0.6723.103"
        p["browser_platform"] = "Linux armv8l"
        p["os_name"] = "Android"
        p["os_version"] = "14"
        p["platform"] = "Android"
        val query = encode(p)
        signer.sign(query, "", "/aweme/v1/web/tab/feed/", mobileUa) { bogus ->
            if (bogus.isBlank()) {
                log("mfeed sign blank")
                return@sign
            }
            executor.execute {
                try {
                    val url = "https://www.douyin.com/aweme/v1/web/tab/feed/?" + query +
                        "&a_bogus=" + URLEncoder.encode(bogus, "UTF-8")
                    val conn = openGet(url, "https://www.douyin.com/")
                    conn.setRequestProperty("user-agent", mobileUa)
                    val code = conn.responseCode
                    val stream = if (code in 200..299) conn.inputStream else conn.errorStream
                    val body = stream?.bufferedReader()?.use { it.readText() } ?: ""
                    conn.disconnect()
                    log("mfeed http=$code bodyLen=${body.length} head=${body.take(80)}")
                    if (code in 200..299 && body.isNotBlank()) logFeedStats("mfeed", body)
                } catch (t: Throwable) {
                    log("mfeed failed: ${t.message}")
                }
            }
        }
    }

    private var selfProbed = false

    /// 诊断：用当前 cookie 调 /aweme/v1/web/user/profile/self/，确认登录态是否真的有效。
    private fun probeSelfOnce() {
        if (selfProbed) return
        selfProbed = true
        val p = commonParams()
        signedRequest(
            "/aweme/v1/web/user/profile/self/",
            "https://www.douyin.com/",
            p,
            "self",
        ) { r ->
            r.getOrNull()?.let { body ->
                val b = try { JSONObject(body) } catch (_: Throwable) { null }
                val u = b?.optJSONObject("user")
                log("self code=${b?.optInt("status_code")} nick=${u?.optString("nickname")?.take(24)} uid=${u?.optString("uid")?.take(20)} hasUser=${u != null}")
            }
        }
    }
    private var tabProbed = false

    /// 诊断：UIFID 已就绪后，再试一次 tab/feed（账号推荐），看内容和之前是否不同。
    private fun probeTabOnce() {
        if (tabProbed) return
        tabProbed = true
        if (!(cookieMap().containsKey("UIFID") || cookieMap().containsKey("UIFID_TEMP"))) return
        val p = buildFeedParams(count = 20, refreshIndex = 1)
        signedRequest("/aweme/v1/web/tab/feed/", "https://www.douyin.com/?recommend=1", p, "recfeed") { r ->
            r.getOrNull()?.let { logFeedStats("recfeed", it) }
        }
    }
    private var chanProbed = false

    /// 诊断/能力探测：频道配置（/home/channel/setting/）与频道模块流（/aweme/v2/web/module/feed/）。
    private fun probeChannelOnce() {
        if (chanProbed) return
        chanProbed = true
        val p = commonParams()
        p["channel"] = "channel_pc_web"
        val cm = cookieMap()
        val webid = cm["webid"]?.takeIf { it.isNotEmpty() && it.all(Char::isDigit) }
        if (!webid.isNullOrBlank()) { p["webid"] = webid; p["globalwid"] = webid }
        p["cpu_core_num"] = "24"
        p["device_memory"] = "8"
        signedRequest("/aweme/v1/web/home/channel/setting/", "https://www.douyin.com/", p, "chan") { r ->
            val body = r.getOrNull()
            if (body == null) { log("chan failed ${r.exceptionOrNull()?.message?.take(120)}"); return@signedRequest }
            log("chan bodyLen=${body.length} body=${body.take(1300)}")
            probeModuleOnce(webid ?: "")
        }
    }

    private var moduleProbed = false

    private fun probeModuleOnce(webid: String) {
        if (moduleProbed) return
        moduleProbed = true
        val p = commonParams()
        p["module_id"] = "3003101"
        p["count"] = "20"
        p["filterGids"] = ""
        p["presented_ids"] = ""
        p["refresh_index"] = "1"
        p["refer_id"] = ""
        p["refer_type"] = "10"
        p["pull_type"] = "2"
        p["awemePcRecRawData"] = "{\"is_xigua_user\":0,\"danmaku_switch_status\":0,\"is_client\":false}"
        p["Seo-Flag"] = "0"
        p["install_time"] = System.currentTimeMillis().toString()
        p["tag_id"] = ""
        p["use_lite_type"] = "0"
        p["pre_log_id"] = ""
        p["pre_item_ids"] = ""
        p["pre_room_ids"] = ""
        p["xigua_user"] = "0"
        p["pc_libra_divert"] = "Windows"
        p["support_h265"] = "1"
        p["support_dash"] = "1"
        p["active_id"] = ""
        p["is_active_tab"] = "false"
        p["cpu_core_num"] = "24"
        p["device_memory"] = "8"
        if (webid.isNotEmpty()) { p["webid"] = webid; p["globalwid"] = webid }
        fun fire(tag: String, path: String, params: LinkedHashMap<String, String>, referer: String) {
            signedRequest(path, referer, params, tag) { r ->
                val body = r.getOrNull()
                if (body != null) {
                    log("$tag len=${body.length} head=${body.take(100)}")
                    if (body.trimStart().startsWith("{")) logFeedStats(tag, body)
                } else {
                    log("$tag failed ${r.exceptionOrNull()?.message?.take(100)}")
                }
            }
        }
        fire("modv2", "/aweme/v2/web/module/feed/", p, "https://www.douyin.com/channel/300204")
        val p1 = LinkedHashMap(p)
        p1["module_id"] = "300204"
        p1["channel_id"] = "300204"
        fire("modv1", "/aweme/v1/web/module/feed/", p1, "https://www.douyin.com/channel/300204")
        fire("chfeed1", "/aweme/v1/web/channel/feed/", p1, "https://www.douyin.com/channel/300204")
        fire("chfeed2", "/aweme/v2/web/channel/feed/", p1, "https://www.douyin.com/channel/300204")
        val tabp = buildFeedParams(count = 20, refreshIndex = 1)
        tabp["channel_id"] = "300204"
        tabp["module_id"] = "300204"
        fire("tabch", "/aweme/v1/web/tab/feed/", tabp, "https://www.douyin.com/channel/300204")
    }
    private var favProbed = false

    /// 诊断：拉当前账号的收藏（喜欢）列表，再拿第一条做种子拉 related，看账号兴趣和相似推荐。
    private fun probeFavoriteOnce() {
        if (favProbed) return
        favProbed = true
        val p = commonParams()
        signedRequest("/aweme/v1/web/user/profile/self/", "https://www.douyin.com/", p, "self") { r ->
            val u = try { JSONObject(r.getOrNull() ?: "{}").optJSONObject("user") } catch (_: Throwable) { null }
            val sec = u?.optString("sec_uid") ?: ""
            log("self secLen=${sec.length} sec=${sec.take(24)}")
            if (sec.isEmpty()) return@signedRequest
            val fp = commonParams()
            fp["sec_user_id"] = sec
            fp["count"] = "20"
            fp["max_cursor"] = "0"
            fp["min_cursor"] = "0"
            fp["whale_cut_token"] = ""
            fp["cut_version"] = "1"
            fp["publish_video_strategy_type"] = "2"
            signedRequest("/aweme/v1/web/aweme/favorite/", "https://www.douyin.com/", fp, "fav") { fr ->
                val fb = fr.getOrNull() ?: return@signedRequest
                logFeedStats("fav", fb)
                val list = try { JSONObject(fb).optJSONArray("aweme_list") } catch (_: Throwable) { null }
                var seed = ""
                if (list != null) {
                    for (i in 0 until list.length()) {
                        val o = list.optJSONObject(i) ?: continue
                        val id = o.optString("aweme_id")
                        if (id.isNotEmpty()) { seed = id; break }
                    }
                }
                log("fav seed=$seed")
                if (seed.isNotEmpty()) {
                    val rp = commonParams()
                    rp["aweme_id"] = seed
                    rp["count"] = "20"
                    rp["filterGids"] = ""
                    rp["awemePcRecRawData"] = "{\"is_client\":true}"
                    rp["sub_channel_id"] = "3"
                    rp["Seo-Flag"] = "0"
                    rp["refresh_index"] = "1"
                    signedRequest("/aweme/v1/web/aweme/related/", "https://www.douyin.com/?recommend=1", rp, "related") { rr ->
                        rr.getOrNull()?.let { rb -> logFeedStats("related", rb) }
                    }
                }
            }
        }
    }
    private var beautyProbed = false

    /// 诊断：用当前账号 Cookie 搜一次「美女」，看结果条数/竖屏占比（日志 sfeed stats）。
    private fun probeBeautyOnce() {
        if (beautyProbed) return
        beautyProbed = true
        // 参数对齐 myDV 的 g()（/aweme/v1/web/search/item/ 视频搜索）
        val p = commonParams()
        p["search_channel"] = "aweme_video_web"
        p["enable_history"] = "1"
        p["keyword"] = "美女"
        p["search_source"] = "normal_search"
        p["query_correct_type"] = "1"
        p["is_filter_search"] = "0"
        p["from_group_id"] = ""
        p["disable_rs"] = "0"
        p["offset"] = "0"
        p["count"] = "20"
        p["need_filter_settings"] = "1"
        p["list_type"] = "single"
        p["pc_search_top_1_params"] = "{\"enable_ai_search_top_1\":1}"
        signedRequest(
            "/aweme/v1/web/search/item/",
            "https://www.douyin.com/search/美女?type=video",
            p,
            "sfeed",
        ) { r ->
            if (r.isSuccess) r.getOrNull()?.let { logFeedStats("sfeed", it) }
        }
    }
    private fun mobileId(key: String): String {
        val cur = prefs.getString(key, "") ?: ""
        if (cur.length == 16 && cur.all { it.isDigit() }) return cur
        val v = (((SecureRandom().nextLong() ushr 1) % 9000000000000000L) + 1000000000000000L).toString()
        prefs.edit().putString(key, v).apply()
        return v
    }

    private fun sanitizeAscii(s: String?): String =
        (s ?: "").filter { it.code in 0x20..0x7e }.trim()

    /// 移动端推荐流 /aweme/v2/feed/（myDV 的 m0 同款参数）：device_platform=android、aid=1128、
    /// version_code=391000、refresh_index、cold_start/refer/pull_type、aweme_rec_raw_data、filterGids/presented_ids，
    /// 用 a_bogus 签名（与网页接口同一套 signer），走 aweme.snssdk.com。
    fun fetchMobileFeed(
        refreshIndex: Int,
        ids: List<String>,
        count: Int = 10,
        callback: (Result<String>) -> Unit,
    ) {
        executor.execute {
            try {
                val ff = refreshIndex.coerceAtLeast(1)
                val first = ff == 1
                val model = sanitizeAscii(Build.MODEL).ifEmpty { "Pixel 10 Pro" }
                val osVer = sanitizeAscii(Build.VERSION.RELEASE).ifEmpty { "16" }
                val joined = ids.takeLast(10).joinToString(",")
                val rawData = if (first) {
                    "{\"is_client\":false,\"ff_danmaku_status\":1,\"danmaku_switch_status\":1,\"is_dash_user\":1,\"related_recommend\":1,\"is_xigua_user\":0,\"live_insert_type\":0,\"insert_ads\":0}"
                } else {
                    "{\"videoPrefer\":{\"fsn\":[],\"like\":[\"$joined\"],\"halfMin\":[\"$joined\"],\"min\":[\"$joined\"],\"collected\":[],\"skip\":[],\"complete_play\":[]},\"is_client\":false,\"ff_danmaku_status\":1,\"danmaku_switch_status\":1,\"is_dash_user\":1,\"related_recommend\":1,\"is_xigua_user\":0,\"live_insert_type\":0,\"insert_ads\":0}"
                }
                val p = linkedMapOf(
                    "device_platform" to "android",
                    "aid" to "1128",
                    "channel" to "douyin",
                    "version_code" to "391000",
                    "version_name" to "39.10.0",
                    "device_type" to model,
                    "os_version" to osVer,
                    "os_api" to Build.VERSION.SDK_INT.toString(),
                    "language" to "zh",
                    "count" to count.coerceIn(10, 20).toString(),
                    "refresh_index" to ff.toString(),
                    "device_id" to mobileId("mobile_feed_device_id"),
                    "install_id" to mobileId("mobile_feed_install_id"),
                    "cookie_enabled" to "true",
                    "downlink" to "10",
                    "cold_start" to if (first) "1" else "0",
                    "refer" to "1",
                    "pull_type" to if (first) "2" else "0",
                    "aweme_rec_raw_data" to rawData,
                )
                if (joined.isNotEmpty()) {
                    p["filterGids"] = joined
                    p["presented_ids"] = joined
                }
                val query = encode(p)
                val path = "/aweme/v1/feed/"
                val mobileUa = "com.ss.android.ugc.aweme/391000 (Linux; U; Android $osVer; zh_CN; $model)"
                signer.sign(query, "", path, userAgent) { bogus ->
                    if (bogus.isBlank()) {
                        post(callback, Result.failure(IllegalStateException("a_bogus 生成失败")))
                        return@sign
                    }
                    executor.execute {
                        try {
                            val reqStart = System.currentTimeMillis()
                            val url = "https://aweme.snssdk.com" + path + "?" + query +
                                "&a_bogus=" + URLEncoder.encode(bogus, "UTF-8")
                            val conn = (URL(url).openConnection() as HttpURLConnection).apply {
                                requestMethod = "GET"
                                connectTimeout = 12000
                                readTimeout = 15000
                                setRequestProperty("User-Agent", mobileUa)
                                setRequestProperty("Accept", "*/*")
                                setRequestProperty("Accept-Language", "zh-CN,zh;q=0.9")
                                val c = cookie
                                if (c.isNotEmpty()) setRequestProperty("Cookie", c)
                            }
                            val code = conn.responseCode
                            val stream = if (code in 200..299) conn.inputStream else conn.errorStream
                            val raw = stream?.use { it.readBytes() } ?: ByteArray(0)
                            conn.disconnect()
                            // 服务端返回 gzip 压缩的 JSON（OkHttp 会自动解压，HttpURLConnection 不会），这里手动解。
                            val bytes = if (raw.size >= 2 && raw[0] == 0x1f.toByte() && raw[1] == 0x8b.toByte()) {
                                try {
                                    java.util.zip.GZIPInputStream(java.io.ByteArrayInputStream(raw)).use { it.readBytes() }
                                } catch (_: Throwable) {
                                    raw
                                }
                            } else raw
                            val body = String(bytes, Charsets.UTF_8)
                            log("mfeedv2 http=$code raw=${raw.size} dec=${body.length} took=${System.currentTimeMillis() - reqStart}ms head=${body.take(120)}")
                            if (code !in 200..299 || body.isBlank()) {
                                post(callback, Result.failure(IllegalStateException("移动推荐 HTTP $code: ${body.take(120)}")))
                            } else {
                                logFeedStats("mfeedv2", body)
                                post(callback, Result.success(body))
                            }
                        } catch (t: Throwable) {
                            post(callback, Result.failure(t))
                        }
                    }
                }
            } catch (t: Throwable) {
                post(callback, Result.failure(t))
            }
        }
    }
    /**
     * 推荐流：/aweme/v1/web/tab/feed/（参数对齐 myDV 的 z0），按当前登录账号下发；
     * 带上最近观看/点赞过的 aweme_id 作为 videoPrefer 偏好信号。
     */
    /// 推荐流入口：优先移动端 /aweme/v2/feed/（账号个性化推荐），失败再退回网页 follow/feed + tab/feed 兜底。
    fun fetchFeed(
        count: Int,
        refreshIndex: Int,
        cursor: String,
        watchIds: List<String> = emptyList(),
        likeIds: List<String> = emptyList(),
        callback: (Result<String>) -> Unit,
    ) {
        // 首次冷启动不带 filterGids（与 myDV 一致），后续页带已展示/看过的 id 做去重与偏好。
        val ids = if (refreshIndex <= 1) {
            emptyList()
        } else {
            (shownSnapshot().takeLast(10) + watchIds + likeIds).distinct().take(10)
        }
        fetchMobileFeed(refreshIndex.coerceAtLeast(1), ids, count) { mr ->
            val body = mr.getOrNull()
            var has = 0
            if (body != null) {
                try {
                    has = JSONObject(body).optJSONArray("aweme_list")?.length() ?: 0
                } catch (_: Throwable) {
                    has = 0
                }
            }
            if (has > 0) {
                rememberShown(body!!)
                callback(mr)
            } else {
                log("mfeedv2 empty/fallback err=${mr.exceptionOrNull()?.message?.take(160)}")
                fetchWebFeed(count, refreshIndex, cursor, watchIds, likeIds, callback)
            }
        }
    }

    private fun fetchWebFeed(
        count: Int,
        refreshIndex: Int,
        cursor: String,
        watchIds: List<String> = emptyList(),
        likeIds: List<String> = emptyList(),
        callback: (Result<String>) -> Unit,
    ) {
        executor.execute {
            try {
                bootstrapCookiesIfNeeded()
                // 账号内容流：主源 /aweme/v1/web/follow/feed/（登录态下竖屏+图集占比高）；
                // tab/feed 桌面推荐实测每页只回 2~6 条、几乎全横屏且无图集，仅作兜底。
                val ff = refreshIndex.coerceAtLeast(1)
                // 参数对齐 myDV：带 cursor/level/pull_type/aweme_ids/room_ids/pc_client_type，
                // 不带 refresh_index / update_version_code（带了会导致 cursor 不前进、反复返回同一页）。
                val params = commonParams()
                params.remove("update_version_code")
                params["cursor"] = cursor.ifBlank { "0" }
                params["refresh_index"] = ff.toString()
                params["level"] = "0"
                params["count"] = count.toString()
                params["pull_type"] = "0"
                params["aweme_ids"] = ""
                params["room_ids"] = ""
                params["pc_client_type"] = "3"
                params["support_h265"] = "0"
                params["webcast_sdk_version"] = "170400"
                params["webcast_version_code"] = "170400"
                signedRequest(
                    "/aweme/v1/web/follow/feed/",
                    "https://www.douyin.com/follow",
                    params,
                    "follow",
                ) follow@{ res ->
                    val body = res.getOrNull()
                    val trimmed = body?.trim() ?: ""
                    if (trimmed.startsWith("blocked")) {
                        log("follow blocked login=${hasLogin()} uifid=${cookieMap().containsKey("UIFID")}")
                        callback(
                            Result.failure(
                                IllegalStateException(
                                    if (hasLogin())
                                        "抖音拒绝了本次请求（Cookie 可能已失效或缺少 UIFID）：请到「设置 → 抖音登录」重新登录一次。"
                                    else
                                        "尚未登录抖音：请点下方「填写 Cookie」→「抖音网页登录」，登录后再刷推荐流。",
                                ),
                            ),
                        )
                        return@follow
                    }
                    var hasData = 0
                    if (body != null) {
                        logFeedStats("follow", body)
                        try {
                            hasData = JSONObject(body).optJSONArray("data")?.length() ?: 0
                        } catch (_: Throwable) {
                            hasData = 0
                        }
                        if (hasData > 0) rememberShown(body)
                    }
                    if (hasData > 0) {
                        callback(res)
                    } else {
                        // 兜底：桌面网页推荐 /aweme/v1/web/tab/feed/（参数对齐 myDV 的 z0，含近期观看偏好）。
                        val shown = shownSnapshot()
                        val fb = buildFeedParams(
                            count = count,
                            refreshIndex = ff,
                            filterGids = shown.takeLast(20).joinToString(","),
                            watchIds = watchIds,
                            likeIds = likeIds,
                            pullType = if (ff > 1) 1 else 0,
                            viewCount = shown.size,
                        )
                        signedRequest(
                            "/aweme/v1/web/tab/feed/",
                            "https://www.douyin.com/?recommend=1",
                            fb,
                            "feed",
                        ) { r2 ->
                            if (r2.isSuccess) r2.getOrNull()?.let {
                                logFeedStats("feed", it)
                                rememberShown(it)
                            }
                            callback(r2)
                        }
                    }
                }
            } catch (t: Throwable) {
                post(callback, Result.failure(t))
            }
        }
    }

    /**
     * 诊断用（第二轮）：桌面网页推荐流只有横屏，试试别的入口能不能拿到竖屏视频：
     * channel_web / module feed / related / search / follow。日志行首 probe2-。
     */
    fun probeFeed(awemeId: String) {
        main.post { probeNext(0, awemeId) }
    }

    private data class ProbeVariant(
        val name: String,
        val path: String,
        val referer: String,
        val params: LinkedHashMap<String, String>,
        val searchMode: Boolean = false,
    )

    private fun probeNext(index: Int, awemeId: String) {
        val variants = ArrayList<ProbeVariant>()
        run {
            val p = buildFeedParams(20, 1)
            p["channel"] = "channel_web"
            variants.add(
                ProbeVariant(
                    "channel-web",
                    "/aweme/v1/web/tab/feed/",
                    "https://www.douyin.com/?recommend=1",
                    p,
                ),
            )
        }
        run {
            val p = commonParams()
            p["module_id"] = "300203"
            p["count"] = "20"
            p["refresh_index"] = "1"
            p["filterGids"] = ""
            p["video_type_select"] = "1"
            variants.add(
                ProbeVariant(
                    "module-300203",
                    "/aweme/v2/web/module/feed/",
                    "https://www.douyin.com/channel/300203",
                    p,
                ),
            )
        }
        if (awemeId.isNotBlank()) {
            val p = commonParams()
            p["aweme_id"] = awemeId
            p["filterGids"] = ""
            p["count"] = "20"
            p["refresh_index"] = "1"
            variants.add(
                ProbeVariant(
                    "related",
                    "/aweme/v1/web/aweme/related/",
                    "https://www.douyin.com/video/$awemeId",
                    p,
                ),
            )
        }
        run {
            val p = commonParams()
            p["search_channel"] = "aweme_video_web"
            p["enable_history"] = "1"
            p["keyword"] = "美食"
            p["search_source"] = "normal_search"
            p["query_correct_type"] = "1"
            p["is_filter_search"] = "0"
            p["from_group_id"] = ""
            p["offset"] = "0"
            p["count"] = "10"
            p["need_filter_settings"] = "1"
            p["list_type"] = "single"
            variants.add(
                ProbeVariant(
                    "search",
                    "/aweme/v1/web/general/search/single/",
                    "https://www.douyin.com/search/美食",
                    p,
                    searchMode = true,
                ),
            )
        }
        run {
            val p = commonParams()
            p["count"] = "20"
            p["refresh_index"] = "1"
            variants.add(
                ProbeVariant(
                    "follow",
                    "/aweme/v1/web/follow/feed/",
                    "https://www.douyin.com/follow",
                    p,
                ),
            )
        }
        if (index >= variants.size) return
        val v = variants[index]
        signedRequest(v.path, v.referer, v.params, "probe2-${v.name}") { res ->
            val body = res.getOrNull()
            if (body != null) {
                if (v.searchMode) {
                    logSearchStats("probe2-${v.name}", body)
                } else {
                    logFeedStats("probe2-${v.name}", body)
                }
            } else {
                log("probe2-${v.name} failed: ${res.exceptionOrNull()?.message?.take(160)}")
            }
            probeNext(index + 1, awemeId)
        }
    }

    private fun logFeedStats(tag: String, body: String) {
        try {
            val root = JSONObject(body)
            val awemes = ArrayList<JSONObject>()
            val list = root.optJSONArray("aweme_list")
            if (list != null) {
                for (i in 0 until minOf(list.length(), 40)) {
                    list.optJSONObject(i)?.let { awemes.add(it) }
                }
            } else {
                val data = root.optJSONArray("data")
                if (data != null) {
                    for (i in 0 until minOf(data.length(), 40)) {
                        val o = data.optJSONObject(i) ?: continue
                        val aw = o.optJSONObject("aweme") ?: o.optJSONObject("aweme_info") ?: continue
                        awemes.add(aw)
                    }
                }
            }
            var portrait = 0
            var measured = 0
            var galleries = 0
            val dims = ArrayList<String>()
            var rawAd = 0
            var isAds = 0
            var adSource = 0
            var promotions = 0
            var commerce = 0
            val types = HashSet<String>()
            val likes = ArrayList<Int>()
            val ids = ArrayList<String>()
            for (aw in awemes) {
                aw.optJSONObject("statistics")?.let { likes.add(it.optInt("digg_count")) }
                if (ids.size < 6) ids.add(aw.optString("aweme_id"))
                val imgArr = aw.optJSONArray("images")
                if (imgArr != null && imgArr.length() > 0) galleries++
                val v = aw.optJSONObject("video")
                if (v != null) {
                    val w = v.optInt("width")
                    val h = v.optInt("height")
                    if (w > 0 && h > 0) {
                        measured++
                        if (h > w) portrait++
                        if (dims.size < 10) dims.add("${w}x${h}")
                    }
                }
                val rawAdV = aw.opt("raw_ad_data")
                if (rawAdV != null && rawAdV.toString() != "null" && rawAdV.toString() != "{}") rawAd++
                val isAdsV = aw.opt("is_ads")
                if (isAdsV == true || isAdsV == 1 || isAdsV == "1") isAds++
                val adSrc = aw.opt("ad_aweme_source")
                if (adSrc != null && adSrc.toString() != "null" && adSrc.toString() != "0") adSource++
                val promo = aw.optJSONArray("promotions")
                if (promo != null && promo.length() > 0) promotions++
                if (aw.optJSONObject("commerce_info") != null) commerce++
                types.add(aw.optString("aweme_type"))
            }
            log(
                "$tag stats videos=${awemes.size} galleries=$galleries measured=$measured portrait=$portrait " +
                    "cursor=${root.optString("cursor")} hasMore=${root.optInt("has_more")} dims=$dims",
            )
            val adSamples = ArrayList<String>()
            for (aw in awemes) {
                val src = aw.opt("ad_aweme_source")
                if (src != null && src.toString() != "null" && src.toString() != "0") {
                    adSamples.add("src=$src desc=${aw.optString("desc").take(24)}")
                }
            }
            log("$tag adscan rawAd=$rawAd isAds=$isAds adSource=$adSource promotions=$promotions commerce=$commerce types=$types")
            val descs = awemes.take(4).map { it.optString("desc").take(18) }
            log("$tag likes=$likes ids=$ids descs=$descs")
            try {
                val first = awemes.firstOrNull()
                val v = first?.optJSONObject("video")
                val pa = v?.optJSONObject("play_addr")?.optJSONArray("url_list")
                val urls = ArrayList<String>()
                if (pa != null) {
                    for (i in 0 until minOf(pa.length(), 5)) {
                        val u = pa.optString(i)
                        urls.add(u.substringBefore('?').takeLast(60))
                    }
                }
                log("$tag playUrls=${urls}")
            } catch (_: Throwable) {}
            if (adSamples.isNotEmpty()) log("$tag adsamples $adSamples")
        } catch (t: Throwable) {
            log("$tag stats failed: ${t.message}")
        }
    }
    private fun logSearchStats(tag: String, body: String) {
        try {
            val arr = JSONObject(body).optJSONArray("data")
            var portrait = 0
            var measured = 0
            val dims = ArrayList<String>()
            var n = 0
            if (arr != null) {
                n = arr.length()
                for (i in 0 until minOf(arr.length(), 30)) {
                    val o = arr.optJSONObject(i) ?: continue
                    val aw = o.optJSONObject("aweme_info") ?: continue
                    val v = aw.optJSONObject("video") ?: continue
                    val w = v.optInt("width")
                    val h = v.optInt("height")
                    if (w <= 0 || h <= 0) continue
                    measured++
                    if (h > w) portrait++
                    if (dims.size < 6) dims.add("${w}x${h}")
                }
            }
            log("$tag search n=$n measured=$measured portrait=$portrait dims=$dims")
        } catch (t: Throwable) {
            log("$tag search stats failed: ${t.message}")
        }
    }

    /** POST 版签名请求（点赞 / 评论 / 不感兴趣等互动接口用），body 为 x-www-form-urlencoded。 */
    private fun signedPost(
        path: String,
        referer: String,
        params: LinkedHashMap<String, String>,
        body: String,
        tag: String,
        callback: (Result<String>) -> Unit,
    ) {
        val query = encode(params)
        signer.sign(query, body, path, userAgent) { bogus ->
            if (bogus.isBlank()) {
                post(callback, Result.failure(IllegalStateException("a_bogus 生成失败（签名脚本未就绪）")))
                return@sign
            }
            val url = "https://www.douyin.com" + path + "?" + query +
                "&a_bogus=" + URLEncoder.encode(bogus, "UTF-8")
            executor.execute {
                val result = try {
                    val conn = openGet(url, referer, "POST", path)
                    conn.doOutput = true
                    conn.setRequestProperty("content-type", "application/x-www-form-urlencoded; charset=UTF-8")
                    conn.outputStream.use { it.write(body.toByteArray(Charsets.UTF_8)) }
                    val code = conn.responseCode
                    val stream = if (code in 200..299) conn.inputStream else conn.errorStream
                    val resp = stream?.bufferedReader()?.use { it.readText() } ?: ""
                    conn.disconnect()
                    log("$tag post http=$code bodyLen=${resp.length} head=${resp.take(320)}")
                    if (code !in 200..299) {
                        Result.failure(IllegalStateException("HTTP $code: ${resp.take(200)}"))
                    } else if (resp.isBlank()) {
                        Result.failure(IllegalStateException("HTTP $code 但响应为空（可能被风控/缺互动凭据）"))
                    } else {
                        Result.success(resp)
                    }
                } catch (t: Throwable) {
                    Result.failure(t)
                }
                post(callback, result)
            }
        }
    }

    // ---------- 不感兴趣 / 点赞 / 评论 / 评论点赞（互动接口，需要登录态或互动安全凭据才生效） ----------
    fun dislikeAweme(awemeId: String, callback: (Result<String>) -> Unit) {
        executor.execute {
            try {
                val params = commonParams()
                params["aweme_id"] = awemeId
                signedPost(
                    "/aweme/v1/web/commit/dislike/item/",
                    "https://www.douyin.com/?recommend=1",
                    params,
                    encode(linkedMapOf("aweme_id" to awemeId)),
                    "dislike",
                ) { res -> callback(res) }
            } catch (t: Throwable) {
                post(callback, Result.failure(t))
            }
        }
    }

    fun diggAweme(awemeId: String, digg: Boolean, callback: (Result<String>) -> Unit) {
        executor.execute {
            try {
                val params = commonParams()
                params["aweme_id"] = awemeId
                signedPost(
                    "/aweme/v1/web/commit/item/digg/",
                    "https://www.douyin.com/",
                    params,
                    encode(linkedMapOf("aweme_id" to awemeId, "type" to (if (digg) "1" else "0"))),
                    "digg",
                ) { res -> callback(res) }
            } catch (t: Throwable) {
                post(callback, Result.failure(t))
            }
        }
    }

    /// 关注 / 取消关注作者：/aweme/v1/web/commit/follow/user/（POST 体 type=1|0 + user_id）。
    fun followUser(userId: String, follow: Boolean, callback: (Result<String>) -> Unit) {
        executor.execute {
            try {
                val params = commonParams()
                val uifid = cookieMap()["UIFID"] ?: cookieMap()["UIFID_TEMP"]
                if (!uifid.isNullOrBlank()) params["uifid"] = uifid
                signedPost(
                    "/aweme/v1/web/commit/follow/user/",
                    "https://www.douyin.com/user/self",
                    params,
                    encode(linkedMapOf("type" to (if (follow) "1" else "0"), "user_id" to userId)),
                    "follow",
                ) { res -> callback(res) }
            } catch (t: Throwable) {
                post(callback, Result.failure(t))
            }
        }
    }

    fun publishComment(
        awemeId: String,
        text: String,
        replyId: String,
        replyToReplyId: String,
        callback: (Result<String>) -> Unit,
    ) {
        executor.execute {
            try {
                // 按网页版评论发布参数补齐：
                // params: app_name=aweme / enter_from=discover / previous_page=discover；
                // body: reply_id, reply_to_reply_id, aweme_id, text, text_extra=[],
                //       comment_send_celltime=0, comment_video_celltime=0；referer 用 discover?modal_id。
                val params = commonParams()
                params["aweme_id"] = awemeId
                params["app_name"] = "aweme"
                params["enter_from"] = "discover"
                params["previous_page"] = "discover"
                signedPost(
                    "/aweme/v1/web/comment/publish",
                    "https://www.douyin.com/discover?modal_id=$awemeId",
                    params,
                    encode(
                        linkedMapOf(
                            "reply_id" to replyId.ifEmpty { "0" },
                            "reply_to_reply_id" to replyToReplyId.ifEmpty { "0" },
                            "aweme_id" to awemeId,
                            "text" to text,
                            "text_extra" to "[]",
                            "comment_send_celltime" to "0",
                            "comment_video_celltime" to "0",
                        ),
                    ),
                    "publishComment",
                ) { res -> callback(res) }
            } catch (t: Throwable) {
                post(callback, Result.failure(t))
            }
        }
    }

    fun diggComment(awemeId: String, commentId: String, digg: Boolean, callback: (Result<String>) -> Unit) {
        executor.execute {
            try {
                val params = commonParams()
                params["aweme_id"] = awemeId
                params["comment_id"] = commentId
                signedPost(
                    "/aweme/v1/web/comment/digg/",
                    "https://www.douyin.com/video/$awemeId",
                    params,
                    encode(
                        linkedMapOf(
                            "aweme_id" to awemeId,
                            "comment_id" to commentId,
                            "type" to (if (digg) "1" else "0"),
                        ),
                    ),
                    "diggComment",
                ) { res -> callback(res) }
            } catch (t: Throwable) {
                post(callback, Result.failure(t))
            }
        }
    }

    // ---------- 作者主页资料 /aweme/v1/web/user/profile/other/ ----------
    fun fetchUserProfile(secUid: String, callback: (Result<String>) -> Unit) {
        executor.execute {
            try {
                val params = commonParams()
                params["sec_user_id"] = secUid
                params["source"] = "channel_pc_web"
                params["publish_video_strategy_type"] = "2"
                params["personal_center_strategy"] = "1"
                signedRequest(
                    "/aweme/v1/web/user/profile/other/",
                    "https://www.douyin.com/user/$secUid",
                    params,
                    "userProfile",
                ) { res -> callback(res) }
            } catch (t: Throwable) {
                post(callback, Result.failure(t))
            }
        }
    }

    // ---------- 作者作品列表 /aweme/v1/web/aweme/post/ ----------
    fun fetchUserPosts(secUid: String, maxCursor: Long, count: Int, callback: (Result<String>) -> Unit) {
        executor.execute {
            try {
                val params = commonParams()
                params["sec_user_id"] = secUid
                params["count"] = count.coerceIn(5, 30).toString()
                params["max_cursor"] = maxCursor.toString()
                params["locate_query"] = "false"
                params["show_live_replay_strategy"] = "1"
                params["need_time_list"] = if (maxCursor == 0L) "1" else "0"
                params["time_list_query"] = "0"
                params["whale_cut_token"] = ""
                params["cut_version"] = "1"
                params["publish_video_strategy_type"] = "2"
                params["from_user_page"] = "0"
                params["version_code"] = "290100"
                params["version_name"] = "29.1.0"
                signedRequest(
                    "/aweme/v1/web/aweme/post/",
                    "https://www.douyin.com/user/$secUid",
                    params,
                    "userPosts",
                ) { res -> callback(res) }
            } catch (t: Throwable) {
                post(callback, Result.failure(t))
            }
        }
    }

    // ---------- 作品详情 /aweme/v1/web/aweme/detail/（播放历史重播时重新拿播放地址） ----------
    fun fetchAwemeDetail(awemeId: String, callback: (Result<String>) -> Unit) {
        executor.execute {
            try {
                bootstrapCookiesIfNeeded()
                val params = commonParams()
                params["aweme_id"] = awemeId
                params["source"] = "aweme_detail"
                val ms = cookieMap()["msToken"]
                if (!ms.isNullOrBlank()) params["msToken"] = ms
                signedRequest(
                    "/aweme/v1/web/aweme/detail/",
                    "https://www.douyin.com/",
                    params,
                    "detail",
                ) { res -> callback(res) }
            } catch (t: Throwable) {
                post(callback, Result.failure(t))
            }
        }
    }

    // ---------- 评论列表 /aweme/v1/web/comment/list/ ----------
    fun fetchComments(awemeId: String, cursor: Int, count: Int, callback: (Result<String>) -> Unit) {
        executor.execute {
            try {
                bootstrapCookiesIfNeeded()
                val params = commonParams()
                params["aweme_id"] = awemeId
                params["cursor"] = cursor.toString()
                params["count"] = count.toString()
                params["item_type"] = "0"
                params["insert_ids"] = ""
                params["whale_cut_token"] = ""
                params["cut_version"] = "1"
                params["rcFT"] = ""
                signedRequest(
                    "/aweme/v1/web/comment/list/",
                    "https://www.douyin.com/video/$awemeId",
                    params,
                    "comments",
                ) { res ->
                    if (res.isSuccess) res.getOrNull()?.let { logCommentStats("comments", it) }
                    callback(res)
                }
            } catch (t: Throwable) {
                post(callback, Result.failure(t))
            }
        }
    }

    // ---------- 评论回复 /aweme/v1/web/comment/list/reply/ ----------
    fun fetchReplies(
        awemeId: String,
        commentId: String,
        cursor: Int,
        count: Int,
        callback: (Result<String>) -> Unit,
    ) {
        executor.execute {
            try {
                val params = commonParams()
                params["item_id"] = commentId
                params["comment_id"] = commentId
                params["aweme_id"] = awemeId
                params["cursor"] = cursor.toString()
                params["count"] = count.toString()
                params["item_type"] = "0"
                params["insert_ids"] = ""
                params["whale_cut_token"] = ""
                params["cut_version"] = "1"
                params["rcFT"] = ""
                signedRequest(
                    "/aweme/v1/web/comment/list/reply/",
                    "https://www.douyin.com/video/$awemeId",
                    params,
                    "replies",
                ) { res ->
                    if (res.isSuccess) res.getOrNull()?.let { logCommentStats("replies", it) }
                    callback(res)
                }
            } catch (t: Throwable) {
                post(callback, Result.failure(t))
            }
        }
    }

    // ---------- 弹幕 /aweme/v1/web/danmaku/get_v2/ ----------
    fun fetchDanmaku(awemeId: String, durationMs: Long, callback: (Result<String>) -> Unit) {
        executor.execute {
            try {
                val params = commonParams()
                params["aweme_id"] = awemeId
                params["cursor"] = "0"
                params["count"] = "200"
                params["item_type"] = "0"
                params["duration"] = if (durationMs > 0) durationMs.toString() else "0"
                signedRequest(
                    "/aweme/v1/web/danmaku/get_v2/",
                    "https://www.douyin.com/video/$awemeId",
                    params,
                    "danmaku",
                ) { res ->
                    val body = res.getOrNull()
                    if (body != null) {
                        try {
                            val root = JSONObject(body)
                            val keys = root.keys().asSequence().joinToString(",")
                            val dl = root.optJSONArray("danmaku_list")
                            val dn = dl?.length() ?: 0
                            log("danmaku keys=$keys len=${body.length} n=$dn")
                            if (dl != null && dn > 0) {
                                log("danmaku sample=${dl.opt(0).toString().take(320)}")
                            }
                        } catch (_: Throwable) {
                        }
                    }
                    callback(res)
                }
            } catch (t: Throwable) {
                post(callback, Result.failure(t))
            }
        }
    }
    // ---------- 网页版表情列表 /aweme/v1/web/emoji/list/ ----------
    fun fetchEmojiList(callback: (Result<String>) -> Unit) {
        executor.execute {
            try {
                val params = commonParams()
                signedRequest(
                    "/aweme/v1/web/emoji/list/",
                    "https://www.douyin.com/",
                    params,
                    "emoji",
                ) { res ->
                    val body = res.getOrNull()
                    if (body != null) {
                        try {
                            val root = JSONObject(body)
                            val keys = root.keys().asSequence().joinToString(",")
                            val arr = root.optJSONArray("emoji_list")
                                ?: root.optJSONArray("emojis")
                                ?: root.optJSONArray("data")
                            log("emoji keys=$keys len=${body.length} n=${arr?.length() ?: 0}")
                        } catch (_: Throwable) {
                        }
                    }
                    callback(res)
                }
            } catch (t: Throwable) {
                post(callback, Result.failure(t))
            }
        }
    }

    private fun logCommentStats(tag: String, body: String) {
        try {
            val obj = JSONObject(body)
            val arr = obj.optJSONArray("comments")
            val first = arr?.optJSONObject(0)
            log(
                "$tag total=${obj.optInt("total")} hasMore=${obj.optInt("has_more")} cursor=${obj.optInt("cursor")} n=${arr?.length() ?: 0} keys=${first?.keys()?.asSequence()?.joinToString(",") ?: ""}",
            )
        } catch (t: Throwable) {
            log("$tag parse failed: ${t.message}")
        }
    }

    private fun logFirstVideoUrls(body: String) {
        try {
            val arr = JSONObject(body).optJSONArray("aweme_list") ?: return
            if (arr.length() == 0) return
            val video = arr.getJSONObject(0).optJSONObject("video") ?: return
            val urls = video.optJSONObject("play_addr")?.optJSONArray("url_list")
            val list = ArrayList<String>()
            if (urls != null) for (i in 0 until minOf(urls.length(), 3)) list.add(urls.optString(i).take(160))
            log("play_addr urls=$list")
            val gears = ArrayList<String>()
            val br = video.optJSONArray("bit_rate")
            if (br != null) {
                for (i in 0 until minOf(br.length(), 8)) {
                    val g = br.optJSONObject(i) ?: continue
                    gears.add("${g.optString("gear_name")}:${g.optInt("bit_rate")}")
                }
            }
            log("bit_rate gears=$gears")
        } catch (t: Throwable) {
            log("logFirstVideoUrls failed: ${t.message}")
        }
    }

    private fun <T> post(callback: (T) -> Unit, value: T) {
        main.post { callback(value) }
    }

    companion object {
        private const val TAG = "qingyuDouyin"
    }
}
