package xdc.sohoad.xx.qingyu.douyin

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.util.concurrent.Executors

/**
 * 抖音 Web 直连接口（网页版接口）：公共参数 / Chrome 头部 / a_bogus / cookie 引导。
 */
class DouyinClient(context: Context) {

    private val appContext = context.applicationContext
    private val prefs = appContext.getSharedPreferences("douyin_auth", Context.MODE_PRIVATE)
    private val signer = DouyinSigner(appContext)
    private val executor = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    private val userAgent =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/155.0.0.0 Safari/537.36"

    private fun log(msg: String) = Log.i(TAG, msg)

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

    private fun bootstrapCookiesIfNeeded() {
        // 需要 ttwid + Uifid（aweme/detail 这类接口缺 Uifid 会被 Argus 拦成 403）。
        val cm = cookieMap()
        val hasUifid = cm.containsKey("UIFID") || cm.containsKey("UIFID_TEMP")
        if (cookie.contains("ttwid=") && hasUifid) return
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
            val c = cookie
            if (c.isNotEmpty()) setRequestProperty("Cookie", c)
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
                    val conn = openGet(url, referer)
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

    /// 是否登录：Cookie 里带 sessionid / sessionid_ss / sid_tt。
    fun hasLogin(): Boolean {
        val m = cookieMap()
        return !(m["sessionid"].isNullOrBlank() &&
            m["sessionid_ss"].isNullOrBlank() &&
            m["sid_tt"].isNullOrBlank())
    }

    // ---------- 推荐流 /aweme/v1/web/tab/feed/ ----------
    private fun buildFeedParams(count: Int, refreshIndex: Int): LinkedHashMap<String, String> {
        val params = commonParams()
        params["filterGids"] = ""
        params["tag_id"] = ""
        params["share_aweme_id"] = ""
        params["live_insert_type"] = ""
        params["count"] = count.toString()
        params["refresh_index"] = refreshIndex.toString()
        params["video_type_select"] = "1"
        params["aweme_pc_rec_raw_data"] = if (refreshIndex <= 1) {
            "{\"is_client\":false,\"ff_danmaku_status\":1,\"danmaku_switch_status\":0,\"is_dash_user\":1,\"related_recommend\":1,\"is_xigua_user\":0}"
        } else {
            "{\"videoPrefer\":{\"fsn\":[],\"like\":[],\"halfMin\":[],\"min\":[]},\"seo_info\":\"\",\"is_client\":false,\"ff_danmaku_status\":1,\"danmaku_switch_status\":1,\"is_dash_user\":1,\"is_auto_play\":0,\"is_full_screen\":0,\"is_full_webscreen\":0,\"is_mute\":0,\"is_speed\":1,\"is_visible\":1,\"related_recommend\":1,\"is_xigua_user\":0}"
        }
        params["pull_type"] = "0"
        params["min_window"] = "0"
        params["free_right"] = "0"
        params["view_count"] = "0"
        params["plug_block"] = "0"
        params["ug_source"] = ""
        params["creative_id"] = ""
        params["webcast_sdk_version"] = "170400"
        params["webcast_version_code"] = "170400"
        params["cpu_core_num"] = "24"
        params["device_memory"] = "8"
        val msToken = cookieMap()["msToken"]
        if (!msToken.isNullOrBlank()) params["msToken"] = msToken
        return params
    }

    /**
     * 推荐流：优先走 /aweme/v1/web/follow/feed/（返回里竖屏和横屏都有，实测约一半竖屏）；
     * 它没数据时再退回桌面网页的 /aweme/v1/web/tab/feed/（只有横屏）。
     */
    fun fetchFeed(count: Int, refreshIndex: Int, cursor: String, callback: (Result<String>) -> Unit) {
        executor.execute {
            try {
                bootstrapCookiesIfNeeded()
                // 主推荐流：/aweme/v1/web/follow/feed/（竖屏为主；tab/feed 实测登录前后都基本是横屏，只作兜底）；
                // 首次/重装时由 Dart 侧随机跳过前几页 + 起始 refresh_index 随机，避免每次同一批。
                val params = commonParams()
                params["count"] = count.toString()
                params["cursor"] = cursor.ifBlank { "0" }
                params["refresh_index"] = refreshIndex.coerceAtLeast(1).toString()
                params["pull_type"] = "0"
                params["level"] = "0"
                params["aweme_ids"] = ""
                params["room_ids"] = ""
                params["pc_client_type"] = "3"
                signedRequest(
                    "/aweme/v1/web/follow/feed/",
                    "https://www.douyin.com/follow",
                    params,
                    "follow",
                ) { res ->
                    val body = res.getOrNull()
                    var hasData = 0
                    if (body != null) {
                        logFeedStats("follow", body)
                        try {
                            hasData = JSONObject(body).optJSONArray("data")?.length() ?: 0
                        } catch (_: Throwable) {
                            hasData = 0
                        }
                    }
                    if (hasData > 0) {
                        callback(res)
                    } else {
                        val fb = buildFeedParams(count, refreshIndex)
                        signedRequest(
                            "/aweme/v1/web/tab/feed/",
                            "https://www.douyin.com/?recommend=1",
                            fb,
                            "feed",
                        ) { r2 ->
                            if (r2.isSuccess) r2.getOrNull()?.let {
                                logFirstVideoUrls(it)
                                logFeedStats("feed", it)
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
            log("$tag likes=$likes ids=$ids")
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
                    val conn = openGet(url, referer, "POST")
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
